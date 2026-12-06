<* `build`, `run`, `test`, `clean` (REQ-CLI-002). *>
module c3ro;
import std::io, std::io::file, std::io::path, std::time::clock, std::collections::list;
import c3ro::ui, c3ro::diag, c3ro::project, c3ro::toolchain, c3ro::manifest, c3ro::sys;

struct App
{
	Ui ui;
	bool strict;
	String target; // `--target`: a cross build; empty for the host
	bool locked; // `--locked`: build, run, test and package use c3ro.lock as is
	String opt; // `-O<level>`: overrides "opt" of every project.json; empty to keep them
	String member; // `-p`: one workspace member (REQ-WS-003)
	bool all; // `--workspace`: every member
	String[] exclude; // `--exclude`: members left out of every member (REQ-WS-003)
	int jobs; // `-j`: members built at once; 0 for the number of CPUs (at most 8)
	bool keep_going; // `--keep-going`: build the other members after a failure
	bool builds; // build, check, run, test, package: members for other platforms are left out (REQ-WS-006)
	bool edits; // add, remove, workspace: a member for other platforms is edited and synced like the others
}

struct LineCtx @local
{
	Ui* ui;
	Filter filter;
	String root;
	List{String} held; // QUIET: other output but warnings (of the linker, say), shown only if the command fails
}

<* c3c lines that say nothing useful at normal verbosity. *>
fn bool is_noise(String line) @local
{
	// the macOS linker's complaints about Xcode's Swift modules, warnings or not
	foreach (n : (String[]) { "could not parse binary Swift module", "malformed bitstream", "note: while processing" })
	{
		if (line.contains(n)) return true;
	}
	// a warning is never noise, such as `ld: warning: library '...' was built for a newer macOS`
	if (is_warning(line)) return false;
	foreach (n : (String[]) { "Program linked to executable", "Launching ./", "Program completed with exit code" })
	{
		if (line.contains(n)) return true;
	}
	// c3c's "Source library 'build/x.c3l' created.", not the linker's "library 'x' not found"
	return line.contains("library '") && line.ends_with("' created.");
}

<* A warning of c3c, a linker (`ld: warning:`) or MSVC (`warning LNK4099:`, `warning C4244:`). *>
fn bool is_warning(String line) @local
{
	String low = line.to_lower_tcopy();
	return low.contains("warning:") || low.contains("warning lnk") || low.contains(": warning c");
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
		else if (ctx.ui.verbosity == QUIET && !is_warning(item.raw))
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

<* The c3c command line for `args` in project `p`. Temp memory. *>
fn String[] tc3c_argv(Project* p, String[] args)
{
	List{String} argv;
	argv.tinit();
	argv.push(toolchain::tc3c());
	argv.push_all(args);
	String host = toolchain::host_target_arg();
	if (host.len && !p.cross.len) argv.push_all({ "--target", host });
	argv.push("--path");
	argv.push(p.root);
	if (p.out_abs.len)
	{
		// REQ-WS-005: the workspace's "output"; a cross build already names its own --output-dir
		argv.push_all({ "--build-dir", p.out_abs });
		if (!@ok(array::index_of(args, "--output-dir"))) argv.push_all({ "--output-dir", p.out_abs });
	}
	return argv.array_view();
}

<* Where diagnostics paths start: the workspace root for a member, else the project. Temp memory. *>
fn String tdiag_root(Project* p) => p.rel.len ? p.root[:p.root.len - p.rel.len - 1] : p.root;

<* Run c3c with formatted output. Returns c3c's exit code, or 1 when c3c cannot start. *>
fn int run_c3c(App* app, Project* p, String[] args)
{
	String[] argv = tc3c_argv(p, args);
	app.ui.command(argv);
	LineCtx ctx = { .ui = &app.ui, .root = tdiag_root(p) };
	ctx.filter.init();
	ctx.held.init(mem);
	int? code = toolchain::run_lines(argv, &on_line, &ctx);
	return finish_lines(app, &ctx, code ?? -1);
}

<* Show c3c's `lines` (captured while it ran with others) as run_c3c would have. *>
fn int replay_c3c(App* app, Project* p, String[] args, String[] lines, int code)
{
	app.ui.command(tc3c_argv(p, args));
	LineCtx ctx = { .ui = &app.ui, .root = tdiag_root(p) };
	ctx.filter.init();
	ctx.held.init(mem);
	foreach (line : lines) on_line(&ctx, line);
	return finish_lines(app, &ctx, code);
}

<* `code` -1: c3c could not start. Frees `ctx`. *>
fn int finish_lines(App* app, LineCtx* ctx, int code) @local
{
	defer
	{
		ctx.filter.free();
		foreach (h : ctx.held) h.free(mem);
		ctx.held.free();
	}
	ctx.filter.flush();
	drain(ctx);
	// -q: all of it when c3c failed, else only c3c test's summary
	foreach (h : ctx.held) if (code != 0 || ui::strip_ansi(h).trim().starts_with("Test Result:")) ctx.ui.raw(h);
	if (code == -1)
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
	String? cwd = sys::tcwd();
	if (catch err = cwd)
	{
		app.ui.error(string::tformat("cannot read the current directory (%s)", err));
		app.ui.hint("it may have been deleted or recreated; `cd` into it again");
		return err~;
	}
	return cwd;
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
	(void)toolchain::host_target_arg(); // before members build in threads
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

<* `check`: `build` without output (REQ-CLI-008). *>
fn int cmd_check(App* app, String target)
{
	check_only = true;
	return cmd_build(app, target, "check");
}

fn int cmd_build(App* app, String target, String name = "build")
{
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	if (target.len && !s.only_with_target(app, target)) return 1;
	app.ui.header(name, s.tdetail(app));
	s.print_warnings(app);
	if (!check_c3c(app, s.root())) return 1;
	if (app.target.len)
	{
		if (!set_cross(app, s.root())) return 1;
		foreach (i : s.chosen)
		{
			if (i == 0) continue;
			s.projects[i].cross = s.root().cross.copy(mem);
			s.projects[i].cross_cc = s.root().cross_cc.copy(mem);
		}
	}
	if (!s.sync(app, app.locked ? FROZEN : AUTO)) return 1;
	return run_members(app, &s, BUILD, target, { });
}

<* With a target name and several members: keep the members that have it. *>
fn bool Scope.only_with_target(&self, App* app, String target)
{
	if (self.chosen.len() < 2) return true;
	List{sz} keep;
	keep.tinit();
	foreach (i : self.chosen) if (self.projects[i].targets.contains(target)) keep.push(i);
	if (!keep.len())
	{
		app.ui.error(string::tformat("no member has a target '%s'", target));
		return false;
	}
	self.chosen.clear();
	self.chosen.push_all(keep.array_view());
	return true;
}

<* `check`: c3c only lexes, parses and checks (`-C`); nothing is written (REQ-CLI-008). *>
bool check_only;

<* c3c's arguments to build `target` (or every target) of `p`. Temp memory. *>
fn String[] tbuild_args(Project* p, String target)
{
	List{String} args;
	args.tinit();
	args.push("build");
	if (target.len) args.push(target);
	if (check_only) args.push("-C");
	if (p.opt_forced) args.push("-".tconcat(p.opt));
	if (p.cross.len)
	{
		args.push_all({ "--target", p.cross, "--output-dir", string::tformat("%s/%s/%s", p.root, p.output, p.cross) });
		// the wrapper also links, so it finds the C runtime of the target
		if (p.cross_cc.len) args.push_all({ "--cc", p.cross_cc, "--linker=cc" });
	}
	return args.array_view();
}

fn int build_target(App* app, Project* p, String target, bool show_output)
{
	Clock c = clock::now();
	app.ui.step(check_only ? "Checking" : "Compiling", tdisplay_name(p, target), check_only ? "" : string::tformat("(%s)", p.opt));
	int code = run_c3c(app, p, tbuild_args(p, target));
	return build_done(app, p, target, code, c.mark().to_sec(), show_output);
}

<* The lines after a build of `p`: failed, or ready and the output path. *>
fn int build_done(App* app, Project* p, String target, int code, double secs, bool show_output)
{
	if (code != 0)
	{
		app.ui.failed(secs);
		return code;
	}
	app.ui.ready(secs);
	if (show_output && !check_only)
	{
		// a named library target has no program to show
		String exe = target.len ? (p.executables.contains(target) ? target : "") : (p.executables.len() == 1 ? p.executables[0] : "");
		app.ui.output("output", p.tshown(exe.len ? p.tbinary(exe) : p.output));
	}
	return 0;
}

<* Make `p` a cross build for `app.target`. *>
fn bool set_cross(App* app, Project* p) @local
{
	Manifest m;
	defer m.free();
	(void)m.load(p.root); // the sync reports a bad c3ro.json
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
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	sz which = s.chosen[0];
	String exe;
	if (s.chosen.len() == 1)
	{
		app.ui.header("run", s.projects[which].opt);
		s.print_warnings(app);
		exe = pick_executable(app, &s.projects[which], target);
		if (!exe.len) return 1;
	}
	else
	{
		// REQ-WS-003: one executable target among the members
		List{String} found;
		found.tinit();
		foreach (i : s.chosen)
		{
			foreach (t : s.projects[i].executables)
			{
				if (target.len && t != target) continue;
				found.push(string::tformat("%s/%s", s.names[i].len ? s.names[i] : ".", t));
				which = i;
				exe = t;
			}
		}
		if (found.len() != 1)
		{
			if (!found.len())
			{
				app.ui.error(target.len ? string::tformat("no member has an executable target '%s'", target) : "no member has an executable target");
			}
			else
			{
				app.ui.error(string::tformat("several executable targets, pick one: %s", string::tjoin(found.array_view(), ", ")));
				app.ui.hint("choose the member with -p <name>");
			}
			return 1;
		}
		app.ui.header("run", s.projects[which].opt);
		s.print_warnings(app);
	}
	Project* p = &s.projects[which];
	if (!check_c3c(app, s.root())) return 1;
	// only the program's dependencies are built (REQ-WS-006)
	s.chosen.clear();
	s.chosen.push(which);
	if (!s.sync(app, app.locked ? FROZEN : AUTO)) return 1;
	int code = build_target(app, p, exe, false);
	if (code != 0) return code;
	String bin = string::tformat("%s/%s", p.root, p.tbinary(exe));
	app.ui.output("running", p.tshown(p.tbinary(exe)));
	if (app.ui.normal()) app.ui.term.print("\n");
	List{String} argv;
	argv.tinit();
	argv.push(bin);
	argv.push_all(program_args);
	app.ui.command(argv.array_view());
	// the lock keeps another c3ro from replacing the program until it has started; then the program may run c3ro
	int? rc = toolchain::run_inherit(argv.array_view(), fn void (void* sc) => ((Scope*)sc).unlock(), &s);
	if (catch rc)
	{
		app.ui.error(string::tformat("could not start %s", bin));
		return 1;
	}
	return rc;
}

<* `target`: the test target named on the command line (also first in `extra`, which goes to c3c), or "". *>
fn int cmd_test(App* app, String target, String[] extra)
{
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	if (target.len && !s.only_with_target(app, target)) return 1;
	app.ui.header("test", s.tdetail(app));
	s.print_warnings(app);
	if (!check_c3c(app, s.root())) return 1;
	// c3c tests an executable or test target; a member of source libraries only has nothing to run
	List{sz} keep;
	keep.tinit();
	foreach (i : s.chosen)
	{
		Project* p = &s.projects[i];
		if (p.virtual || p.targets.len() > p.libraries.len())
		{
			keep.push(i);
			continue;
		}
		app.ui.step("Skipping", tdisplay_name(p, ""), "(no executable or test target)");
	}
	if (!keep.len())
	{
		app.ui.error("nothing to test: no executable or test target");
		app.ui.hint("add a target such as \"<name>_test\": { \"type\": \"test\" } to project.json");
		return 1;
	}
	s.chosen.clear();
	s.chosen.push_all(keep.array_view());
	if (!s.sync(app, app.locked ? FROZEN : AUTO)) return 1;
	return run_members(app, &s, TEST, "", extra);
}

fn String[] ttest_args(Project* p, String[] extra)
{
	List{String} args;
	args.tinit();
	args.push("test");
	if (p.opt_forced) args.push("-".tconcat(p.opt));
	args.push_all(extra);
	return args.array_view();
}

fn int test_done(App* app, int code, double secs)
{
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
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	app.ui.header("clean", s.chosen.len() == 1 ? s.projects[s.chosen[0]].output : string::tformat("%d members", s.chosen.len()));
	foreach (i : s.chosen)
	{
		if (s.projects[i].out_abs.len || safe_output_dir(s.projects[i].output)) continue;
		app.ui.error(
			string::tformat("refusing to remove output '%s': not a plain directory inside the project", s.projects[i].tshown(s.projects[i].output))
		);
		return 1;
	}
	// another c3ro may be building from these files
	if (!s.take_lock(app)) return 1;
	if (deps)
	{
		String dot = s.root().root.tconcat("/.c3ro");
		// links first: on Windows a junction could lead rmtree into what it points to
		if (try links = path::ls(tmem, path::tnew(dot.tconcat("/deps"))!!))
		{
			foreach (l : links)
			{
				if (catch sys::remove_link(string::tformat("%s/deps/%s", dot, (String)l)))
				{
					// going on would let rmtree follow the link into the library it points to
					app.ui.error(string::tformat("cannot remove the link .c3ro/deps/%s", (String)l));
					return 1;
				}
			}
		}
		// everything but the lock this process holds (Windows cannot delete an open file)
		if (try entries = path::ls(tmem, path::tnew(dot)!!))
		{
			foreach (e : entries)
			{
				if ((String)e == "lock") continue;
				String f = string::tformat("%s/%s", dot, (String)e);
				if (catch err = remove_entry(f))
				{
					app.ui.error(string::tformat("cannot remove .c3ro/%s (%s)", (String)e, err));
					return 1;
				}
			}
		}
		app.ui.ok("removed .c3ro");
	}
	foreach (i : s.chosen)
	{
		Project* p = &s.projects[i];
		String dir = p.out_abs.len ? p.out_abs : string::tformat("%s/%s", p.root, p.output);
		if (through_link(p.out_abs.len ? s.root().root : p.root, dir))
		{
			app.ui.error(string::tformat("refusing to remove %s: it is or goes through a link", p.tshown(p.output)));
			return 1;
		}
		if (!file::is_dir(dir))
		{
			app.ui.ok(s.chosen.len() == 1 ? "nothing to clean" : string::tformat("%s: nothing to clean", p.tshown(p.output)));
			continue;
		}
		if (catch err = path::rmtree(path::tnew(dir)!!))
		{
			app.ui.error(string::tformat("cannot remove %s (%s)", p.tshown(p.output), err));
			return 1;
		}
		app.ui.ok(string::tformat("removed %s", p.tshown(p.output)));
	}
	return 0;
}

<* True when a directory on the way from `base` to `dir` (`dir` included) is a link: rmtree would follow it out. *>
fn bool through_link(String base, String dir) @local
{
	if (!dir.starts_with(base.tconcat("/"))) return true;
	String at = base;
	foreach (part : dir[base.len + 1..].tsplit("/"))
	{
		at = string::tformat("%s/%s", at, part);
		if (sys::is_link(at)) return true;
	}
	return false;
}

fn void? remove_entry(String f) @local
{
	if (file::is_dir(f)) return path::rmtree(path::tnew(f)!);
	return file::delete(f);
}

fn bool safe_output_dir(String out)
{
	// ':' also catches Windows drive-relative paths such as C:out
	if (out.len == 0 || sys::is_abs(out) || out.starts_with("~") || out.contains(":")) return false;
	foreach (part : out.treplace("\\", "/").tsplit("/"))
	{
		if (part == "" || part == "." || part == "..") return false;
	}
	return true;
}
