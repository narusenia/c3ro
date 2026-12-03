<* `build`, `run`, `test`, `clean` (REQ-CLI-002). *>
module c3ro;
import std::io, std::io::file, std::io::path, std::time::clock, std::collections::list;
import c3ro::ui, c3ro::diag, c3ro::project, c3ro::toolchain, c3ro::manifest;

struct App
{
	Ui ui;
	bool strict;
	String target; // `--target`: a cross build; empty for the host
}

struct LineCtx @local
{
	Ui* ui;
	Filter filter;
	String root;
	List{String} held;  // QUIET: other output, shown only if the command fails
}

<* c3c lines that say nothing useful at normal verbosity. *>
fn bool is_noise(String line) @local
{
	foreach (n : (String[]){ "Program linked to executable", "could not parse binary Swift module", "malformed bitstream",
		"note: while processing", "Launching ./", "Program completed with exit code",
		"library '" })
	{
		if (line.contains(n)) return true;
	}
	return false;
}

fn void on_line(void* p, String line) @local
{
	LineCtx* ctx = p;
	if (ctx.ui.verbosity == VERBOSE)
	{
		ctx.ui.term.print(string::tformat("  │ %s\n", line), ui::dim());
	}
	else if (is_noise(line))
	{
		return;
	}
	ctx.filter.feed(line);
	drain(ctx);
}

fn void drain(LineCtx* ctx) @local
{
	foreach (&item : ctx.filter.items)
	{
		if (item.kind == DIAG)
		{
			ctx.ui.diag(&item.diag, ctx.root);
		}
		else if (ctx.ui.verbosity == QUIET)
		{
			ctx.held.push(item.raw.copy(mem));
		}
		else if (ctx.ui.verbosity != VERBOSE)
		{
			ctx.ui.raw(item.raw);
		}
		item.free();
	}
	ctx.filter.clear_items();
}

<* Run c3c with formatted output. Returns c3c's exit code, or 1 when c3c cannot start. *>
fn int run_c3c(App* app, Project* p, String[] args)
{
	List{String} argv;
	argv.tinit();
	argv.push(toolchain::tc3c());
	argv.push_all(args);
	argv.push("--path");
	argv.push(p.root);
	app.ui.command(argv.array_view());
	LineCtx ctx = { .ui = &app.ui, .root = p.root };
	ctx.filter.init();
	ctx.held.init(mem);
	defer
	{
		ctx.filter.free();
		foreach (h : ctx.held) h.free(mem);
		ctx.held.free();
	}
	int? code = toolchain::run_lines(argv.array_view(), &on_line, &ctx);
	ctx.filter.flush();
	drain(&ctx);
	int rc = code ?? -1;
	if (rc != 0) foreach (h : ctx.held) ctx.ui.raw(h);
	if (catch code)
	{
		c3c_missing(app);
		return 1;
	}
	return code;
}

fn void c3c_missing(App* app)
{
	app.ui.error(string::tformat("could not run '%s'", toolchain::tc3c()));
	app.ui.hint("install c3c (for example `mise use github:c3lang/c3c`) or set C3C");
}

<* The current directory, or an error message when it cannot be read (for example after it was deleted). *>
fn String? current_dir(App* app)
{
	String? cwd = path::tcwd();
	if (catch err = cwd)
	{
		app.ui.error(string::tformat("cannot read the current directory (%s)", err));
		app.ui.hint("it may have been deleted or recreated; `cd` into it again");
		return err~;
	}
	return cwd;
}

<* Load the project around the current directory, or report why not. *>
fn Project? open_project(App* app)
{
	String? cwd = current_dir(app);
	if (catch err = cwd) return err~;
	String? root = project::find_root(cwd);
	if (catch root)
	{
		app.ui.error("no project.json in this directory or any parent");
		app.ui.hint("create one with `c3ro new <name>`");
		return project::NO_PROJECT~;
	}
	defer root.free(mem);
	Project? p = project::load(root);
	if (catch err = p)
	{
		app.ui.error(string::tformat("cannot read the project in %s (%s)", root, err));
		return err~;
	}
	return p;
}

<* REQ-OPS-001: warn (or fail with --strict) when c3c differs from c3ro.json. False means stop. *>
fn bool check_c3c(App* app, Project* p)
{
	String? have = toolchain::version();
	if (catch have)
	{
		c3c_missing(app);
		return false;
	}
	defer have.free(mem);
	if (p.c3c_version.len == 0 || p.c3c_version == have) return true;
	String msg = string::tformat("c3c %s is in use, c3ro.json expects %s", have, p.c3c_version);
	if (app.strict)
	{
		app.ui.error(msg);
		return false;
	}
	app.ui.warn(msg);
	return true;
}

<* The executable target to run: the one named, or the only one. Empty when there is none. *>
fn String pick_executable(App* app, Project* p, String wanted)
{
	if (wanted.len)
	{
		foreach (t : p.executables) if (t == wanted) return t;
		app.ui.error(string::tformat("'%s' is not an executable target", wanted));
		return "";
	}
	if (p.executables.len() == 1) return p.executables[0];
	if (p.executables.len() == 0)
	{
		app.ui.error("this project has no executable target");
	}
	else
	{
		app.ui.error(string::tformat("several executable targets, pick one: %s", string::tjoin(p.executables.array_view(), ", ")));
	}
	return "";
}

fn String tdisplay_name(Project* p, String target)
{
	if (target.len) return target;
	if (p.targets.len() == 1) return p.targets[0];
	return path::tnew(p.root).basename() ?? p.root;
}

fn int cmd_build(App* app, String target)
{
	Project? p = open_project(app);
	if (catch p) return 1;
	defer p.free();
	app.ui.header("build", app.target.len ? string::tformat("%s • %s", p.opt, app.target) : p.opt);
	if (!check_c3c(app, &p)) return 1;
	if (app.target.len && !set_cross(app, &p)) return 1;
	if (!ensure_deps(app, &p)) return 1;
	return build_target(app, &p, target, true);
}

fn int build_target(App* app, Project* p, String target, bool show_output)
{
	Clock c = clock::now();
	app.ui.step("Compiling", tdisplay_name(p, target), string::tformat("(%s)", p.opt));
	List{String} args;
	args.tinit();
	args.push("build");
	if (target.len) args.push(target);
	if (p.cross.len)
	{
		args.push_all({ "--target", p.cross, "--output-dir", string::tformat("%s/%s/%s", p.root, p.output, p.cross) });
		// the wrapper also links, so it finds the C runtime of the target
		if (p.cross_cc.len) args.push_all({ "--cc", p.cross_cc, "--linker=cc" });
	}
	int code = run_c3c(app, p, args.array_view());
	double secs = c.mark().to_sec();
	if (code != 0)
	{
		app.ui.failed(secs);
		return code;
	}
	app.ui.ready(secs);
	if (show_output)
	{
		String exe = target.len ? target : (p.executables.len() == 1 ? p.executables[0] : "");
		app.ui.output("output", exe.len ? p.tbinary(exe) : p.output);
	}
	return 0;
}

<* Make `p` a cross build for `app.target`. *>
fn bool set_cross(App* app, Project* p) @local
{
	Manifest m;
	defer m.free();
	(void)m.load(p.root); // ensure_deps reports a bad c3ro.json
	String? cc = tcross_cc(p, &m, app.target);
	if (catch cc)
	{
		app.ui.error(string::tformat("cannot write the C compiler wrapper for %s", app.target));
		return false;
	}
	p.cross = app.target.copy(mem);
	p.cross_cc = cc.copy(mem);
	return true;
}

fn int cmd_run(App* app, String target, String[] program_args)
{
	Project? p = open_project(app);
	if (catch p) return 1;
	defer p.free();
	app.ui.header("run", p.opt);
	if (!check_c3c(app, &p)) return 1;
	if (!ensure_deps(app, &p)) return 1;
	String exe = pick_executable(app, &p, target);
	if (!exe.len) return 1;
	int code = build_target(app, &p, exe, false);
	if (code != 0) return code;
	String bin = string::tformat("%s/%s", p.root, p.tbinary(exe));
	app.ui.output("running", p.tbinary(exe));
	if (app.ui.normal()) app.ui.term.print("\n");
	List{String} argv;
	argv.tinit();
	argv.push(bin);
	argv.push_all(program_args);
	app.ui.command(argv.array_view());
	int? rc = toolchain::run_inherit(argv.array_view());
	if (catch rc)
	{
		app.ui.error(string::tformat("could not start %s", bin));
		return 1;
	}
	return rc;
}

fn int cmd_test(App* app, String[] extra)
{
	Project? p = open_project(app);
	if (catch p) return 1;
	defer p.free();
	app.ui.header("test", p.opt);
	if (!check_c3c(app, &p)) return 1;
	if (!ensure_deps(app, &p)) return 1;
	Clock c = clock::now();
	app.ui.step("Testing", tdisplay_name(&p, ""));
	List{String} args;
	args.tinit();
	args.push("test");
	args.push_all(extra);
	int code = run_c3c(app, &p, args.array_view());
	double secs = c.mark().to_sec();
	if (code != 0)
	{
		app.ui.failed(secs);
		return code;
	}
	app.ui.ready(secs);
	return 0;
}

<* Remove the output directory (c3c 0.8.6 `clean` leaves it in place). Only a plain relative path inside the root. *>
fn int cmd_clean(App* app, bool deps)
{
	Project? p = open_project(app);
	if (catch p) return 1;
	defer p.free();
	app.ui.header("clean", p.output);
	if (!safe_output_dir(p.output))
	{
		app.ui.error(string::tformat("refusing to remove output '%s': not a plain directory inside the project", p.output));
		return 1;
	}
	if (deps)
	{
		String dot = p.root.tconcat("/.c3ro");
		if (file::is_dir(dot))
		{
			if (catch err = path::rmtree(path::tnew(dot)!!))
			{
				app.ui.error(string::tformat("cannot remove .c3ro (%s)", err));
				return 1;
			}
			app.ui.ok("removed .c3ro");
		}
	}
	String dir = string::tformat("%s/%s", p.root, p.output);
	if (!file::is_dir(dir))
	{
		app.ui.ok("nothing to clean");
		return 0;
	}
	if (catch err = path::rmtree(path::tnew(dir)!!))
	{
		app.ui.error(string::tformat("cannot remove %s (%s)", p.output, err));
		return 1;
	}
	app.ui.ok(string::tformat("removed %s", p.output));
	return 0;
}

fn bool safe_output_dir(String out)
{
	if (out.len == 0 || out.starts_with("/") || out.starts_with("~")) return false;
	foreach (part : out.tsplit("/"))
	{
		if (part == "" || part == "." || part == "..") return false;
	}
	return true;
}
