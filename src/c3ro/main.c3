module c3ro;
import std::io, std::collections::list, cubiq, c3ro::ui;

const String HELP = `
  Usage: c3ro <command> [options]

  Commands
    new <name>        Create a project in a new directory
    init              Create a project in the current directory
    build [target]    Build the project
    run [target]      Build and run an executable target (program args after --)
    test              Build and run the tests
    clean             Remove build output

  Options
    -q, --quiet       Only print errors
    -v, --verbose     Also print every command and c3c's raw output
    --strict          Fail when c3c differs from c3ro.json
    -V, --version     Print the version
    -h, --help        Print this help

  new / init
    --kind <kind>     exe (default), static-lib, dynamic-lib, source-lib
    --vcs <git|none>  Initialize a git repository (default git)
    --mise            Also write mise.toml pinning the current c3c
`;

fn int main(String[] args)
{
	App app = { .ui = ui::new(NORMAL) };
	NewOptions new_opts = { .kind = "exe", .git = true };
	List{String} words;
	words.tinit();
	String[] rest;
	for (sz i = 1; i < args.len; i++)
	{
		String a = args[i];
		switch (a)
		{
			case "--":
				rest = args[i + 1 ..];
				break;
			case "-q":
			case "--quiet":
				app.ui.verbosity = QUIET;
			case "-v":
			case "--verbose":
				app.ui.verbosity = VERBOSE;
			case "--strict":
				app.strict = true;
			case "-V":
			case "--version":
				io::printfn("c3ro %s", ui::VERSION);
				return 0;
			case "-h":
			case "--help":
				io::print(HELP);
				return 0;
			case "--mise":
				new_opts.mise = true;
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
	String arg = words.len() > 1 ? words[1] : "";
	switch (cmd)
	{
		case "new":
			if (!arg.len)
			{
				app.ui.error("missing project name: c3ro new <name>");
				return 2;
			}
			return cmd_new(&app, arg, new_opts);
		case "init": return cmd_init(&app, new_opts);
		case "build": return cmd_build(&app, arg);
		case "run": return cmd_run(&app, arg, rest);
		case "test": return cmd_test(&app, words.array_view()[1..]);
		case "clean": return cmd_clean(&app);
		default:
			app.ui.error(string::tformat("unknown command '%s'", cmd));
			app.ui.hint("see c3ro --help");
			return 2;
	}
}
