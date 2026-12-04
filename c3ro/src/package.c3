<* `package`: the source-lib targets as versioned .c3l files in dist/ (REQ-CLI-007, ADR-0017). *>
module c3ro;
import std::io, std::io::file, std::io::path, std::time::clock, std::collections::list;
import c3ro::ui, c3ro::project;

const String DIST_DIR = "dist";

fn int cmd_package(App* app)
{
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	List{sz} libs;
	libs.tinit();
	foreach (i : s.chosen) if (s.projects[i].libraries.len()) libs.push(i);
	app.ui.header(
		"package",
		libs.len() == 1 ? s.projects[libs[0]].libraries[0] : string::tformat("%d libraries", libs.len())
	);
	s.print_warnings(app);
	if (!libs.len())
	{
		app.ui.error(
			s.chosen.len() == 1 ? "no source-lib target to package" : "no member has a source-lib target to package"
		);
		app.ui.hint("a library is a target of type \"source-lib\" in project.json");
		return 1;
	}
	foreach (i : libs)
	{
		Project* p = &s.projects[i];
		if (p.version.len) continue;
		app.ui.error(string::tformat("%s has no \"version\"", p.tshown("project.json")));
		app.ui.hint("the file name of the .c3l carries the version: set \"version\" in project.json");
		return 1;
	}
	if (!check_c3c(app, s.root())) return 1;
	if (!s.sync(app, FROZEN)) return 1;

	Clock c = clock::now();
	String dist = string::tformat("%s/%s", s.root().root, DIST_DIR);
	if (catch err = path::mkdir(path::tnew(dist)!!, true))
	{
		app.ui.error(string::tformat("cannot create %s (%s)", DIST_DIR, err));
		return 1;
	}
	List{String} made;
	made.tinit();
	foreach (i : libs)
	{
		Project* p = &s.projects[i];
		foreach (lib : p.libraries)
		{
			app.ui.step("Packaging", tdisplay_name(p, lib), p.version);
			int code = run_c3c(app, p, tbuild_args(p, lib));
			if (code)
			{
				app.ui.failed(c.mark().to_sec());
				return code;
			}
			String built = string::tformat("%s/%s/%s.c3l", p.root, p.output, lib);
			String file = string::tformat("%s-%s.c3l", lib, p.version);
			if (catch err = copy_file(built, string::tformat("%s/%s", dist, file)))
			{
				app.ui.error(
					string::tformat(
						"cannot copy %s to %s (%s)",
						p.tshown(string::tformat("%s/%s.c3l", p.output, lib)),
						DIST_DIR,
						err
					)
				);
				return 1;
			}
			made.push(string::tformat("%s/%s", DIST_DIR, file));
		}
	}
	app.ui.ready(c.mark().to_sec());
	foreach (f : made) app.ui.output("output", f);
	return 0;
}

fn void? copy_file(String from, String to) @local
{
	file::save(to, file::load_temp(from)!)!;
}
