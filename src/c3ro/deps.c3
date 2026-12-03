<* Resolving and materializing dependencies (REQ-DEP-002, 003, 005, 006, 008). *>
module c3ro;
import std::io, std::math, std::sort, std::io::file, std::io::path, std::encoding::json, std::encoding::hex, std::hash::sha256, std::collections::object, std::collections::list;
import cubiq, c3ro::ui, c3ro::recipe, c3ro::project, c3ro::toolchain, c3ro::manifest, c3ro::lock, c3ro::projedit, c3ro::jsonw, c3ro::sys;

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

<* `file` relative to the project root when inside it. Temp memory. *>
fn String tshown(Project* p, String file) @local => file.starts_with(p.root.tconcat("/")) ? file[p.root.len + 1..] : file;

<*
 REQ-LUA-002, REQ-LUA-004: the library a recipe builds from the checkout `dir`, or NOT_FOUND without a
 recipe. It runs only when nothing was built for this commit and recipe sha256 yet. Sets `sha`.
*>
fn String? recipe_lib(Project* p, Dep* d, Entry* locked, SyncMode mode, String base, String dir, String commit, Spinner* sp, String* sha) @local
{
	bool from_dep;
	String? file = recipe::tfind(p.root, base, d.name, d.build, dir, &from_dep);
	if (catch err = file)
	{
		if (err != NOT_FOUND) return fail_dep(recipe::last_error)~;
		if (mode == FROZEN && locked && locked.recipe.len) return fail_dep("its recipe is gone since c3ro.lock was written; run `c3ro fetch`")~;
		return NOT_FOUND~;
	}
	String shown = tshown(p, file);
	*sha = recipe::tsha256(file) ?? fail_dep(string::tformat("cannot read %s", shown))~!;
	if (mode == FROZEN && locked && locked.recipe != *sha) return fail_dep(string::tformat("%s changed since c3ro.lock was written; run `c3ro fetch`", shown))~;
	String built;
	if (d.source == GIT)
	{
		String cache = sys::tcache_dir() ?? fail_dep("cannot find a cache directory: set C3RO_CACHE")~!;
		built = string::tformat("%s/built/%s-%s-%s", cache, tsanitize(d.location), commit[:12], (*sha)[:12]);
	}
	else
	{
		// a path dependency has no commit: its files take the commit's place in the key
		String files = recipe::tsha256_dir(dir) ?? fail_dep(string::tformat("cannot read %s", dir))~!;
		built = string::tformat("%s/.c3ro/built/%s-%s-%s", p.root, tsanitize(d.name), files[:12], (*sha)[:12]);
	}
	if (try lib = recipe::tcached(built)) return lib;
	if (from_dep)
	{
		String notice = string::tformat("  !  running %s from %s (recipes are not sandboxed)\n", shown, d.name);
		if (sp) sp.print(notice, ui::yellow());
	}
	return recipe::run(file, shown, dir, built, sp) ?? fail_dep(string::tformat("recipe %s failed:\n%s", shown, recipe::last_error))~!;
}

<*
 Bring one dependency into `.c3ro/deps`. Returns the commit (git), the sha256 (registry) or "". `adopt`:
 take the library's own name. `base`: where relative paths of the request start. Sets `recipe_sha` when
 a recipe built it. `sp`: the progress line, null when quiet.
*>
fn String? materialize(Project* p, Lock* l, Dep* d, SyncMode mode, String only, bool adopt, String base, Spinner* sp, String* detail, String* src, String* recipe_sha) @local
{
	String dir;
	String commit;
	String provides;
	String lib;
	Entry*? locked = l.find(d);
	if (mode == FROZEN && d.source != PATH && !@ok(locked)) return fail_dep("not in c3ro.lock; run `c3ro fetch`")~;
	bool refresh = mode == UPDATE && (only.len == 0 || only == d.name);
	switch (d.source)
	{
		case REGISTRY:
			String cache = sys::tcache_dir() ?? fail_dep("cannot find a cache directory: set C3RO_CACHE")~!;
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
	*src = dir;
	if (d.source != REGISTRY)
	{
		String? built = recipe_lib(p, d, l.find(d) ?? null, mode, base, dir, commit, sp, recipe_sha);
		if (catch err = built)
		{
			if (err != NOT_FOUND) return err~;
			lib = library_in(dir, &provides)!;
		}
		else
		{
			lib = library_in(built, &provides)!;
			*detail = detail.tconcat("  recipe");
		}
	}
	if (provides != d.name)
	{
		if (!adopt) return fail_dep(string::tformat("the library provides '%s', not '%s'; rename the dependency to '%s'", provides, d.name, provides))~;
		d.name.free(mem);
		d.name = provides.copy(mem);
	}
	sys::relink(lib, string::tformat("%s/%s/%s.c3l", p.root, DEPS_DIR, d.name)) ?? fail_dep("cannot create the link in .c3ro/deps")~!;
	return commit;
}

<* One request in the dependency tree (REQ-DEP-007). *>
struct Node
{
	Dep dep;       // heap copy, after overrides
	String commit; // heap: what it resolved to
	String recipe; // heap: sha256 of the recipe that built it, or ""
	sz parent;     // index in Resolver.nodes; -1: asked for by c3ro.json
	int depth;
	bool repeat;   // the name was requested before; not resolved again
	bool conflict; // ... with a different request
}

struct Resolver
{
	App* app;
	Project* p;
	Manifest* m;
	Lock* lock;
	SyncMode mode;
	String only;
	String adopt;
	List{Node} nodes;
	bool conflict;
}

fn void Resolver.free(&self) @local
{
	foreach (&n : self.nodes)
	{
		n.dep.free();
		n.commit.free(mem);
		n.recipe.free(mem);
	}
	self.nodes.free();
}

fn bool same_request(Dep* a, Dep* b) @local => a.source == b.source && a.location == b.location && a.tref() == b.tref();

<* `git https://x tag:v1`. Temp memory. *>
fn String tdescribe(Dep* d) @local => string::tformat("%s %s %s", manifest::source_name(d.source), d.location, d.tref()).trim();

<*
 Resolve `req` (asked for by node `parent`, or by c3ro.json) and then what its own c3ro.json asks for.
 `base` is the directory relative paths in `req` start from. A name seen before is not resolved again;
 a different request for it is a conflict, reported after the whole tree is known.
*>
fn bool Resolver.visit(&self, Dep* req, sz parent, int depth, String base) @local
{
	Dep d = req.copy();
	bool overridden = @ok(self.m.override(d.name));
	if (overridden)
	{
		d.free();
		d = self.m.override(req.name)!!.copy();
	}
	else if (d.source == PATH && !d.location.starts_with("/") && depth > 0)
	{
		String abs = (String)path::tnew(string::tformat("%s/%s", base, d.location))!!;
		d.location.free(mem);
		d.location = abs.copy(mem);
	}
	sz first = -1;
	foreach (i, n : self.nodes) if (first < 0 && !n.repeat && n.dep.name == d.name) first = i;
	self.nodes.push({ .dep = d, .parent = parent, .depth = depth, .repeat = first >= 0 });
	sz me = self.nodes.len() - 1;
	if (first >= 0)
	{
		if (!same_request(&self.nodes[first].dep, &self.nodes[me].dep))
		{
			self.nodes[me].conflict = true;
			self.conflict = true;
		}
		return true;
	}
	Ui* ui = &self.app.ui;
	String label = string::tformat("%s%s", "                "[:math::min(depth * 2, 16)], d.name);
	Spinner sp;
	if (ui.normal()) sp.start(&ui.term, label, "  ", ui::green());
	String detail;
	String dir;
	String recipe_sha;
	Dep* dep = &self.nodes[me].dep;
	String? commit = materialize(self.p, self.lock, dep, self.mode, self.only, depth == 0 && dep.name == self.adopt, base,
		ui.normal() ? &sp : null, &detail, &dir, &recipe_sha);
	if (ui.normal()) sp.finish();
	if (catch commit)
	{
		ui.task_failed(label);
		ui.error(dep_error);
		return false;
	}
	self.nodes[me].commit = commit.copy(mem);
	self.nodes[me].recipe = recipe_sha.copy(mem);
	if (depth == 0 && !overridden)
	{
		// the library's own name, the default branch: c3ro.json is saved with them
		req.free();
		*req = dep.copy();
	}
	if (depth == 0)
	{
		foreach (i, n : self.nodes)
		{
			if (i != me && n.depth == 0 && n.dep.name == dep.name)
			{
				ui.task_failed(label);
				ui.error(string::tformat("'%s' is already a dependency; remove it first", dep.name));
				return false;
			}
		}
	}
	ui.task_ok(label, detail);
	if (!dir.len || !file::is_file(dir.tconcat("/c3ro.json"))) return true;
	Manifest child;
	defer child.free();
	if (catch child.load(dir))
	{
		ui.error(string::tformat("%s: %s", dep.name, child.error.len ? child.error : "cannot read c3ro.json"));
		return false;
	}
	// `overrides` of dependencies are ignored
	foreach (&c : child.deps) if (!self.visit(c, me, depth + 1, dir)) return false;
	return true;
}

<* The tree with each request; requests of conflicting names in red. *>
fn void Resolver.print_conflicts(&self) @local
{
	List{String} names;
	names.tinit();
	foreach (n : self.nodes) if (n.conflict && !names.contains(n.dep.name)) names.push(n.dep.name);
	Ui* ui = &self.app.ui;
	ui.error(string::tformat("different requests for %s", string::tjoin(names.array_view(), ", ")));
	sz width;
	foreach (n : self.nodes) width = math::max(width, (sz)n.depth * 2 + n.dep.name.len);
	foreach (&n : self.nodes)
	{
		DString head = dstring::temp();
		head.append("    ");
		for (int i = 0; i < n.depth * 2; i++) head.append_char(' ');
		head.append(n.dep.name);
		while (head.len() < width + 4) head.append_char(' ');
		String line = string::tformat("%s  %s\n", head.str_view(), tdescribe(&n.dep));
		ui.term.print(line, names.contains(n.dep.name) ? ui::red() : ui::dim());
	}
	ui.hint("pin one in \"overrides\" of c3ro.json");
}

<* Who asked for `name`: "(root)" or dependency names, comma separated. Temp memory. *>
fn String Resolver.tby(&self, String name) @local
{
	List{String} by;
	by.tinit();
	foreach (n : self.nodes)
	{
		if (n.dep.name != name) continue;
		String who = n.parent < 0 ? "(root)" : self.nodes[n.parent].dep.name;
		if (!by.contains(who)) by.push(who);
	}
	quicksort(by.array_view(), fn int(String a, String b) => a.compare_to(b));
	return string::tjoin(by.array_view(), ",");
}

<*
 Make `.c3ro/deps`, c3ro.lock and project.json match `m` and what its dependencies ask for. c3ro.lock and
 project.json are written only when every dependency succeeds. `adopt` names a dependency (just added)
 that takes its library's own name.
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
	Resolver r = { .app = app, .p = p, .m = m, .lock = &l, .mode = mode, .only = only, .adopt = adopt };
	r.nodes.init(mem);
	defer r.free();
	foreach (&d : m.deps) if (!r.visit(d, -1, 0, p.root)) return false;
	if (r.conflict)
	{
		r.print_conflicts();
		return false;
	}
	List{String} names;
	names.tinit();
	foreach (&n : r.nodes)
	{
		if (n.repeat) continue;
		names.push(n.dep.name);
		l.set(&n.dep, n.commit, r.tby(n.dep.name), n.recipe);
	}
	quicksort(names.array_view(), fn int(String a, String b) => a.compare_to(b));
	l.retain(names.array_view());
	prune_links(deps_dir, names.array_view());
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
	return update_project_json(app, p, names.array_view());
}

<* Remove links in .c3ro/deps for libraries not in `names`. *>
fn void prune_links(String deps_dir, String[] names) @local
{
	PathList? entries = path::ls(tmem, path::tnew(deps_dir)!!);
	if (catch entries) return;
	foreach (e : entries)
	{
		String n = e;
		if (!n.ends_with(".c3l")) continue;
		bool keep;
		foreach (name : names) if (name == n[:n.len - 4]) keep = true;
		if (!keep) (void)sys::remove_link(string::tformat("%s/%s", deps_dir, n));
	}
}

<* REQ-DEP-006: `.c3ro/deps` in dependency-search-paths, all names in dependencies. *>
fn bool update_project_json(App* app, Project* p, String[] names) @local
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
	String? first = projedit::tset(text, "dependency-search-paths", jsonw::tarray(search.array_view()));
	String? edited = projedit::tset(first ?? text, "dependencies", jsonw::tarray(names));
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
