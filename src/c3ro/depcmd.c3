<* `add`, `remove`, `fetch`, `update` (REQ-DEP-009). *>
module c3ro;
import std::io, std::io::file, std::io::path, std::math;
import std::collections::list;
import c3ro::ui, c3ro::project, c3ro::manifest, c3ro::toolchain;

struct AddOptions
{
	String name;
	String tag;
	String rev;
	String branch;
	String build;
}

<*
 Turn `c3ro add <spec>` into a dependency. Forms: a path (`./x`, `../x`, `/x`), `github:user/repo[@tag|#rev]`,
 a git URL (`https://`, `ssh://`, `file://`, `git@host:`) with the same suffixes, or a registry `ns/name@version`.
 The name defaults to the last path part without `.git`, with '-' as '_'. Heap strings.
*>
fn Dep? parse_spec(String spec, AddOptions* o)
{
	Dep d;
	String loc = spec;
	bool is_git = spec.starts_with("github:") || spec.contains("://") || spec.starts_with("git@");
	if (spec.starts_with("./") || spec.starts_with("../") || spec.starts_with("/") || spec == "." || spec == "..")
	{
		d.source = PATH;
	}
	else if (is_git)
	{
		d.source = GIT;
		sz slash = spec.rindex_of("/") ?? -1;
		sz hash = spec.rindex_of("#") ?? -1;
		sz at = spec.rindex_of("@") ?? -1;
		if (hash > slash)
		{
			d.ref_kind = REV;
			d.ref = spec[hash + 1..];
			loc = spec[:hash];
		}
		else if (at > slash)
		{
			d.ref_kind = TAG;
			d.ref = spec[at + 1..];
			loc = spec[:at];
		}
		if (loc.starts_with("github:")) loc = string::tformat("https://github.com/%s.git", loc["github:".len..]);
	}
	else if (spec.contains("/"))
	{
		d.source = REGISTRY;
		if (!manifest::registry_version(spec).len) return manifest::INVALID_MANIFEST~;
	}
	else
	{
		return manifest::INVALID_MANIFEST~;
	}
	int flags = (int)(o.tag.len > 0) + (int)(o.rev.len > 0) + (int)(o.branch.len > 0);
	if (flags > 1 || (flags > 0 && d.source != GIT)) return manifest::INVALID_MANIFEST~;
	if (o.tag.len) { d.ref_kind = TAG; d.ref = o.tag; }
	if (o.rev.len) { d.ref_kind = REV; d.ref = o.rev; }
	if (o.branch.len) { d.ref_kind = BRANCH; d.ref = o.branch; }
	d.location = loc;
	d.build = o.build;
	d.name = o.name.len ? o.name : default_name(d.source == REGISTRY ? loc[:loc.rindex_of("@")!!] : loc);
	return d.copy();
}

fn String default_name(String loc) @local
{
	String base = loc.trim_right("/");
	sz cut = math::max(base.rindex_of("/") ?? -1, base.rindex_of(":") ?? -1);
	base = base[cut + 1..];
	if (base.ends_with(".git")) base = base[:base.len - 4];
	if (base.ends_with(".c3l")) base = base[:base.len - 4];
	return base.treplace("-", "_").to_lower_tcopy();
}

<* Open the project and its manifest, printing why not. *>
fn bool open_with_manifest(App* app, Project* p, Manifest* m, String command, String detail) @local
{
	Project? opened = open_project(app);
	if (catch opened) return false;
	*p = opened;
	app.ui.header(command, detail);
	if (catch m.load(p.root))
	{
		app.ui.error(m.error.len ? m.error : "cannot read c3ro.json");
		return false;
	}
	return true;
}

fn int cmd_add(App* app, String spec, AddOptions opts)
{
	Project p;
	Manifest m;
	defer { p.free(); m.free(); }
	if (!open_with_manifest(app, &p, &m, "add", spec)) return 1;
	Dep? d = parse_spec(spec, &opts);
	if (catch d)
	{
		app.ui.error(string::tformat("cannot read '%s' as a dependency", spec));
		app.ui.hint("use a path (./lib), github:user/repo[@tag|#rev], a git URL, or ns/name@version (see `c3ro info ns/name`); at most one of --tag, --rev, --branch");
		return 2;
	}
	if (d.source == PATH && !d.location.starts_with("/"))
	{
		// paths are relative to c3ro.json; the user typed one relative to the current directory
		String abs = string::tformat("%s/%s", path::tcwd()!!, d.location);
		d.location.free(mem);
		d.location = abs.copy(mem);
		if (abs.starts_with(p.root.tconcat("/")))
		{
			String rel = abs[p.root.len + 1..].copy(mem);
			d.location.free(mem);
			d.location = rel;
		}
	}
	if (m.find(d.name) >= 0)
	{
		app.ui.error(string::tformat("'%s' is already a dependency; remove it first", d.name));
		d.free();
		return 1;
	}
	String added = d.name.copy(mem);
	defer added.free(mem);
	m.deps.push(d);
	// the library's own name wins unless --name was given
	if (!sync_deps(app, &p, &m, SYNC, "", opts.name.len ? "" : added)) return 1;
	// REQ-LUA-002: `recipes/<name>.lua` is found without "build"
	Dep* last = &m.deps[^1];
	String build = last.build.starts_with("./") ? last.build[2..] : last.build;
	if (build == string::tformat("recipes/%s.lua", last.name))
	{
		last.build.free(mem);
		last.build = {};
	}
	if (catch m.save(p.root))
	{
		app.ui.error("cannot write c3ro.json");
		return 1;
	}
	app.ui.ok("c3ro.json updated");
	return 0;
}

fn int cmd_remove(App* app, String name)
{
	Project p;
	Manifest m;
	defer { p.free(); m.free(); }
	if (!open_with_manifest(app, &p, &m, "remove", name)) return 1;
	sz i = m.find(name);
	if (i < 0)
	{
		app.ui.error(string::tformat("'%s' is not a dependency", name));
		return 1;
	}
	m.deps[i].free();
	m.deps.remove_at(i);
	if (!sync_deps(app, &p, &m, SYNC)) return 1;
	if (catch m.save(p.root))
	{
		app.ui.error("cannot write c3ro.json");
		return 1;
	}
	app.ui.ok(string::tformat("removed %s", name));
	return 0;
}

fn int cmd_fetch(App* app, SyncMode mode, String only)
{
	Project p;
	Manifest m;
	defer { p.free(); m.free(); }
	if (!open_with_manifest(app, &p, &m, mode == UPDATE ? "update" : "fetch", only.len ? only : "all")) return 1;
	if (only.len && m.find(only) < 0)
	{
		app.ui.error(string::tformat("'%s' is not a dependency", only));
		return 1;
	}
	if (!sync_deps(app, &p, &m, mode, only)) return 1;
	app.ui.ok(m.deps.len() ? "dependencies ready" : "no dependencies");
	return 0;
}

<* Before build, run, test: dependencies as locked (REQ-CLI-002). *>
fn bool ensure_deps(App* app, Project* p)
{
	Manifest m;
	defer m.free();
	if (catch m.load(p.root))
	{
		app.ui.error(m.error.len ? m.error : "cannot read c3ro.json");
		return false;
	}
	return sync_deps(app, p, &m, FROZEN);
}

<*
 `c3ro search [query]` (`ns/name` part or `tag:x`) and `c3ro info <ns/name>`: c3c's fetch-list and
 fetch-info, from the project's fetch-url when inside a project. The listing goes to stdout.
*>
fn int cmd_registry(App* app, String command, String arg) => @pool()
{
	List{String} argv;
	argv.tinit();
	argv.push(toolchain::tc3c());
	if (try cwd = path::tcwd())
	{
		if (try root = project::find_root(cwd))
		{
			defer root.free(mem);
			if (try p = project::load(root))
			{
				if (p.fetch_url.len) argv.push_all({ "--fetch-url", p.fetch_url.tcopy() });
				p.free();
			}
		}
	}
	argv.push(command == "search" ? "fetch-list" : "fetch-info");
	if (arg.len) argv.push(arg);
	app.ui.command(argv.array_view());
	DString out = dstring::temp();
	int? rc = toolchain::run_capture(argv.array_view(), &out);
	if (catch rc)
	{
		app.ui.error(string::tformat("could not run '%s'", toolchain::tc3c()));
		return 1;
	}
	String text = out.str_view().trim();
	if (rc != 0)
	{
		app.ui.error(text);
		return 1;
	}
	io::printn(text);
	if (command == "info" && app.ui.normal())
	{
		foreach (line : text.tsplit("\n"))
		{
			if (line.starts_with("Latest:")) app.ui.hint(string::tformat("add it: c3ro add %s@%s", arg, line["Latest:".len..].trim()));
		}
	}
	return 0;
}
