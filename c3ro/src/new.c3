<* `new` and `init` (REQ-CLI-001). *>
module c3ro;
import std::io, std::io::file, std::io::path, std::os::process, std::collections::list;
import cubiq, c3ro::ui, c3ro::toolchain, c3ro::manifest, c3ro::workspace, c3ro::sys, c3ro::project;

struct NewOptions
{
	String kind; // exe, static-lib, dynamic-lib, source-lib
	bool git;
	bool mise;
}

const String TPL_PROJECT = (String)$embed("templates/project.json.tpl");
const String TPL_MAIN = (String)$embed("templates/main.c3.tpl");
const String TPL_LIB = (String)$embed("templates/lib.c3.tpl");
const String TPL_TEST = (String)$embed("templates/test.c3.tpl");
const String TPL_GITIGNORE = (String)$embed("templates/gitignore.tpl");
const String TPL_README = (String)$embed("templates/README.md.tpl");

<* A C3 module name: lower case letter, then [a-z0-9_], at most 31 characters. *>
fn bool valid_name(String s)
{
	if (s.len == 0 || s.len > 31 || !s[0].is_lower()) return false;
	foreach (c : s) if (!c.is_lower() && !c.is_digit() && c != '_') return false;
	return true;
}

fn String target_type(String kind) => kind == "exe" ? "executable" : kind;

fn String tfill(String tpl, String name, String kind)
{
	// c3c 0.8.6 refuses `c3c test` on a source-lib target, so source libraries get a test target.
	String test_target = kind == "source-lib" ? string::tformat(",\n    \"%s_test\": { \"type\": \"test\" }", name) : "";
	return tpl.treplace("{{name}}", name).treplace("{{type}}", target_type(kind)).treplace("{{test_target}}", test_target);
}

const String[*] KINDS = { "exe", "static-lib", "dynamic-lib", "source-lib", "workspace" };

<* `c3ro new` without a name: ask for the name, the kind and git (REQ-UI-005). *>
fn int cmd_new_interactive(App* app, NewOptions opts)
{
	Term* t = &app.ui.term;
	if (!t.tty || !io::stdin().isatty())
	{
		app.ui.error("missing project name: c3ro new <name>");
		app.ui.hint("questions need a terminal; give the name instead: c3ro new <name> [--kind ...] [--vcs ...]");
		return 2;
	}
	app.ui.header("new", "questions");
	String name;
	defer name.free(mem);
	while (!name.len)
	{
		String? answer = t.text("Project name", "hello");
		if (catch answer) return 130;
		if (valid_name(answer))
		{
			name = answer;
			break;
		}
		answer.free(mem);
		app.ui.hint("use lower case letters, digits and '_', starting with a letter (at most 31)");
	}
	sz initial;
	foreach (i, k : KINDS) if (k == opts.kind) initial = i;
	sz kind = t.select("Kind", &KINDS, initial) ?? -1;
	if (kind < 0) return 130;
	opts.kind = KINDS[kind];
	bool? git = t.confirm("Initialize a git repository?", opts.git);
	if (catch git) return 130;
	opts.git = git;
	t.print("\n");
	return cmd_new(app, name, opts, false);
}

<* `c3ro new <dir>`: a new directory, named after its last part. *>
fn int cmd_new(App* app, String dir, NewOptions opts, bool header = true)
{
	dir = sys::tslashes(dir);
	// an absolute path stays one (tclean would cut its leading "/")
	dir = sys::is_abs(dir) ? sys::tnormal(dir) ?? dir : workspace::tclean(dir);
	String name = dir.file_tbasename() ?? dir;
	if (!check_new_args(app, name, opts)) return 1;
	if (file::exists(dir))
	{
		bool empty = file::is_dir(dir) && (path::ls(tmem, path::tnew(dir)!!).len() ?? 1) == 0;
		if (!empty)
		{
			app.ui.error(string::tformat("'%s' already exists and is not empty", dir));
			return 1;
		}
	}
	return create_in_place(app, dir, name, opts, true, header);
}

<* REQ-WS-004: inside a workspace a new package is a member, without its own git repository. *>
fn int create_in_place(App* app, String dir, String name, NewOptions opts, bool fresh, bool header = true) @local
{
	String? cwd = current_dir(app);
	if (catch cwd) return 1;
	String abs = dir == "." ? cwd : sys::is_abs(dir) ? dir : sys::tnormal(string::tformat("%s/%s", cwd, dir))!!;
	String root = tworkspace_around(cwd);
	if (root.len && !workspace::inside(abs, root)) root = "";
	if (root.len) root = root.tcopy();
	if (opts.kind == "workspace")
	{
		if (root.len)
		{
			app.ui.error(string::tformat("this is inside the workspace at %s; workspaces do not nest", root));
			return 1;
		}
		return create_workspace(app, dir, name, opts, header);
	}
	if (root.len)
	{
		if (abs == root)
		{
			app.ui.error("this is a workspace root; use `c3ro workspace init` only for a new one");
			return 1;
		}
		opts.git = false;
	}
	int rc = create(app, dir, name, opts, fresh, header, root.len > 0);
	if (rc != 0 || !root.len) return rc;
	return register_member(app, root, abs) ? 0 : 1;
}

fn int create_workspace(App* app, String dir, String name, NewOptions opts, bool header) @local
{
	if (header) app.ui.header("new", "workspace");
	Manifest m;
	defer m.free();
	m.workspace = true;
	m.c3c = toolchain::version() ?? { };
	if (opts.mise && !m.c3c.len)
	{
		c3c_missing(app);
		return 1;
	}
	String readme = string::tformat(
		"# %s\n\nA c3ro workspace. Members are listed in `c3ro.json`; create one with `c3ro new libs/<name> --kind source-lib` or `c3ro new apps/<name>`, and build them all with `c3ro build` here.\n",
		name
	);
	List{String[2]} files;
	files.tinit();
	files.push_all((String[2][]) { { "c3ro.json", m.tformat() }, { ".gitignore", "/.c3ro/\n/dist/\n" }, { "README.md", readme } });
	if (opts.mise) files.push({ "mise.toml", string::tformat("[tools]\n\"github:c3lang/c3c\" = \"%s\"\n", m.c3c) });
	foreach (f : files)
	{
		String target = string::tformat("%s/%s", dir, f[0]);
		if (catch err = write_file(target, f[1]))
		{
			app.ui.error(string::tformat("cannot write %s (%s)", target, err));
			return 1;
		}
	}
	app.ui.ok(string::tformat("Created %s (workspace)", name));
	if (opts.git && !file::exists(string::tformat("%s/.git", dir))) git_init(app, dir);
	if (app.ui.normal())
	{
		app.ui.term.print("\n");
		app.ui.term.box("Next steps", { string::tformat("cd %s", dir), "c3ro new apps/hello", "c3ro run" }, ui::dim());
	}
	return 0;
}

<* `c3ro init`: the current directory, named after it. *>
fn int cmd_init(App* app, NewOptions opts)
{
	String? cwd = current_dir(app);
	if (catch cwd) return 1;
	String name = path::tnew(cwd).basename() ?? "";
	// a workspace is no module, so its directory may have any name
	if (opts.kind == "workspace") return cmd_workspace_init(app);
	if (file::exists("project.json")) return adopt_c3c_project(app, opts);
	if (!valid_name(name))
	{
		app.ui.error(string::tformat("the directory name '%s' is not a valid C3 module name", name));
		app.ui.hint("use lower case letters, digits and '_', starting with a letter");
		return 1;
	}
	if (!check_new_args(app, name, opts)) return 1;
	return create_in_place(app, ".", name, opts, false);
}

<*
 `init` where c3c's project.json already is: only c3ro's files are added. The project's sources, targets and the
 dependencies in project.json stay as they are (REQ-CLI-001).
*>
fn int adopt_c3c_project(App* app, NewOptions opts) @local
{
	app.ui.header("init", "c3c project");
	if (file::exists("c3ro.json"))
	{
		app.ui.error("c3ro.json already exists here");
		return 1;
	}
	Project? p = project::load(".");
	if (catch err = p)
	{
		app.ui.error(string::tformat("project.json cannot be read (%s)", err));
		return 1;
	}
	p.free();
	String? cwd = current_dir(app);
	if (catch cwd) return 1;
	// inside a workspace it becomes a member: c3c comes from the root (REQ-WS-002)
	String ws_root = tworkspace_around(cwd);
	if (ws_root.len && ws_root == cwd)
	{
		app.ui.error("this is a workspace root; add the package from its own directory");
		return 1;
	}
	if (ws_root.len) ws_root = ws_root.tcopy();
	String c3c_version = toolchain::version() ?? "";
	defer if (c3c_version.len) c3c_version.free(mem);
	if (!c3c_version.len && opts.mise)
	{
		c3c_missing(app);
		return 1;
	}
	if (!c3c_version.len) app.ui.warn("c3c not found; c3ro.json will not name a c3c version");
	String c3ro_json = c3c_version.len && !ws_root.len ? string::tformat("{\n  \"c3c\": \"%s\",\n  \"dependencies\": {}\n}\n", c3c_version)
		: "{\n  \"dependencies\": {}\n}\n";
	if (catch err = write_file("c3ro.json", c3ro_json))
	{
		app.ui.error(string::tformat("cannot write c3ro.json (%s)", err));
		return 1;
	}
	// .c3ro/ holds links and a lock, never anything to commit
	String ignore = (String)(file::load_temp(".gitignore") ?? "");
	bool listed;
	foreach (line : ignore.tsplit("\n")) if (line.trim() == "/.c3ro/" || line.trim() == ".c3ro/" || line.trim() == ".c3ro") listed = true;
	if (!listed)
	{
		String text = ignore.len && !ignore.ends_with("\n") ? ignore.tconcat("\n/.c3ro/\n") : ignore.tconcat("/.c3ro/\n");
		if (catch err = write_file(".gitignore", text))
		{
			app.ui.error(string::tformat("cannot write .gitignore (%s)", err));
			return 1;
		}
	}
	if (opts.mise && !file::exists("mise.toml"))
	{
		if (catch err = write_file("mise.toml", string::tformat("[tools]\n\"github:c3lang/c3c\" = \"%s\"\n", c3c_version)))
		{
			app.ui.error(string::tformat("cannot write mise.toml (%s)", err));
			return 1;
		}
	}
	if (ws_root.len && !register_member(app, ws_root, cwd)) return 1;
	app.ui.ok("Created c3ro.json for the c3c project; project.json and its dependencies are kept");
	if (app.ui.normal())
	{
		app.ui.term.print("\n");
		app.ui.term.box("Next steps", { "c3ro add <spec>", "c3ro build" }, ui::dim());
	}
	return 0;
}

fn bool check_new_args(App* app, String name, NewOptions opts) @local
{
	if (opts.kind != "workspace" && !valid_name(name))
	{
		app.ui.error(string::tformat("'%s' is not a valid C3 module name", name));
		app.ui.hint("use lower case letters, digits and '_', starting with a letter (at most 31)");
		return false;
	}
	switch (opts.kind)
	{
		case "exe":
		case "static-lib":
		case "dynamic-lib":
		case "source-lib":
		case "workspace":
			return true;
		default:
			app.ui.error(string::tformat("unknown kind '%s'", opts.kind));
			app.ui.hint("use exe, static-lib, dynamic-lib, source-lib or workspace");
			return false;
	}
}

fn int create(App* app, String dir, String name, NewOptions opts, bool fresh, bool header = true, bool member = false) @local
{
	if (header) app.ui.header("new", opts.kind);
	String c3c_version = toolchain::version() ?? "";
	defer if (c3c_version.len) c3c_version.free(mem);
	if (!c3c_version.len)
	{
		if (opts.mise)
		{
			c3c_missing(app);
			return 1;
		}
		app.ui.warn("c3c not found; c3ro.json will not name a c3c version");
	}
	bool exe = opts.kind == "exe";
	String src = exe ? "src/main.c3" : string::tformat("src/%s.c3", name);
	List{String[2]} files;
	files.tinit();
	files.push({ "project.json", tfill(TPL_PROJECT, name, opts.kind) });
	// a member takes c3c from the workspace root (REQ-WS-002)
	files.push(
		{
			"c3ro.json",
			c3c_version.len && !member ? string::tformat("{\n  \"c3c\": \"%s\",\n  \"dependencies\": {}\n}\n", c3c_version)
				: "{\n  \"dependencies\": {}\n}\n"
		}
	);
	files.push({ ".gitignore", TPL_GITIGNORE });
	files.push({ "README.md", tfill(TPL_README, name, opts.kind) });
	files.push({ src, tfill(exe ? TPL_MAIN : TPL_LIB, name, opts.kind) });
	files.push({ string::tformat("test/%s_test.c3", name), tfill(TPL_TEST, name, opts.kind) });
	if (opts.mise) files.push({ "mise.toml", string::tformat("[tools]\n\"github:c3lang/c3c\" = \"%s\"\n", c3c_version) });
	foreach (f : files)
	{
		String target = string::tformat("%s/%s", dir, f[0]);
		if (!fresh && file::exists(target))
		{
			app.ui.warn(string::tformat("%s exists, kept as is", f[0]));
			continue;
		}
		if (catch err = write_file(target, f[1]))
		{
			app.ui.error(string::tformat("cannot write %s (%s)", target, err));
			return 1;
		}
	}
	app.ui.ok(string::tformat("Created %s (%s)", name, opts.kind));
	if (opts.git && !file::exists(string::tformat("%s/.git", dir))) git_init(app, dir);
	if (app.ui.normal())
	{
		app.ui.term.print("\n");
		String run = exe ? "c3ro run" : "c3ro test";
		app.ui.term.box("Next steps", fresh ? { string::tformat("cd %s", dir), run } : { run }, ui::dim());
	}
	return 0;
}

fn void git_init(App* app, String dir) @local
{
	app.ui.command({ "git", "init", "-q", dir });
	int? rc = process::run({ "git", "init", "-q", dir }, INHERIT_ENV);
	if (try rc && rc == 0)
	{
		app.ui.ok("Initialized a git repository");
	}
	else
	{
		app.ui.warn("git init failed; continuing without a repository");
	}
}

fn void? write_file(String target, String data) @local
{
	Path p = path::tnew(target)!;
	if (try parent = p.parent()) path::mkdir(parent, true)!;
	file::save(target, data)!;
}
