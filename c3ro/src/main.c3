module c3ro;
import std::io, std::os::env, std::collections::list, cubiq, c3ro::ui, c3ro::lua, c3ro::sys, c3ro::recipe;

const String HELP = `
  Usage: c3ro <command> [options]

  Commands
    new [name]        Create a project in a new directory (asks when the name is left out)
    init              Create a project in the current directory
    build [target]    Build the project
    check [target]    Check the sources as build would, without writing output
    run [target]      Build and run an executable target (program args after --)
    test              Build and run the tests (runner options after --, such as --test-show-output)
    clean             Remove build output (--deps: also .c3ro/)
    fmt               Format the sources with c3fmt (--check: only report unformatted files)
    package           Build the source-lib targets into dist/<name>-<version>.c3l (--bundle: see below)
    add <spec>        Add a dependency: ./path, github:user/repo[@tag|#rev], a git URL, or ns/name@version
    remove <name>     Remove a dependency
    fetch             Get every dependency as c3ro.lock says (creates it when missing)
    update [name]     Resolve dependencies again and rewrite c3ro.lock
    tree              Show the resolved dependency tree
    why <name>        Show which packages and libraries ask for a library
    outdated          List dependencies with newer tags, versions or branch commits
    cache [list]      Show what the shared cache holds
    cache clean       Remove everything in the cache
    cache prune       Remove cache entries no build used lately (see below)
    search [query]    List registry libraries (query: part of ns/name, or tag:<tag>)
    info <ns/name>    Show a registry library's versions and checksums
    x [task]          Run a task of c3ro.json's "tasks" (args after --); without one, list them
    completions <shell>  Print a completion script for bash, zsh, fish or powershell
    workspace init    Make the current directory a workspace root
    workspace add <dir>  Add a package to the workspace's members

  Options
    -q, --quiet       Only print errors, warnings and the test result
    -v, --verbose     Also print every command and c3c's raw output
    --strict          Fail when c3c differs from c3ro.json
    --locked          build, run, test, package: fail when c3ro.lock does not match instead of updating it
    --offline         Use only dependencies in the cache; fail instead of fetching
    -p, --package <m> In a workspace: work on this member
    --workspace       In a workspace: work on every member
    --exclude <m>     In a workspace: every member but these (repeat it, or a,b)
    -j, --jobs <n>    In a workspace: build or test n members at once (default: CPUs, at most 8)
    --keep-going      In a workspace: go on with the other members after a failure
    -V, --version     Print the version
    -h, --help        Print this help

  new / init
    --kind <kind>     exe (default), static-lib, dynamic-lib, source-lib, workspace
    --vcs <git|none>  Initialize a git repository (default git)
    --mise            Also write mise.toml pinning the current c3c

  build / run / test
    -O0 .. -O5, -Os, -Oz  Optimization level instead of project.json's "opt"

  clean
    --deps            Also remove .c3ro/

  fmt
    --check           Only report files that are not formatted

  build
    --target <os-arch>  Cross-build, such as linux-x64 or macos-x64 (output in <output>/<os-arch>);
                        run and test take only the host's target

  package
    --bundle          Pack one library and every library it needs into dist/bundle/<name>.c3l
    --name <name>     With --bundle: name of the library (default: the source-lib target's)

  cache prune
    --days <n>        Remove entries no build used for n days (default 30)

  add
    --name <name>     Name in c3ro.json (default: the library's own name)
    --tag, --rev, --branch <ref>   Which commit of a git dependency
    --build <file>    Lua recipe for the dependency
`;

fn int main(String[] args)
{
	App app = { .ui = ui::new(NORMAL) };
	absolute_env();
	NewOptions new_opts = { .kind = "exe", .git = true };
	AddOptions add_opts;
	bool clean_deps;
	bool fmt_check;
	bool bundle;
	int days = 30;
	List{String} exclude;
	exclude.tinit();
	List{String} words;
	words.tinit();
	String[] rest;
	for (sz i = 1; i < args.len; i++)
	{
		String a = args[i];
		switch (a)
		{
			case "--":
				rest = args[i + 1..];
				break;
			case "-q":
			case "--quiet":
				app.ui.verbosity = QUIET;
			case "-v":
			case "--verbose":
				app.ui.verbosity = VERBOSE;
			case "--strict":
				app.strict = true;
			case "--locked":
				app.locked = true;
			case "--offline":
				offline = true;
			case "--workspace":
				app.all = true;
			case "--exclude":
				if (i + 1 >= args.len)
				{
					app.ui.error("--exclude needs a member name");
					return 2;
				}
				foreach (n : args[++i].tsplit(",")) if (n.len) exclude.push(n);
			case "--keep-going":
				app.keep_going = true;
			case "-j":
			case "--jobs":
				if (i + 1 >= args.len || !@ok(args[i + 1].to_int()) || args[i + 1].to_int()!! < 1)
				{
					app.ui.error("-j needs a number of jobs, at least 1");
					return 2;
				}
				app.jobs = args[++i].to_int()!!;
			case "-p":
			case "--package":
				if (i + 1 >= args.len)
				{
					app.ui.error("-p needs a member name");
					return 2;
				}
				app.member = args[++i];
			case "-V":
			case "--version":
				io::printfn("c3ro %s (%s)", ui::VERSION, lua::version());
				return 0;
			case "-h":
			case "--help":
				io::print(HELP);
				return 0;
			case "--mise":
				new_opts.mise = true;
			case "--deps":
				clean_deps = true;
			case "--check":
				fmt_check = true;
			case "--bundle":
				bundle = true;
			case "--days":
				if (i + 1 >= args.len || !@ok(args[i + 1].to_int()) || args[i + 1].to_int()!! < 0)
				{
					app.ui.error("--days needs a number of days");
					return 2;
				}
				days = args[++i].to_int()!!;
			case "--name":
			case "--tag":
			case "--rev":
			case "--branch":
			case "--build":
				if (i + 1 >= args.len)
				{
					app.ui.error(string::tformat("%s needs a value", a));
					return 2;
				}
				String v = args[++i];
				switch (a)
				{
					case "--name": add_opts.name = v;
					case "--tag": add_opts.tag = v;
					case "--rev": add_opts.rev = v;
					case "--branch": add_opts.branch = v;
					default: add_opts.build = v;
				}
			case "-O0":
			case "-O1":
			case "-O2":
			case "-O3":
			case "-O4":
			case "-O5":
			case "-Os":
			case "-Oz":
				app.opt = a[1..];
			case "--target":
				if (i + 1 >= args.len)
				{
					app.ui.error("--target needs a value, such as linux-x64");
					return 2;
				}
				app.target = args[++i];
			case "--kind":
			case "--vcs":
				if (i + 1 >= args.len)
				{
					app.ui.error(string::tformat("%s needs a value", a));
					return 2;
				}
				String v = args[++i];
				if (a == "--kind")
				{
					new_opts.kind = v;
				}
				else if (v == "git" || v == "none")
				{
					new_opts.git = v == "git";
				}
				else
				{
					app.ui.error(string::tformat("--vcs takes git or none, not '%s'", v));
					return 2;
				}
			default:
				if (a.starts_with("-"))
				{
					app.ui.error(string::tformat("unknown option '%s'", a));
					return 2;
				}
				words.push(a);
		}
		if (rest.len) break;
	}
	if (words.len() == 0)
	{
		io::print(HELP);
		return 0;
	}
	String cmd = words[0];
	app.builds = cmd == "build" || cmd == "check" || cmd == "run" || cmd == "test" || cmd == "package";
	app.edits = cmd == "add" || cmd == "remove" || cmd == "workspace";
	String arg = words.len() > 1 ? words[1] : "";
	if (app.target.len && cmd != "build" && cmd != "check" && cmd != "run" && cmd != "test")
	{
		app.ui.error(string::tformat("--target works with build, check, run and test only, not %s", cmd));
		return 2;
	}
	// run and test of the host's own target build as without --target; build keeps <output>/<os-arch>/ for it
	if (app.target == recipe::ttarget() && (cmd == "run" || cmd == "test")) app.target = "";
	if (app.target.len && (cmd == "run" || cmd == "test"))
	{
		app.ui.error(string::tformat("--target %s is a cross build, which %s cannot do", app.target, cmd));
		app.ui.hint("a cross-built program cannot run here; build it with `c3ro build --target ...`");
		return 2;
	}
	if (app.locked && cmd != "build" && cmd != "check" && cmd != "run" && cmd != "test" && cmd != "package" && cmd != "tree" && cmd != "why"
		&& cmd != "outdated")
	{
		app.ui.error(string::tformat("--locked works with build, check, run, test, package, tree, why and outdated only, not %s", cmd));
		return 2;
	}
	if (offline && (cmd == "search" || cmd == "info"))
	{
		app.ui.error(string::tformat("%s asks the registry, so it does not work with --offline", cmd));
		return 2;
	}
	if (app.opt.len && cmd != "build" && cmd != "check" && cmd != "run" && cmd != "test")
	{
		app.ui.error(string::tformat("-%s works with build, check, run and test only, not %s", app.opt, cmd));
		return 2;
	}
	app.exclude = exclude.array_view();
	if (app.exclude.len && app.member.len)
	{
		app.ui.error("-p and --exclude do not go together");
		return 2;
	}
	toolchain::command_ui = &app.ui;
	switch (cmd)
	{
		case "new":
			if (!arg.len) return cmd_new_interactive(&app, new_opts);
			return cmd_new(&app, arg, new_opts);
		case "init": return cmd_init(&app, new_opts);
		case "build": return cmd_build(&app, arg);
		case "check": return cmd_check(&app, arg);
		case "completions": return cmd_completions(&app, arg);
		case "x":
			List{String} task_args;
			task_args.tinit();
			if (words.len() > 2) task_args.push_all(words.array_view()[2..]);
			task_args.push_all(rest);
			return cmd_task(&app, arg, task_args.array_view());
		case "run": return cmd_run(&app, arg, rest);
		case "test":
			// `-- args` go to c3c's test runner, such as --test-show-output
			List{String} extra;
			extra.tinit();
			extra.push_all(words.array_view()[1..]);
			extra.push_all(rest);
			return cmd_test(&app, arg, extra.array_view());
		case "clean": return cmd_clean(&app, clean_deps);
		case "fmt": return cmd_fmt(&app, fmt_check);
		case "package": return cmd_package(&app, bundle, add_opts.name);
		case "add":
			if (!arg.len)
			{
				app.ui.error("missing dependency: c3ro add <spec>");
				return 2;
			}
			return cmd_add(&app, arg, add_opts);
		case "remove":
			if (!arg.len)
			{
				app.ui.error("missing name: c3ro remove <name>");
				return 2;
			}
			return cmd_remove(&app, arg);
		case "fetch": return cmd_fetch(&app, SYNC, "");
		case "update": return cmd_fetch(&app, UPDATE, arg);
		case "search": return cmd_registry(&app, cmd, arg);
		case "tree": return cmd_tree(&app);
		case "cache": return cmd_cache(&app, arg, days);
		case "outdated": return cmd_outdated(&app);
		case "why":
			if (!arg.len)
			{
				app.ui.error("missing library: c3ro why <name>");
				return 2;
			}
			return cmd_why(&app, arg);
		case "workspace":
			switch (arg)
			{
				case "init": return cmd_workspace_init(&app);
				case "add":
					if (words.len() < 3)
					{
						app.ui.error("missing directory: c3ro workspace add <dir>");
						return 2;
					}
					return cmd_workspace_add(&app, words[2]);
				default:
					app.ui.error(arg.len ? string::tformat("unknown workspace command '%s'", arg) : "missing workspace command");
					app.ui.hint("use `c3ro workspace init` or `c3ro workspace add <dir>`");
					return 2;
			}
		case "info":
			if (!arg.len)
			{
				app.ui.error("missing library: c3ro info <ns/name>");
				return 2;
			}
			return cmd_registry(&app, cmd, arg);
		default:
			app.ui.error(string::tformat("unknown command '%s'", cmd));
			app.ui.hint("see c3ro --help");
			return 2;
	}
}

<* Make relative paths in these variables absolute: a recipe changes the directory while other threads fetch. *>
fn void absolute_env() @local
{
	String? cwd = sys::tcwd();
	if (catch cwd) return;
	foreach (name : (String[]) { "C3C", "C3FMT", "C3RO_CACHE", "XDG_CACHE_HOME" })
	{
		String? v = env::tget_var(name);
		if (catch v) continue;
		// a bare command name is looked up in PATH, so only paths are made absolute
		bool command = name == "C3C" || name == "C3FMT";
		if (!v.len || sys::is_abs(v) || (command && !v.contains("/") && !v.contains("\\"))) continue;
		(void)env::set_var(name, sys::tnormal(string::tformat("%s/%s", cwd, v)) ?? v);
	}
}
