<* Resolving and materializing dependencies (REQ-DEP-002, 003, 005, 006, 008). *>
module c3ro;
import std::io, std::io::file, std::io::path, std::encoding::json, std::encoding::hex, std::hash::sha256, std::collections::object, std::collections::list;
import cubiq, c3ro::ui, c3ro::project, c3ro::toolchain, c3ro::manifest, c3ro::lock, c3ro::projedit, c3ro::jsonw, c3ro::sys;

excuse DEP_FAILED;

enum SyncMode
{
	FROZEN,  // build, run, test: use the lock file as is
	SYNC,    // fetch, add, remove: keep locked entries, resolve the rest, write the lock file
	UPDATE,  // update: resolve again
}

const String DEPS_DIR = ".c3ro/deps";

<* Per-dependency failure text, shown after the spinner line. Temp memory. *>
String dep_error @local;

<* Record why and give the fault: `return fail_dep(...)~;` or `x ?? fail_dep(...)~!`. *>
fn fault fail_dep(String why) @local
{
	dep_error = why;
	return DEP_FAILED;
}

<* Run git; on failure keep its output in dep_error. *>
fn void? git(String[] args) @local
{
	List{String} argv;
	argv.tinit();
	argv.push("git");
	argv.push_all(args);
	DString out = dstring::temp();
	int? rc = toolchain::run_capture(argv.array_view(), &out);
	if (catch rc) return fail_dep("could not run git; install it to use git dependencies")~;
	if (rc != 0) return fail_dep(string::tformat("git %s failed:\n%s", args[0], out.str_view().trim()))~;
}

fn String? git_output(String[] args) @local
{
	List{String} argv;
	argv.tinit();
	argv.push("git");
	argv.push_all(args);
	DString out = dstring::temp();
	int rc = toolchain::run_capture(argv.array_view(), &out) ?? -1;
	if (rc != 0) return DEP_FAILED~;
	return out.str_view().trim();
}

<* A file name made from any string: [A-Za-z0-9._-] kept, the rest '_'. Temp memory. *>
fn String tsanitize(String s)
{
	DString out = dstring::temp();
	foreach (c : s) out.append_char(c.is_alnum() || c == '.' || c == '-' ? c : '_');
	return out.str_view();
}

<* Clone the mirror, or fetch into it. *>
fn void? git_fetch(String url, String mirror) @local
{
	if (file::is_dir(mirror))
	{
		git({ "--git-dir", mirror, "fetch", "--quiet", "--prune", "--force", "--tags", "origin" })!;
		return;
	}
	path::mkdir(path::tnew(mirror).parent()!, true)!;
	git({ "clone", "--quiet", "--mirror", url, mirror })!;
}

fn String? resolve_commit(String mirror, Dep* d) @local
{
	String spec;
	switch (d.ref_kind)
	{
		case TAG: spec = string::tformat("refs/tags/%s^{commit}", d.ref);
		case BRANCH: spec = string::tformat("refs/heads/%s^{commit}", d.ref);
		case REV: spec = string::tformat("%s^{commit}", d.ref);
		case NONE: unreachable("ref resolved before");
	}
	String? c = git_output({ "--git-dir", mirror, "rev-parse", "--verify", "--quiet", spec });
	if (catch c) return fail_dep(string::tformat("%s '%s' not found in %s", manifest::ref_name(d.ref_kind), d.ref, d.location))~;
	return c;
}

<* An unpacked copy of `commit` in the cache, shared by every project. *>
fn String? checkout(String cache, String url, String mirror, String commit) @local
{
	String dir = string::tformat("%s/src/%s-%s", cache, tsanitize(url), commit[:12]);
	if (file::is_dir(dir)) return dir;
	String tmp = dir.tconcat(".tmp");
	if (file::is_dir(tmp)) path::rmtree(path::tnew(tmp)!)!;
	git({ "clone", "--quiet", "--shared", "--no-checkout", mirror, tmp })!;
	git({ "-C", tmp, "checkout", "--quiet", "--detach", commit })!;
	sys::rename(tmp, dir) ?? fail_dep(string::tformat("cannot move %s into place", tmp))~!;
	return dir;
}

<*
 The library inside `dir`: an unpacked .c3l (manifest.json), or a project with a source-lib target,
 built with c3c. Sets `provides`. Temp memory.
*>
fn String? library_in(String dir, String* provides) @local
{
	String manifest_json = dir.tconcat("/manifest.json");
	if (file::is_file(manifest_json))
	{
		Object* o = json::tparse((String)file::load_temp(manifest_json)!) ?? fail_dep(string::tformat("%s is not valid JSON", manifest_json))~!;
		*provides = o.get_string("provides") ?? fail_dep(string::tformat("%s has no \"provides\"", manifest_json))~!;
		return dir;
	}
	String project_json = dir.tconcat("/project.json");
	if (!file::is_file(project_json)) return fail_dep(string::tformat("%s has neither manifest.json nor project.json", dir))~;
	Object* o = json::tparse((String)file::load_temp(project_json)!) ?? fail_dep(string::tformat("%s is not valid JSON", project_json))~!;
	String target;
	if (try targets = o.get("targets"))
	{
		targets.@each_entry(; String name, Object* t)
		{
			if (!target.len && (t.get_string("type") ?? "") == "source-lib") target = name;
		};
	}
	if (!target.len) return fail_dep(string::tformat("%s has no source-lib target", project_json))~;
	DString out = dstring::temp();
	int? rc = toolchain::run_capture({ toolchain::tc3c(), "build", target, "--path", dir }, &out);
	if (catch rc) return fail_dep(string::tformat("could not run '%s'", toolchain::tc3c()))~;
	if (rc != 0) return fail_dep(string::tformat("building %s failed:\n%s", target, out.str_view().trim()))~;
	*provides = target;
	return string::tformat("%s/%s/%s.c3l", dir, o.get_string("output") ?? "out", target);
}

<* `ns/name@version` (maybe after `url:`) → `name`. Temp memory. *>
fn String registry_name(String spec) @local
{
	String last = spec[(spec.rindex_of("/") ?? -1) + 1..];
	return last[:last.index_of("@") ?? last.len];
}

<*
 REQ-DEP-004: the .c3l of a registry dependency, `<cache>/registry/<sha256>/<name>.c3l`. A locked sha256
 already in the cache needs no network; otherwise `c3c fetch` downloads it (checking `pinned` when set)
 and c3ro hashes the file. Sets `sha`. Temp memory.
*>
fn String? registry_lib(Project* p, String cache, String spec, String pinned, String* sha) @local
{
	String name = registry_name(spec);
	if (pinned.len)
	{
		String cached = string::tformat("%s/registry/%s/%s.c3l", cache, pinned, name);
		*sha = pinned;
		if (file::is_file(cached)) return cached;
	}
	String tmp = string::tformat("%s/registry/tmp-%s", cache, tsanitize(spec));
	if (file::is_dir(tmp)) path::rmtree(path::tnew(tmp)!)!;
	path::mkdir(path::tnew(tmp)!, true) ?? fail_dep(string::tformat("cannot create %s", tmp))~!;
	defer (void)path::rmtree(path::tnew(tmp)!!);
	List{String} argv;
	argv.tinit();
	argv.push(toolchain::tc3c());
	if (p.fetch_url.len)
	{
		argv.push("--fetch-url");
		argv.push(p.fetch_url);
	}
	argv.push_all({ "--decompress=no", "--path", tmp, "fetch", pinned.len ? string::tformat("%s:%s", spec, pinned) : spec });
	DString out = dstring::temp();
	int? rc = toolchain::run_capture(argv.array_view(), &out);
	if (catch rc) return fail_dep(string::tformat("could not run '%s'", toolchain::tc3c()))~;
	String file_path = string::tformat("%s/%s.c3l", tmp, name);
	if (rc != 0 || !file::is_file(file_path))
	{
		// c3c prints `Failed: '<why>'` between its own progress lines
		String why = out.str_view().trim();
		foreach (line : why.tsplit("\n")) if (line.starts_with("Failed: '")) why = line["Failed: '".len..].trim_right("'");
		return fail_dep(string::tformat("fetching %s failed: %s", spec, why))~;
	}
	char[32] digest = sha256::hash(file::load_temp(file_path)!);
	*sha = hex::tencode(digest[..]);
	String dir = string::tformat("%s/registry/%s", cache, *sha);
	path::mkdir(path::tnew(dir)!, true) ?? fail_dep(string::tformat("cannot create %s", dir))~!;
	String lib = string::tformat("%s/%s.c3l", dir, name);
	sys::rename(file_path, lib) ?? fail_dep(string::tformat("cannot move %s into place", file_path))~!;
	return lib;
}

<* Bring one dependency into `.c3ro/deps`. Returns the commit (git), the sha256 (registry) or "". `adopt`: take the library's own name. *>
fn String? materialize(Project* p, Lock* l, Dep* d, SyncMode mode, String only, bool adopt, String* detail) @local
{
	String dir;
	String commit;
	String provides;
	String lib;
	switch (d.source)
	{
		case REGISTRY:
			String cache = sys::tcache_dir() ?? fail_dep("cannot find a cache directory: set C3RO_CACHE")~!;
			Entry*? locked = l.find(d);
			bool refresh = mode == UPDATE && (only.len == 0 || only == d.name);
			String pinned = @ok(locked) && !refresh ? locked!!.commit : "";
			lib = registry_lib(p, cache, d.location, pinned, &commit)!;
			provides = registry_name(d.location);
			*detail = string::tformat("%s  %s", commit[:7], pinned.len ? "cached" : manifest::registry_version(d.location));
		case PATH:
			dir = d.location.starts_with("/") ? d.location : string::tformat("%s/%s", p.root, d.location);
			if (!file::is_dir(dir)) return fail_dep(string::tformat("%s is not a directory", dir))~;
			*detail = d.location;
		case GIT:
			String cache = sys::tcache_dir() ?? fail_dep("cannot find a cache directory: set C3RO_CACHE")~!;
			String mirror = string::tformat("%s/git/%s", cache, tsanitize(d.location));
			bool refresh = mode == UPDATE && (only.len == 0 || only == d.name);
			Entry*? locked = l.find(d);
			if (try locked && !refresh)
			{
				commit = locked.commit;
				if (!file::is_dir(mirror) || !@ok(git_output({ "--git-dir", mirror, "cat-file", "-e", commit.tconcat("^{commit}") })))
				{
					git_fetch(d.location, mirror)!;
				}
				*detail = string::tformat("%s  cached", commit[:7]);
			}
			else
			{
				git_fetch(d.location, mirror)!;
				if (d.ref_kind == NONE)
				{
					String head = git_output({ "--git-dir", mirror, "symbolic-ref", "--short", "HEAD" }) ?? fail_dep("cannot find the default branch")~!;
					d.ref_kind = BRANCH;
					d.ref = head.copy(mem);
				}
				commit = resolve_commit(mirror, d)!;
				*detail = string::tformat("%s  %s", commit[:7], d.tref());
			}
			dir = checkout(cache, d.location, mirror, commit)!;
	}
	if (d.source != REGISTRY) lib = library_in(dir, &provides)!;
	if (provides != d.name)
	{
		if (!adopt) return fail_dep(string::tformat("the library provides '%s', not '%s'; rename the dependency to '%s'", provides, d.name, provides))~;
		d.name.free(mem);
		d.name = provides.copy(mem);
	}
	sys::relink(lib, string::tformat("%s/%s/%s.c3l", p.root, DEPS_DIR, d.name)) ?? fail_dep("cannot create the link in .c3ro/deps")~!;
	return commit;
}

<*
 Make `.c3ro/deps`, c3ro.lock and project.json match `m`. Nothing is written unless every
 dependency succeeds. `adopt` names a dependency (just added) that takes its library's own name.
*>
fn bool sync_deps(App* app, Project* p, Manifest* m, SyncMode mode, String only = "", String adopt = "") => @pool()
{
	Lock l;
	defer l.free();
	if (catch l.load(p.root))
	{
		app.ui.error("c3ro.lock is not valid; delete it and run `c3ro fetch`");
		return false;
	}
	String deps_dir = string::tformat("%s/%s", p.root, DEPS_DIR);
	if (mode == FROZEN && m.deps.len() == 0 && !file::is_dir(deps_dir)) return true;
	if (mode == FROZEN && !l.satisfies(m))
	{
		app.ui.error("c3ro.lock does not match c3ro.json");
		app.ui.hint("run `c3ro fetch`");
		return false;
	}
	if (catch path::mkdir(path::tnew(deps_dir)!!, true))
	{
		app.ui.error(string::tformat("cannot create %s", deps_dir));
		return false;
	}
	if (m.deps.len()) app.ui.step("Resolving", string::tformat("%d %s", m.deps.len(), m.deps.len() == 1 ? "dep" : "deps"));
	foreach (&d : m.deps)
	{
		Spinner sp;
		if (app.ui.normal()) sp.start(&app.ui.term, d.name, "  ", ui::green());
		String detail;
		String? commit = materialize(p, &l, d, mode, only, d.name == adopt, &detail);
		if (app.ui.normal()) sp.finish();
		if (catch commit)
		{
			app.ui.task_failed(d.name);
			app.ui.error(dep_error);
			return false;
		}
		int same;
		foreach (other : m.deps) if (other.name == d.name) same++;
		if (same > 1)
		{
			app.ui.task_failed(d.name);
			app.ui.error(string::tformat("'%s' is already a dependency; remove it first", d.name));
			return false;
		}
		app.ui.task_ok(d.name, detail);
		l.set(d, commit);
	}
	l.retain(m);
	prune_links(deps_dir, m);
	if (mode != FROZEN)
	{
		l.c3c = (toolchain::version() ?? "").copy(mem);
		String lock_path = p.root.tconcat("/c3ro.lock");
		String old = (String)(file::load_temp(lock_path) ?? "");
		if (old != l.tformat())
		{
			if (catch l.save(p.root))
			{
				app.ui.error("cannot write c3ro.lock");
				return false;
			}
		}
	}
	return update_project_json(app, p, m);
}

<* Remove links in .c3ro/deps for dependencies no longer in `m`. *>
fn void prune_links(String deps_dir, Manifest* m) @local
{
	PathList? entries = path::ls(tmem, path::tnew(deps_dir)!!);
	if (catch entries) return;
	foreach (e : entries)
	{
		String n = e;
		if (!n.ends_with(".c3l")) continue;
		if (m.find(n[:n.len - 4]) < 0) (void)sys::remove_link(string::tformat("%s/%s", deps_dir, n));
	}
}

<* REQ-DEP-006: `.c3ro/deps` in dependency-search-paths, all names in dependencies. *>
fn bool update_project_json(App* app, Project* p, Manifest* m) @local
{
	String file_path = p.root.tconcat("/project.json");
	String text = (String)(file::load_temp(file_path) ?? "");
	Object*? o = json::tparse(text);
	if (catch o)
	{
		app.ui.error("project.json is not valid JSON");
		return false;
	}
	List{String} search;
	search.tinit();
	if (try paths = o.get("dependency-search-paths"))
	{
		for (sz i = 0; i < paths.get_len(); i++) search.push(paths.get_string_at(i) ?? "");
	}
	if (!search.contains(DEPS_DIR)) search.push(DEPS_DIR);
	List{String} names;
	names.tinit();
	foreach (d : m.deps) names.push(d.name);
	String? first = projedit::tset(text, "dependency-search-paths", jsonw::tarray(search.array_view()));
	String? edited = projedit::tset(first ?? text, "dependencies", jsonw::tarray(names.array_view()));
	if (!@ok(first) || !@ok(edited))
	{
		app.ui.error("cannot update project.json: it is not a JSON object");
		return false;
	}
	String result = edited!!;
	if (result == text) return true;
	if (catch file::save(file_path, result))
	{
		app.ui.error("cannot write project.json");
		return false;
	}
	app.ui.ok("project.json updated");
	return true;
}
