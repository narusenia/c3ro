<* `fmt`: format the sources with c3fmt (REQ-CLI-006, ADR-0015). *>
module c3ro;
import std::io, std::io::file, std::io::path, std::os::env, std::collections::list;
import c3ro::ui, c3ro::project, c3ro::recipe, c3ro::toolchain, c3ro::manifest;

<* The c3fmt command: $C3FMT, else `c3fmt` from PATH (c3c's release archives put one next to c3c). Temp memory. *>
fn String tc3fmt() => env::tget_var("C3FMT") ?? "c3fmt";

<* A command line under cmd.exe's 8191 characters, which mise's `.cmd` shims on Windows go through. *>
const usz FMT_ARGS_MAX = 6000;

fn int cmd_fmt(App* app, bool check)
{
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	app.ui.header(
		"fmt",
		check ? "check" : s.chosen.len() == 1 ? "in place" : string::tformat("%d members", s.chosen.len())
	);
	s.print_warnings(app);

	String root = s.root().root;
	List{String} files; // absolute
	List{String} shown; // as shown to the user
	files.tinit();
	shown.tinit();
	foreach (i : s.chosen)
	{
		Project* p = &s.projects[i];
		foreach (pat : p.sources)
		{
			Match[]? found = recipe::tglob(string::tformat("%s/%s", p.root, pat));
			if (catch found)
			{
				app.ui.error(string::tformat("cannot list %s", p.tshown(pat)));
				return 1;
			}
			foreach (m : found)
			{
				if (!m.path.ends_with(".c3") && !m.path.ends_with(".c3i")) continue;
				if (files.contains(m.path)) continue;
				files.push(m.path);
				shown.push(p.tshown(m.path[p.root.len + 1..]));
			}
		}
	}
	if (!files.len())
	{
		app.ui.ok("no C3 sources to format");
		return 0;
	}

	List{String} base;
	base.tinit();
	base.push(tc3fmt());
	base.push(check ? "--check" : "--in-place");
	// the settings are c3ro's defaults and "fmt" of the root's c3ro.json, never .c3fmt files (ADR-0015)
	if (file::is_file(root.tconcat("/.c3fmt")))
	{
		app.ui.warn(".c3fmt is not read; put its settings in \"fmt\" of c3ro.json");
	}
	Manifest* m = &s.manifests[0];
	String conf = root.tconcat("/.c3ro/c3fmt.conf");
	DString text = dstring::temp();
	text.append("# written by c3ro from \"fmt\" in c3ro.json\n");
	bool eof_set;
	foreach (f : m.fmt) if (f.key == "newline_at_eof") eof_set = true;
	// c3fmt drops the last newline by default; c3ro keeps it, as its templates and git expect
	if (!eof_set) text.append("newline_at_eof: true\n");
	foreach (f : m.fmt) text.appendf("%s: %s\n", f.key, f.value);
	if (catch err = save_fmt_config(conf, text.str_view()))
	{
		app.ui.error(string::tformat("cannot write %s (%s)", conf, err));
		return 1;
	}
	base.push(string::tformat("--config=%s", conf));

	String[] before;
	if (!check)
	{
		before = mem::talloc_array(String, files.len());
		foreach (i, f : files) before[i] = (String)file::load_temp(f) ?? "";
	}

	DString out = dstring::temp();
	int rc = 0;
	sz next = 0;
	while (next < files.len())
	{
		List{String} argv;
		argv.tinit();
		argv.push_all(base.array_view());
		usz len = 0;
		while (next < files.len() && (argv.len() == base.len() || len + files[next].len < FMT_ARGS_MAX))
		{
			len += files[next].len + 1;
			argv.push(files[next++]);
		}
		app.ui.command(argv.array_view());
		int? code = toolchain::run_capture(argv.array_view(), &out);
		if (catch code)
		{
			app.ui.error(string::tformat("could not run '%s'", tc3fmt()));
			app.ui.hint(
				"c3fmt comes with c3c's release archives (0.8.6 and later), or from https://github.com/lmichaudel/c3fmt; C3FMT names another command"
			);
			return 1;
		}
		if (code) rc = code;
	}

	usz mismatches;
	foreach (line : out.str_view().tsplit("\n"))
	{
		if (line.starts_with("Format mismatch:")) mismatches++;
		app.ui.raw(line.treplace(root.tconcat("/"), ""));
	}
	if (check)
	{
		if (mismatches)
		{
			app.ui.error(string::tformat("%d of %d files are not formatted", mismatches, files.len()));
			app.ui.hint("format them with `c3ro fmt`");
			return 1;
		}
		if (rc)
		{
			app.ui.error("c3fmt failed");
			return 1;
		}
		app.ui.ok(string::tformat("%d files formatted", files.len()));
		return 0;
	}

	usz changed;
	foreach (i, f : files)
	{
		if (((String)file::load_temp(f) ?? "") == before[i]) continue;
		app.ui.step("Formatted", shown[i]);
		changed++;
	}
	if (rc)
	{
		app.ui.error("c3fmt could not format every file");
		return 1;
	}
	app.ui.ok(
		changed ? string::tformat("formatted %d of %d files", changed, files.len())
			: string::tformat("%d files already formatted", files.len())
	);
	return 0;
}

fn void? save_fmt_config(String conf, String text) @local
{
	path::mkdir(path::tnew(conf.path_tdirname()!)!, true)!;
	file::save(conf, text)!;
}
