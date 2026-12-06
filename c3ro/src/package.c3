<*
 `package`: the source-lib targets as versioned .c3l files in dist/ (REQ-CLI-007, ADR-0017); with `--bundle`,
 one library and every library it needs as dist/bundle/<name>.c3l (ADR-0019).
*>
module c3ro;
import std::io, std::io::file, std::io::path, std::time::clock, std::collections::list;
import c3ro::ui, c3ro::project, c3ro::lock, c3ro::bundle;

const String DIST_DIR = "dist";

fn int cmd_package(App* app, bool bundle = false, String name = "")
{
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	List{sz} libs;
	libs.tinit();
	foreach (i : s.chosen) if (s.projects[i].libraries.len()) libs.push(i);
	app.ui.header("package", libs.len() == 1 ? s.projects[libs[0]].libraries[0] : string::tformat("%d libraries", libs.len()));
	s.print_warnings(app);
	if (!libs.len())
	{
		app.ui.error(s.chosen.len() == 1 ? "no source-lib target to package" : "no member has a source-lib target to package");
		app.ui.hint("a library is a target of type \"source-lib\" in project.json");
		return 1;
	}
	if (bundle) return package_bundle(app, &s, libs.array_view(), name);
	foreach (i : libs)
	{
		Project* p = &s.projects[i];
		if (p.version.len) continue;
		app.ui.error(string::tformat("%s has no \"version\"", p.tshown("project.json")));
		app.ui.hint("the file name of the .c3l carries the version: set \"version\" in project.json");
		return 1;
	}
	if (!check_c3c(app, s.root())) return 1;
	s.chosen.clear();
	s.chosen.push_all(libs.array_view());
	if (!s.sync(app, app.locked ? FROZEN : AUTO)) return 1;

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
				app.ui.error(string::tformat("cannot copy %s to %s (%s)", p.tshown(string::tformat("%s/%s.c3l", p.output, lib)), DIST_DIR, err));
				return 1;
			}
			made.push(string::tformat("%s/%s", DIST_DIR, file));
		}
	}
	app.ui.ready(c.mark().to_sec());
	foreach (f : made) app.ui.output("output", f);
	return 0;
}

<* `--bundle`: build the one library of `libs`, then pack it with every library it needs (from c3ro.lock). *>
fn int package_bundle(App* app, Scope* s, sz[] libs, String name) @local
{
	if (libs.len != 1 || s.projects[libs[0]].libraries.len() != 1)
	{
		List{String} all;
		all.tinit();
		foreach (i : libs) foreach (lib : s.projects[i].libraries) all.push(lib);
		app.ui.error(string::tformat("--bundle packs one library, and there are %d: %s", all.len(), string::tjoin(all.array_view(), ", ")));
		app.ui.hint(libs.len == 1 ? "a bundle is made from a package with one source-lib target" : "pick its member with -p <member>");
		return 1;
	}
	sz pkg = libs[0];
	Project* p = &s.projects[pkg];
	String lib = p.libraries[0];
	if (!name.len) name = lib;
	if (name.contains("/") || name.contains("\\") || name.starts_with("."))
	{
		app.ui.error(string::tformat("'%s' cannot be the name of a library file", name));
		return 2;
	}
	if (!check_c3c(app, s.root())) return 1;
	s.chosen.clear();
	s.chosen.push(pkg);
	if (!s.sync(app, app.locked ? FROZEN : AUTO)) return 1;

	Clock c = clock::now();
	app.ui.step("Bundling", name, p.version);
	int code = run_c3c(app, p, tbuild_args(p, lib));
	if (code)
	{
		app.ui.failed(c.mark().to_sec());
		return code;
	}
	// the libraries it needs, each before the ones it needs in turn, so linkers see them in order
	Lock l;
	defer l.free();
	if (catch l.load(s.root().root))
	{
		app.ui.error("c3ro.lock is not valid; delete it and run `c3ro fetch`");
		return 1;
	}
	List{String} needed;
	needed.tinit();
	needs(&l, pkg == 0 ? "(root)" : s.names[pkg], &needed, 0);
	List{Lib} parts;
	parts.tinit();
	String own = string::tformat("%s/%s/%s.c3l", p.root, p.output, lib);
	for (sz i = needed.len(); i >= 0; i--)
	{
		String part = i == needed.len() ? lib : needed[i];
		String c3l = i == needed.len() ? own : string::tformat("%s/%s/%s.c3l", s.root().root, DEPS_DIR, part);
		// a dependency for another platform is locked but not linked (REQ-DEP-013), so it is not in the bundle
		if (i < needed.len() && !file::exists(c3l)) continue;
		Lib? one = bundle::tload(part, c3l);
		if (catch err = one)
		{
			app.ui.error(string::tformat("cannot read %s (%s)", s.root().tshown(c3l), err));
			app.ui.failed(c.mark().to_sec());
			return 1;
		}
		parts.push(one);
	}
	List{BundleFile} items;
	items.tinit();
	String why = bundle::tmerge(parts.array_view(), name, p.version, &items, s.manifests[0].bundle_cflags.array_view());
	if (why.len)
	{
		app.ui.error(string::tformat("cannot bundle %s: %s", lib, why));
		app.ui.failed(c.mark().to_sec());
		return 1;
	}
	String dir = string::tformat("%s/%s/bundle", s.root().root, DIST_DIR);
	String file = string::tformat("%s/%s.c3l", dir, name);
	if (catch err = path::mkdir(path::tnew(dir)!!, true))
	{
		app.ui.error(string::tformat("cannot create %s/bundle (%s)", DIST_DIR, err));
		return 1;
	}
	if (catch err = bundle::save(file, items.array_view()))
	{
		app.ui.error(string::tformat("cannot write %s/bundle/%s.c3l (%s)", DIST_DIR, name, err));
		return 1;
	}
	app.ui.ready(c.mark().to_sec());
	app.ui.output("output", string::tformat("%s/bundle/%s.c3l (%d %s)", DIST_DIR, name, parts.len(), parts.len() == 1 ? "library" : "libraries"));
	return 0;
}

<* The libraries `who` needs, after the ones they need: c3ro.lock records who asked for each. *>
fn void needs(Lock* l, String who, List{String}* out, int depth) @local
{
	if (depth > 64) return;
	foreach (&e : l.entries)
	{
		bool asked;
		foreach (b : e.by.tsplit(",")) if (b == who) asked = true;
		if (!asked || out.contains(e.name)) continue;
		needs(l, e.name, out, depth + 1);
		if (!out.contains(e.name)) out.push(e.name);
	}
}

fn void? copy_file(String from, String to) @local
{
	file::save(to, file::load_temp(from)!)!;
}
