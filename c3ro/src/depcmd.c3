<* `add`, `remove`, `fetch`, `update` (REQ-DEP-009). *>
module c3ro;
import std::io, std::io::file, std::io::path, std::math;
import std::collections::list;
import c3ro::ui, c3ro::project, c3ro::manifest, c3ro::toolchain, c3ro::workspace, c3ro::sys, c3ro::lock;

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
	String slashed = sys::tslashes(spec); // .\lib on Windows
	if (slashed.starts_with("./") || slashed.starts_with("../") || sys::is_abs(slashed) || spec == "." || spec == "..")
	{
		d.source = PATH;
		loc = slashed;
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
	if (o.tag.len)
	{
		d.ref_kind = TAG;
		d.ref = o.tag;
	}
	if (o.rev.len)
	{
		d.ref_kind = REV;
		d.ref = o.rev;
	}
	if (o.branch.len)
	{
		d.ref_kind = BRANCH;
		d.ref = o.branch;
	}
	if (d.ref_kind != NONE && !d.ref.len) return manifest::INVALID_MANIFEST~; // github:user/repo@
	if (d.source == REGISTRY && o.build.len) return manifest::INVALID_MANIFEST~; // registry libraries take no recipe
	d.location = loc;
	d.build = o.build;
	d.name = o.name.len ? o.name : default_name(d.source == REGISTRY ? loc[:loc.rindex_of("@")!!] : loc);
	return d.copy();
}

<* c3ro.json of `p` can be written as Manifest.save does (a temporary file next to it, then a rename). *>
fn bool can_write_manifest(App* app, Project* p) @local
{
	String file = p.root.tconcat("/c3ro.json");
	String tmp = file.tconcat(".tmp");
	bool ok = !file::is_file(file) || @ok(file::open(file, "a").close());
	if (ok)
	{
		ok = @ok(file::open(tmp, "w").close());
		(void)file::delete(tmp);
	}
	if (!ok) app.ui.error(string::tformat("cannot write %s", p.tshown("c3ro.json")));
	return ok;
}

fn String default_name(String loc) @local
{
	String base = loc.trim_right("/");
	sz cut = math::max(base.rindex_of("/") ?? -1, base.rindex_of(":") ?? -1);
	base = base[cut + 1..];
	if (base.ends_with(".git")) base = base[:base.len - 4];
	if (base.ends_with(".c3l"))
	{
		base = base[:base.len - 4];
		// a packed library's file carries its version: foo-0.1.0.c3l, foo-v2.c3l
		if (try dash = base.rindex_of("-"))
		{
			String v = base[dash + 1..];
			if (v.starts_with("v")) v = v[1..];
			if (v.len && v[0] >= '0' && v[0] <= '9') base = base[:dash];
		}
	}
	return base.treplace("-", "_").to_lower_tcopy();
}

<* The package `add` and `remove` edit: -p, else the one the command runs in (REQ-WS-003). -1 after an error. *>
fn sz edited_package(App* app, Scope* s) @local
{
	if (app.member.len) return s.chosen[0];
	if (s.current >= 0) return s.current;
	app.ui.error("this is a workspace root without a package; choose a member with -p <name>");
	return -1;
}

fn int cmd_add(App* app, String spec, AddOptions opts)
{
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	app.ui.header("add", spec);
	s.print_warnings(app);
	sz t = edited_package(app, &s);
	if (t < 0) return 2;
	Manifest* m = &s.manifests[t];
	String dir = s.projects[t].root;
	Dep? d = parse_spec(spec, &opts);
	if (catch d)
	{
		app.ui.error(string::tformat("cannot read '%s' as a dependency", spec));
		app.ui.hint(
			"use a path (./lib), github:user/repo[@tag|#rev], a git URL, or ns/name@version (see `c3ro info ns/name`); at most one of --tag, --rev, --branch; --build for git and path only"
		);
		return 2;
	}
	if (d.source == PATH && !sys::is_abs(d.location))
	{
		// paths are relative to c3ro.json; the user typed one relative to the current directory
		String abs = sys::tnormal(string::tformat("%s/%s", sys::tcwd()!!, d.location))!!;
		// a path typed relative stays relative, so the project (or workspace) can move
		String loc = workspace::trelative(dir, abs);
		d.location.free(mem);
		d.location = loc.copy(mem);
	}
	if (d.build.len && !sys::is_abs(d.build))
	{
		// --build is typed relative to the current directory, and stored relative to c3ro.json
		String abs = sys::tnormal(string::tformat("%s/%s", sys::tcwd()!!, d.build))!!;
		String rel = workspace::trelative(dir, abs);
		d.build.free(mem);
		d.build = rel.copy(mem);
	}
	if (d.source == GIT && d.ref_kind == NONE && @ok(s.manifests[0].override(d.name)))
	{
		// the override replaces the request, so the repository's default branch is never looked up
		app.ui.error(string::tformat("'%s' is overridden in c3ro.json; give the git dependency a ref", d.name));
		app.ui.hint("add --tag, --rev or --branch");
		d.free();
		return 2;
	}
	if (m.find(d.name) >= 0)
	{
		app.ui.error(string::tformat("'%s' is already a dependency; remove it first", d.name));
		d.free();
		return 1;
	}
	// c3ro.json is written last: a file that cannot be written must stop the add before the lock changes
	if (!can_write_manifest(app, &s.projects[t]))
	{
		d.free();
		return 1;
	}
	String added = d.name.copy(mem);
	defer added.free(mem);
	m.deps.push(d);
	s.pkgs[t].m = m;
	// the library's own name wins unless --name was given
	if (!s.sync(app, SYNC, "", opts.name.len ? "" : added, t)) return 1;
	// REQ-LUA-002: `recipes/<name>.lua` is found without "build", but only at the root of a workspace
	Dep* last = &m.deps[^1];
	String build = last.build.starts_with("./") ? last.build[2..] : last.build;
	if (dir == s.root().root && build == string::tformat("recipes/%s.lua", last.name))
	{
		last.build.free(mem);
		last.build = { };
	}
	if (catch m.save(dir))
	{
		app.ui.error("cannot write c3ro.json");
		return 1;
	}
	app.ui.ok(s.projects[t].rel.len ? string::tformat("%s/c3ro.json updated", s.projects[t].rel) : "c3ro.json updated");
	return 0;
}

fn int cmd_remove(App* app, String name)
{
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	app.ui.header("remove", name);
	s.print_warnings(app);
	sz t = edited_package(app, &s);
	if (t < 0) return 2;
	Manifest* m = &s.manifests[t];
	sz i = m.find(name);
	if (i < 0)
	{
		app.ui.error(string::tformat("'%s' is not a dependency", name));
		return 1;
	}
	if (!can_write_manifest(app, &s.projects[t])) return 1;
	m.deps[i].free();
	m.deps.remove_at(i);
	if (!s.sync(app, SYNC)) return 1;
	if (catch m.save(s.projects[t].root))
	{
		app.ui.error("cannot write c3ro.json");
		return 1;
	}
	app.ui.ok(string::tformat("removed %s", name));
	return 0;
}

fn int cmd_fetch(App* app, SyncMode mode, String only)
{
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	app.ui.header(mode == UPDATE ? "update" : "fetch", only.len ? only : "all");
	s.print_warnings(app);
	sz direct;
	bool known;
	foreach (&m : s.manifests)
	{
		direct += m.deps.len();
		if (m.find(only) >= 0) known = true;
	}
	if (only.len && !known)
	{
		// a dependency of a dependency, or an override, is known by its entry in c3ro.lock
		Lock l;
		defer l.free();
		if (try l.load(s.root().root)) foreach (&e : l.entries) if (e.name == only) known = true;
	}
	if (only.len && !known)
	{
		app.ui.error(string::tformat("'%s' is not a dependency", only));
		return 1;
	}
	if (!s.sync(app, mode, only)) return 1;
	app.ui.ok(direct ? "dependencies ready" : "no dependencies");
	return 0;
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
	if (try cwd = sys::tcwd())
	{
		// REQ-WS-002: in a workspace, the root's fetch-url
		if (try ws_root = workspace::tfind_root(cwd))
		{
			if (try p = project::load(ws_root))
			{
				if (p.fetch_url.len) argv.push_all({ "--fetch-url", p.fetch_url.tcopy() });
				p.free();
			}
		}
		else if (try root = project::find_root(cwd))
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
