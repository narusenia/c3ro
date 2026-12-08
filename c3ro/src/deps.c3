<* Resolving and materializing dependencies (REQ-DEP-002, 003, 005, 006, 008). *>
module c3ro;
import std::io, std::thread, std::math, std::sort, std::io::file, std::io::path, std::encoding::json, std::encoding::hex, std::hash::sha256, std::collections::object, std::collections::list, std::compression::zip;
import cubiq, c3ro::ui, c3ro::recipe, c3ro::project, c3ro::toolchain, c3ro::manifest, c3ro::lock, c3ro::projedit, c3ro::jsonw, c3ro::sys, c3ro::workspace, c3ro::bundle;

excuse DEP_FAILED;

enum SyncMode
{
	FROZEN, // build, run, test, package with --locked: use the lock file as is
	AUTO, // build, run, test, package: like SYNC, but write the lock file only when its entries change
	SYNC, // fetch, add, remove: keep locked entries, resolve the rest, write the lock file
	UPDATE, // update: resolve again
}

const String DEPS_DIR = ".c3ro/deps";

<* `--offline`: dependencies come from the cache only; anything not there fails instead of being fetched. *>
bool offline;

<* REQ-LUA-005: a recipe of a dependency that "policy": "ask" stopped: { dependency, sha256, file as shown }. *>
struct Untrusted
{
	String name;
	String sha;
	String shown;
}

<* The recipes the running sync_all stopped at, for Scope.sync to ask about; heap. *>
List{Untrusted} untrusted;
Mutex untrusted_lock @local;
Manifest* trust_settings @local;

fn void clear_untrusted()
{
	foreach (u : untrusted)
	{
		u.name.free(mem);
		u.sha.free(mem);
		u.shown.free(mem);
	}
	untrusted.clear();
}

<* Per-dependency failure text, shown after the spinner line. Temp memory. *>
tlocal String dep_error @local;

<* Record why and give the fault: `return fail_dep(...)~;` or `x ?? fail_dep(...)~!`. *>
fn fault fail_dep(String why) @local
{
	dep_error = why;
	return DEP_FAILED;
}

<* Run git; on failure keep its output in dep_error. *>
fn void? git(String[] args)
{
	List{String} argv;
	argv.tinit();
	argv.push("git");
	argv.push_all(args);
	toolchain::show(argv.array_view());
	DString out = dstring::temp();
	int? rc = toolchain::run_capture(argv.array_view(), &out);
	if (catch rc) return fail_dep("could not run git; install it to use git dependencies")~;
	if (rc != 0) return fail_dep(string::tformat("git %s failed:\n%s", args[0], out.str_view().trim()))~;
}

fn String? git_output(String[] args)
{
	List{String} argv;
	argv.tinit();
	argv.push("git");
	argv.push_all(args);
	toolchain::show(argv.array_view());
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

<* A directory with its parents; also fine when another job made it first (they run in parallel). *>
fn void? mkdir_all(String dir)
{
	if (file::is_dir(dir)) return;
	String parent = dir.path_tdirname()!;
	if (parent.len && parent != dir) mkdir_all(parent)!;
	// one level at a time: path::mkdir with parents fails when another job creates a parent meanwhile
	if (catch err = path::mkdir(path::tnew(dir)!))
	{
		if (!file::is_dir(dir)) return err~;
	}
}

<* Clone the mirror, or fetch into it. *>
fn void? git_fetch(String url, String mirror)
{
	if (offline)
	{
		// what the mirror already has is all there is
		if (file::is_dir(mirror)) return;
		return fail_dep(string::tformat("%s is not in the cache, and --offline does not fetch it", url))~;
	}
	if (file::is_dir(mirror))
	{
		git({ "--git-dir", mirror, "fetch", "--quiet", "--prune", "--force", "--tags", "origin" })!;
		return;
	}
	mkdir_all(mirror.path_tdirname()!) ?? fail_dep(string::tformat("cannot create the parent of %s", mirror))~!;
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

<* Where `checkout` puts `commit` of `url`. Temp memory. *>
fn String tcheckout_dir(String cache, String url, String commit) @local
{
	return string::tformat("%s/src/%s-%s", cache, tsanitize(url), commit[:12]);
}

<* An unpacked copy of `commit` in the cache, shared by every project. *>
fn String? checkout(String cache, String url, String mirror, String commit) @local
{
	String dir = tcheckout_dir(cache, url, commit);
	if (file::is_dir(dir)) return dir;
	String tmp = dir.tconcat(".tmp");
	if (file::is_dir(tmp)) path::rmtree(path::tnew(tmp)!)!;
	git({ "clone", "--quiet", "--shared", "--no-checkout", mirror, tmp })!;
	git({ "-C", tmp, "checkout", "--quiet", "--detach", commit })!;
	sys::rename(tmp, dir) ?? fail_dep(string::tformat("cannot move %s into place", tmp))~!;
	return dir;
}

<* The name of the first source-lib target in `dir`'s project.json, or "". Temp memory. *>
fn String tsource_lib(String dir) @local
{
	char[]? data = file::load_temp(dir.tconcat("/project.json"));
	if (catch data) return "";
	Object*? o = json::tparse((String)data);
	if (catch o) return "";
	String target;
	if (try targets = o.get("targets"))
	{
		targets.@each_entry(; String name, Object* t)
		{
			if (!target.len && (t.get_string("type") ?? "") == "source-lib") target = name;
		};
	}
	return target;
}

<*
 REQ-DEP-010: `dir` is a workspace root without a library of its own. The member whose library (source-lib
 target) or directory is named `want`, which is the repository's name when no name was given; failing that, with
 `adopt` (a name not chosen yet), the only library member.
 Temp memory.
*>
fn String? tworkspace_member(String dir, String want, bool adopt) @local
{
	Workspace? ws = workspace::load(dir);
	if (catch ws) return fail_dep(workspace::last_error)~;
	defer ws.free();
	List{String} libs;
	List{String} dirs;
	libs.tinit();
	dirs.tinit();
	foreach (mb : ws.members)
	{
		String lib = tsource_lib(mb.dir);
		if (!lib.len) continue;
		if (lib == want || mb.name == want) return mb.dir.tcopy();
		libs.push(lib);
		dirs.push(mb.dir.tcopy());
	}
	if (adopt && libs.len() == 1) return dirs[0];
	if (!libs.len()) return fail_dep("the workspace has no library members")~;
	String list = string::tjoin(libs.array_view(), ", ");
	if (adopt) return fail_dep(string::tformat("the workspace has several libraries (%s); choose one with --name", list))~;
	return fail_dep(string::tformat("the workspace has no library '%s'; it has %s", want, list))~;
}

<*
 The library inside `dir`: an unpacked .c3l (manifest.json), or a project with a source-lib target,
 built with c3c. Sets `provides`. Temp memory.
*>
fn String? library_in(String dir, String* provides, bool fixed = false, String cross = "") @local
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
	String output = string::tformat("%s/%s", dir, o.get_string("output") ?? "out");
	List{String} argv;
	argv.tinit();
	argv.push_all({ toolchain::tc3c(), "build", target, "--path", dir });
	String t = cross.len ? cross : toolchain::host_target_arg();
	if (t.len) argv.push_all({ "--target", t });
	// a workspace member with the root's "output" (REQ-WS-005)
	String here = sys::tnormal(dir) ?? dir;
	foreach (pkg : syncing)
	{
		if (!pkg.output.len || (sys::tnormal(pkg.dir) ?? pkg.dir) != here) continue;
		output = pkg.output;
		argv.push_all({ "--build-dir", output, "--output-dir", output });
	}
	*provides = target;
	String lib = string::tformat("%s/%s.c3l", output, target);
	// a git checkout in the cache never changes, and other projects may be reading the .c3l built in it
	if (fixed && file::is_file(lib)) return lib;
	toolchain::show(argv.array_view());
	DString out = dstring::temp();
	int? rc = toolchain::run_capture(argv.array_view(), &out);
	if (catch rc) return fail_dep(string::tformat("could not run '%s'", toolchain::tc3c()))~;
	if (rc != 0) return fail_dep(string::tformat("building %s failed:\n%s", target, out.str_view().trim()))~;
	return lib;
}

<* The manifest.json in the packed .c3l `file`. Temp memory. *>
fn String? tc3l_manifest(String file) @local
{
	ZipArchive? z = zip::open(tmem, file);
	if (catch z) return fail_dep(string::tformat("%s is not a .c3l (zip) file", file))~;
	defer (void)z.close();
	char[] data = z.read_file_all(tmem, "manifest.json") ?? fail_dep(string::tformat("%s has no manifest.json", file))~!;
	return (String)data;
}

<* "provides" of the manifest in the packed .c3l `file`. Temp memory. *>
fn String? tc3l_provides(String file) @local
{
	Object* o = json::tparse(tc3l_manifest(file)!) ?? fail_dep(string::tformat("the manifest.json of %s is not valid JSON", file))~!;
	return (o.get_string("provides") ?? fail_dep(string::tformat("the manifest.json of %s has no \"provides\"", file))~!).tcopy();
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
		// the name says which bytes it should hold; a damaged file is fetched again
		if (file::is_file(cached))
		{
			if (tfile_sha256(cached) == pinned) return cached;
			(void)file::delete(cached);
		}
	}
	if (offline) return fail_dep(string::tformat("%s is not in the cache, and --offline does not fetch it", spec))~;
	String tmp = string::tformat("%s/registry/tmp-%s", cache, tsanitize(spec));
	if (file::is_dir(tmp)) path::rmtree(path::tnew(tmp)!)!;
	mkdir_all(tmp) ?? fail_dep(string::tformat("cannot create %s", tmp))~!;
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
	toolchain::show(argv.array_view());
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
	*sha = tfile_sha256(file_path);
	if (!sha.len) return fail_dep(string::tformat("cannot read %s", file_path))~;
	String dir = string::tformat("%s/registry/%s", cache, *sha);
	mkdir_all(dir) ?? fail_dep(string::tformat("cannot create %s", dir))~!;
	String lib = string::tformat("%s/%s.c3l", dir, name);
	// the path is named by the sha256: a file already there with these bytes is kept (Windows cannot rename over it)
	if (file::is_file(lib))
	{
		if (tfile_sha256(lib) == *sha) return lib;
		(void)file::delete(lib);
	}
	sys::rename(file_path, lib) ?? fail_dep(string::tformat("cannot move %s into place", file_path))~!;
	return lib;
}

<* The lock of the global cache, held while dependencies are resolved; none when there is no cache directory. *>
fn File? lock_cache(App* app)
{
	String cache = sys::tcache_dir()!;
	mkdir_all(cache)!;
	File f = file::open(cache.tconcat("/lock"), "a")!;
	sys::keep_from_children(f);
	if (sys::try_lock(f)) return f;
	app.ui.step("Waiting", "for another c3ro using the cache");
	if (catch err = sys::lock(f))
	{
		(void)f.close();
		return err~;
	}
	return f;
}

<* The sha256 of a file in hex, or "" when it cannot be read. Temp memory. *>
fn String tfile_sha256(String file) @local
{
	String? bytes = (String)file::load_temp(file);
	if (catch bytes) return "";
	char[32] digest = sha256::hash(bytes);
	return hex::tencode(digest[..]);
}

<* `file` relative to the project root when inside it. Temp memory. *>
fn String tshown(Project* p, String file) @local => file.starts_with(p.root.tconcat("/")) ? file[p.root.len + 1..] : file;

<*
 REQ-LUA-002, REQ-LUA-004: the library a recipe builds from the checkout `dir`, or NOT_FOUND without a
 recipe. It runs only when nothing was built for this commit and recipe sha256 yet. Sets `sha`.
*>
fn String? recipe_lib(
	Project* p,
	Dep* d,
	Entry* locked,
	SyncMode mode,
	String base,
	String dir,
	String commit,
	Tasks* tasks,
	sz task,
	String* sha,
	bool sha_only = false
) @local
{
	bool from_dep;
	// a dependency's own dependencies may use the recipes/ of the workspace or package that asks for them
	String asker = sys::tnormal(base) ?? base;
	// only the consumer's own packages (the project, the workspace's members) are skipped: one nested in it is another
	foreach (pkg : syncing) if ((sys::tnormal(pkg.dir) ?? pkg.dir) == asker) asker = "";
	if (asker == (sys::tnormal(p.root) ?? p.root)) asker = "";
	if (asker.len)
	{
		// a member of another workspace asks with that workspace's recipes/
		if (try ws_root = workspace::tfind_root(asker))
		{
			if (ws_root != p.root)
			{
				if (try ws = workspace::load(ws_root))
				{
					if (@ok(ws.at(asker))) asker = ws_root;
					ws.free();
				}
			}
		}
	}
	String? file = recipe::tfind(p.root, base, asker, d.name, d.build, dir, &from_dep);
	if (catch err = file)
	{
		if (err != NOT_FOUND) return fail_dep(recipe::last_error)~;
		if (mode == FROZEN && locked && locked.recipe.len) return fail_dep(
			"its recipe is gone since c3ro.lock was written; run `c3ro fetch`, or build without --locked"
		)~;
		return NOT_FOUND~;
	}
	String shown = tshown(p, file);
	*sha = recipe::tsha256(file) ?? fail_dep(string::tformat("cannot read %s", shown))~!;
	if (mode == FROZEN && locked && locked.recipe != *sha) return fail_dep(
		string::tformat("%s changed since c3ro.lock was written; run `c3ro fetch`, or build without --locked", shown)
	)~;
	if (sha_only) return ""; // REQ-DEP-013, REQ-WS-006: locked like a build would lock it, not run
	String built;
	if (d.source == GIT)
	{
		String cache = sys::tcache_dir() ?? fail_dep("cannot find a cache directory: set C3RO_CACHE")~!;
		built = string::tformat("%s/built/%s-%s-%s-%s", cache, tsanitize(d.location), commit[:12], (*sha)[:12], p.ttarget());
	}
	else
	{
		// a path dependency has no commit: its files take the commit's place in the key
		String files = recipe::tsha256_dir(dir) ?? fail_dep(string::tformat("cannot read %s", dir))~!;
		built = string::tformat("%s/.c3ro/built/%s-%s-%s-%s", p.root, tsanitize(d.name), files[:12], (*sha)[:12], p.ttarget());
	}
	if (try lib = recipe::tcached(built)) return lib;
	if (from_dep && trust_settings)
	{
		String policy = trust_settings.recipe_policy.len ? trust_settings.recipe_policy : "ask";
		if (policy == "deny") return fail_dep(string::tformat("%s of %s is a recipe of a dependency, and \"recipes\" denies those", shown, d.name))~;
		if (policy == "ask" && !trust_settings.trusts(d.name, *sha))
		{
			untrusted_lock.lock();
			untrusted.push({ d.name.copy(mem), sha.copy(mem), shown.copy(mem) });
			untrusted_lock.unlock();
			return fail_dep(string::tformat("the recipe %s of %s (sha256 %s) is not trusted yet", shown, d.name, *sha))~;
		}
	}
	if (from_dep)
	{
		String notice = string::tformat("  !  running %s from %s (recipes are not sandboxed)\n", shown, d.name);
		// a warning, so -q (no progress lines) shows it too
		if (tasks) tasks.print(notice, ui::yellow());
		if (!tasks) io::eprint(notice);
	}
	return recipe::run(
		file,
		shown,
		dir,
		built,
		tasks,
		task,
		p.ttarget(),
		p.cross_cc
	) ?? fail_dep(string::tformat("recipe %s failed:\n%s", shown, recipe::last_error))~!;
}

<*
 Bring one dependency into `.c3ro/deps`. Returns the commit (git), the sha256 (registry) or "". `adopt`:
 take the library's own name. `base`: where relative paths of the request start. Sets `recipe_sha` when
 a recipe built it. `tasks`: the progress lines (line `task` is this one), null when quiet.
*>
fn String? materialize(
	Project* p,
	Lock* l,
	Dep* d,
	SyncMode mode,
	String only,
	bool adopt,
	String base,
	Tasks* tasks,
	sz task,
	String* detail,
	String* src,
	String* recipe_sha,
	bool skip = false,
	bool idle = false
) @local
{
	bool platform_skip = skip;
	skip = skip || idle;
	String dir;
	String commit;
	String provides;
	String lib;
	Entry*? locked = l.find(d);
	if (mode == FROZEN && d.source != PATH && !@ok(locked)) return fail_dep("not in c3ro.lock; run `c3ro fetch`, or build without --locked")~;
	bool refresh = mode == UPDATE && (only.len == 0 || only == d.name);
	if (mode == UPDATE && !refresh && d.source == GIT)
	{
		// `update alpha` moves the other members of alpha's repository too, so they stay on one commit (REQ-DEP-010)
		foreach (&e : l.entries) if (e.name == only && e.source == GIT && e.location == d.location) refresh = true;
	}
	switch (d.source)
	{
		case REGISTRY:
			if (skip && @ok(locked) && !refresh)
			{
				// a registry library carries no c3ro.json: the lock alone holds what a build would lock
				commit = locked!!.commit;
				*detail = string::tformat("%s  cached", commit[:7]);
				break;
			}
			String cache = sys::tcache_dir() ?? fail_dep("cannot find a cache directory: set C3RO_CACHE")~!;
			String pinned = @ok(locked) && !refresh ? locked!!.commit : "";
			lib = registry_lib(p, cache, d.location, pinned, &commit)!;
			provides = registry_name(d.location);
			*detail = string::tformat("%s  %s", commit[:7], pinned.len ? "cached" : manifest::registry_version(d.location));
		case PATH:
			dir = sys::is_abs(d.location) ? d.location : string::tformat("%s/%s", p.root, d.location);
			*detail = d.location;
			// a packed .c3l, as c3c makes it or a release carries it
			if (file::is_file(dir) && dir.ends_with(".c3l"))
			{
				lib = dir;
				if (!skip) provides = tc3l_provides(dir)!;
				dir = ""; // a .c3l carries no c3ro.json: nothing to read dependencies from
				break;
			}
			if (platform_skip && !file::exists(dir)) break; // another platform's path need not be here
			if (!file::is_dir(dir)) return fail_dep(string::tformat("%s is neither a directory nor a .c3l file", dir))~;
		case GIT:
			String cache = sys::tcache_dir() ?? fail_dep("cannot find a cache directory: set C3RO_CACHE")~!;
			String mirror = string::tformat("%s/git/%s", cache, tsanitize(d.location));
			if (try locked && !refresh)
			{
				commit = locked.commit;
				if (!file::is_dir(mirror) || !@ok(git_output({ "--git-dir", mirror, "cat-file", "-e", commit.tconcat("^{commit}") })))
				{
					if (offline && file::is_dir(
						mirror
					)) return fail_dep(
						string::tformat("commit %s of %s is not in the cache, and --offline does not fetch it", commit[:7], d.location)
					)~;
					git_fetch(d.location, mirror)!;
				}
				*detail = string::tformat("%s  cached", commit[:7]);
			}
			else
			{
				git_fetch(d.location, mirror)!;
				if (d.ref_kind == NONE)
				{
					String head = git_output(
						{ "--git-dir", mirror, "symbolic-ref", "--short", "HEAD" }
					) ?? fail_dep("cannot find the default branch")~!;
					d.ref_kind = BRANCH;
					d.ref = head.copy(mem);
				}
				commit = resolve_commit(mirror, d)!;
				*detail = string::tformat("%s  %s", commit[:7], d.tref());
			}
			dir = checkout(cache, d.location, mirror, commit)!;
	}
	if (d.source != REGISTRY && !lib.len && file::is_dir(
		dir
	) && !file::is_file(dir.tconcat("/manifest.json")) && !tsource_lib(dir).len && workspace::is_root(dir))
	{
		dir = tworkspace_member(dir, d.name, adopt)!;
	}
	if (skip)
	{
		// REQ-DEP-013: resolved and locked like the others, so every machine writes the same c3ro.lock; not built
		*src = file::is_dir(dir) ? dir : "";
		if (try e = locked) *recipe_sha = e.recipe;
		if (d.source != REGISTRY && !lib.len && file::is_dir(dir))
		{
			// the recipe's sha256 as a build would record it, so c3ro.lock does not depend on what was built
			*recipe_sha = "";
			if (catch err = recipe_lib(p, d, locked ?? null, mode, base, dir, commit, null, 0, recipe_sha, true))
			{
				if (err != NOT_FOUND) return err~;
			}
		}
		*detail = detail.tconcat(platform_skip ? "  (not for this target)" : "  (not built now)");
		mark_used(lib);
		mark_used(dir);
		if (d.source == GIT) mark_used(string::tformat("%s/git/%s", sys::tcache_dir() ?? "", tsanitize(d.location)));
		return commit;
	}
	*src = dir;
	if (d.source != REGISTRY && !lib.len)
	{
		String? built = recipe_lib(p, d, l.find(d) ?? null, mode, base, dir, commit, tasks, task, recipe_sha);
		if (catch err = built)
		{
			if (err != NOT_FOUND) return err~;
			lib = library_in(dir, &provides, d.source == GIT, p.cross)!;
		}
		else
		{
			lib = library_in(built, &provides, false, p.cross)!;
			*detail = detail.tconcat("  recipe");
		}
	}
	if (provides != d.name)
	{
		if (!adopt) return fail_dep(
			string::tformat("the library provides '%s', not '%s'; rename the dependency to '%s'", provides, d.name, provides)
		)~;
		d.name.free(mem);
		d.name = provides.copy(mem);
	}
	sys::relink(lib, string::tformat("%s/%s/%s.c3l", p.root, DEPS_DIR, d.name)) ?? fail_dep("cannot create the link in .c3ro/deps")~!;
	// `cache prune` keeps what a build used lately
	mark_used(lib);
	mark_used(dir);
	if (d.source == GIT) mark_used(string::tformat("%s/git/%s", sys::tcache_dir() ?? "", tsanitize(d.location)));
	return commit;
}

<* One request in the dependency tree (REQ-DEP-007). *>
struct Node
{
	Dep dep; // heap copy, after overrides
	String commit; // heap: what it resolved to
	String recipe; // heap: sha256 of the recipe that built it, or ""
	String dir; // heap: the directory the library came from, or ""
	sz parent; // index in Resolver.nodes; -1: asked for by c3ro.json
	String owner; // the package whose c3ro.json led here: "(root)" or a member's name; borrowed
	int depth;
	bool repeat; // the name was requested before; not resolved again
	bool skip; // REQ-DEP-013: for another platform (itself or what asked for it); locked, not built
	bool idle; // REQ-WS-006: asked for only by packages this command does not build; locked, not built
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
	String owner; // the package being visited (REQ-WS-002); borrowed
	bool idle; // the package being visited is not built by this command (REQ-WS-006)
	List{Node} nodes;
	bool conflict;
}

fn void Resolver.free(&self)
{
	foreach (&n : self.nodes)
	{
		n.dep.free();
		n.commit.free(mem);
		n.recipe.free(mem);
		n.dir.free(mem);
	}
	self.nodes.free();
}

fn bool same_request(Dep* a, Dep* b) @local => a.source == b.source && a.location == b.location && a.tref() == b.tref();

<* `git https://x tag:v1`. Temp memory. *>
fn String tdescribe(Dep* d) @local => string::tformat("%s %s %s", manifest::source_name(d.source), d.location, d.tref()).trim();

const int MAX_JOBS = 8;

<* One `materialize` call, on its own thread when others run at the same time. Heap results. *>
struct Job
{
	Resolver* r;
	sz node;
	Dep* req; // what c3ro.json holds, for depth 0
	bool overridden;
	bool adopt;
	bool skip;
	bool idle;
	String base; // borrowed
	Tasks* tasks;
	sz task;
	Thread thread;
	bool ok;
	String commit;
	String detail;
	String dir;
	String recipe;
	String error;
}

fn void Job.free(&self)
{
	self.commit.free(mem);
	self.detail.free(mem);
	self.dir.free(mem);
	self.recipe.free(mem);
	self.error.free(mem);
}

fn void Job.work(&self)
{
	Resolver* r = self.r;
	String detail;
	String dir;
	String recipe_sha;
	dep_error = "";
	String? commit = materialize(
		r.p,
		r.lock,
		&r.nodes[self.node].dep,
		r.mode,
		r.only,
		self.adopt,
		self.base,
		self.tasks,
		self.task,
		&detail,
		&dir,
		&recipe_sha,
		self.skip,
		self.idle
	);
	if (catch err = commit)
	{
		self.error = (dep_error.len ? dep_error : string::tformat("%s", err)).copy(mem);
		if (self.tasks) self.tasks.done(self.task, "✗", ui::red());
		return;
	}
	self.ok = true;
	self.commit = commit.copy(mem);
	self.detail = detail.copy(mem);
	self.dir = dir.copy(mem);
	self.recipe = recipe_sha.copy(mem);
	if (self.tasks) self.tasks.done(self.task, "✓", ui::green());
}

fn int run_job(void* arg) @local
{
	Job* j = arg;
	// only the main thread gets a temp allocator by itself
	@pool_init(mem, 64 * 1024)
	{
		j.work();
	};
	return 0;
}

<* Run the jobs, at most MAX_JOBS at once and never two for the same location at once (they share a git mirror). *>
fn void run_jobs(Job[] jobs) @local
{
	List{sz} pending;
	pending.tinit();
	for (sz k = 0; k < jobs.len; k++) pending.push(k);
	while (pending.len())
	{
		List{sz} wave;
		wave.tinit();
		List{String} locations;
		locations.tinit();
		List{sz} rest;
		rest.tinit();
		foreach (k : pending)
		{
			String loc = jobs[k].r.nodes[jobs[k].node].dep.location;
			if (wave.len() < MAX_JOBS && !locations.contains(loc))
			{
				wave.push(k);
				locations.push(loc);
			}
			else
			{
				rest.push(k);
			}
		}
		if (wave.len() == 1)
		{
			jobs[wave[0]].work();
		}
		else
		{
			List{sz} started;
			started.tinit();
			foreach (k : wave)
			{
				if (catch jobs[k].thread.create(&run_job, &jobs[k]))
				{
					jobs[k].work();
					continue;
				}
				started.push(k);
			}
			foreach (k : started) (void)jobs[k].thread.join();
		}
		pending = rest;
	}
}

fn String tlabel(int depth, String name) @local => string::tformat("%s%s", "                "[:math::min(depth * 2, 16)], name);

<*
 Resolve `reqs` (asked for by node `parent`, or by c3ro.json), at the same time, then what their own
 c3ro.json files ask for. `base` is the directory relative paths in `reqs` start from. A name seen
 before is not resolved again; a different request for it is a conflict, reported after the whole tree
 is known.
*>
fn bool Resolver.visit(&self, Dep*[] reqs, sz parent, int depth, String base)
{
	List{Job} jobs;
	jobs.init(mem);
	defer
	{
		foreach (&j : jobs) j.free();
		jobs.free();
	}
	foreach (req : reqs)
	{
		Dep d = req.copy();
		bool overridden = @ok(self.m.override(d.name));
		if (overridden)
		{
			d.free();
			d = self.m.override(req.name)!!.copy();
		}
		else if (d.source == PATH && !sys::is_abs(d.location) && (depth > 0 || base != self.p.root))
		{
			String loc = tpath_location(base, d.location, self.p.root);
			d.location.free(mem);
			d.location = loc.copy(mem);
		}
		sz first = -1;
		foreach (i, n : self.nodes) if (first < 0 && !n.repeat && n.dep.name == d.name) first = i;
		bool skip = (parent >= 0 && self.nodes[parent].skip) || !d.applies(self.p.ttarget());
		bool idle = parent >= 0 ? self.nodes[parent].idle : self.idle;
		self.nodes.push({ .dep = d, .parent = parent, .depth = depth, .repeat = first >= 0, .owner = self.owner, .skip = skip, .idle = idle });
		sz me = self.nodes.len() - 1;
		// the name was reached first for another platform only: this request, for this one, resolves it instead,
		// so the result does not depend on the order c3ro walks the graph in
		if (first >= 0 && self.nodes[first].skip && !skip && same_request(&self.nodes[first].dep, &self.nodes[me].dep))
		{
			self.nodes[first].repeat = true;
			self.nodes[me].repeat = false;
			first = -1;
		}
		if (first >= 0)
		{
			if (!same_request(&self.nodes[first].dep, &self.nodes[me].dep))
			{
				self.nodes[me].conflict = true;
				self.conflict = true;
			}
			continue;
		}
		jobs.push(
			{
				.r = self,
				.node = me,
				.req = req,
				.overridden = overridden,
				.base = base,
				.adopt = depth == 0 && d.name == self.adopt && !skip && !idle,
				.skip = skip,
				.idle = idle,
				.task = jobs.len()
			}
		);
	}
	if (!jobs.len()) return true;
	Ui* ui = &self.app.ui;
	List{String} labels;
	labels.tinit();
	foreach (j : jobs) labels.push(tlabel(depth, self.nodes[j.node].dep.name));
	Tasks tasks;
	if (ui.normal())
	{
		tasks.start(&ui.term, labels.array_view(), "  ", ui::green());
		foreach (&j : jobs) j.tasks = &tasks;
	}
	run_jobs(jobs.array_view());
	if (ui.normal()) tasks.finish();
	// final lines in request order, so the output does not depend on which job ended first
	bool ok = true;
	foreach (k, &j : jobs)
	{
		if (!j.ok)
		{
			ui.task_failed(labels[k]);
			ok = false;
			continue;
		}
		Node* n = &self.nodes[j.node];
		n.commit = j.commit.copy(mem);
		n.recipe = j.recipe.copy(mem);
		n.dir = j.dir.copy(mem);
		if (depth == 0 && !j.overridden)
		{
			// the library's own name, the default branch: c3ro.json is saved with them, a path as it was written
			String loc = j.req.location.copy(mem);
			j.req.free();
			*j.req = n.dep.copy();
			if (j.req.source == PATH)
			{
				j.req.location.free(mem);
				j.req.location = loc;
			}
			else
			{
				loc.free(mem);
			}
		}
		ui.task_ok(labels[k], j.detail);
	}
	foreach (j : jobs) if (!j.ok) ui.error(j.error);
	if (!ok) return false;
	if (depth == 0)
	{
		foreach (j : jobs)
		{
			foreach (i, n : self.nodes)
			{
				if (i != j.node && n.depth == 0 && n.owner == self.owner && n.dep.name == self.nodes[j.node].dep.name)
				{
					ui.error(string::tformat("'%s' is already a dependency; remove it first", n.dep.name));
					return false;
				}
			}
		}
	}
	foreach (j : jobs)
	{
		// an adopted name is known only now: another member may already ask for a library of that name
		if (!j.adopt) continue;
		Node* n = &self.nodes[j.node];
		foreach (i, o : self.nodes)
		{
			if (i == j.node || o.repeat || o.dep.name != n.dep.name) continue;
			n.repeat = true;
			if (!same_request(&o.dep, &n.dep))
			{
				n.conflict = true;
				self.conflict = true;
			}
			break;
		}
	}
	foreach (j : jobs)
	{
		if (!j.dir.len || !file::is_file(j.dir.tconcat("/c3ro.json"))) continue;
		Manifest child;
		defer child.free();
		if (catch child.load(j.dir))
		{
			ui.error(string::tformat("%s: %s", self.nodes[j.node].dep.name, child.error.len ? child.error : "cannot read c3ro.json"));
			return false;
		}
		// `overrides` of dependencies are ignored
		Node* from = &self.nodes[j.node];
		if (from.dep.source == GIT) same_repository(&child, j.dir, from);
		List{Dep*} kids;
		kids.tinit();
		foreach (&c : child.deps) kids.push(c);
		if (!self.visit(kids.array_view(), j.node, depth + 1, j.dir)) return false;
	}
	return true;
}

<*
 REQ-DEP-010: path dependencies of `child` (read from `dir`, inside the checkout of git node `from`) that
 point inside the same checkout become requests for the same repository and ref, so a workspace member
 brings its sibling members and c3ro.lock records no cache path.
*>
fn void same_repository(Manifest* child, String dir, Node* from) @local
{
	String? cache = sys::tcache_dir();
	if (catch cache) return;
	String top = tcheckout_dir(cache, from.dep.location, from.commit);
	top = sys::tnormal(top) ?? top;
	// only a workspace's members are found again by name; a plain repository's subdirectories are not
	if (!workspace::is_root(top)) return;
	foreach (&c : child.deps)
	{
		if (c.source != PATH || sys::is_abs(c.location)) continue;
		String abs = sys::tnormal(string::tformat("%s/%s", dir, c.location)) ?? "";
		if (abs != top && !abs.starts_with(top.tconcat("/"))) continue;
		c.source = GIT;
		c.location.free(mem);
		c.location = from.dep.location.copy(mem);
		c.ref_kind = from.dep.ref_kind;
		c.ref.free(mem);
		c.ref = from.dep.ref.copy(mem);
	}
}

<* Node indices in tree order: each node followed by the nodes it asked for. *>
fn void Resolver.tree_order(&self, sz parent, List{sz}* out)
{
	foreach (i, n : self.nodes)
	{
		if (n.parent != parent) continue;
		out.push(i);
		self.tree_order(i, out);
	}
}

<* The tree with each request; requests of conflicting names in red. *>
fn void Resolver.print_conflicts(&self)
{
	List{String} names;
	names.tinit();
	foreach (n : self.nodes) if (n.conflict && !names.contains(n.dep.name)) names.push(n.dep.name);
	Ui* ui = &self.app.ui;
	ui.error(string::tformat("different requests for %s", string::tjoin(names.array_view(), ", ")));
	sz width;
	foreach (n : self.nodes) width = math::max(width, (sz)n.depth * 2 + n.dep.name.len);
	List{sz} order;
	order.tinit();
	self.tree_order(-1, &order);
	foreach (at : order)
	{
		Node* n = &self.nodes[at];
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
fn String Resolver.tby(&self, String name)
{
	List{String} by;
	by.tinit();
	foreach (n : self.nodes)
	{
		if (n.dep.name != name) continue;
		String who = n.parent < 0 ? n.owner : self.nodes[n.parent].dep.name;
		if (!by.contains(who)) by.push(who);
	}
	quicksort(by.array_view(), fn int (String a, String b) => a.compare_to(b));
	return string::tjoin(by.array_view(), ",");
}

<*
 Where a relative path dependency written in `base` points, as recorded: relative to `root` inside it, else
 absolute. The same directory gets the same location wherever it was asked for. Temp memory.
*>
fn String tpath_location(String base, String loc, String root)
{
	String abs = sys::tnormal(string::tformat("%s/%s", base, loc))!!;
	return workspace::inside(abs, root) ? workspace::trelative(root, abs) : abs;
}

<* A package whose dependencies are resolved: the project, or a workspace member (REQ-WS-002). *>
struct Pkg
{
	String name; // "(root)" for the project or the workspace's root package, else the member's name
	String dir; // absolute
	Manifest* m;
	String output; // REQ-WS-005: absolute output directory when the workspace sets one, else ""
	bool idle; // REQ-WS-006: not built by this command (-p, "platforms"): its dependencies are locked, not built
}

<* The packages of the running sync_all, so path dependencies on members build where the members do. *>
Pkg[] syncing @local;

<*
 Make `.c3ro/deps`, c3ro.lock and project.json match `m` and what its dependencies ask for. c3ro.lock and
 project.json are written only when every dependency succeeds. `adopt` names a dependency (just added)
 that takes its library's own name.
*>
fn bool sync_deps(App* app, Project* p, Manifest* m, SyncMode mode, String only = "", String adopt = "")
{
	return sync_all(app, p, m, { { "(root)", p.root, m, "", false } }, mode, only, adopt, 0);
}

<*
 `sync_deps` for several packages that share `p.root`'s c3ro.lock and .c3ro/: a workspace. `settings` is the
 root's c3ro.json (overrides). `adopt` applies to the package at index `adopt_pkg`.
*>
fn bool sync_all(App* app, Project* p, Manifest* settings, Pkg[] pkgs, SyncMode mode, String only, String adopt, sz adopt_pkg) => @pool()
{
	syncing = pkgs;
	defer syncing = { };
	trust_settings = settings;
	defer trust_settings = null;
	if (!untrusted.allocator) untrusted.init(mem);
	clear_untrusted();
	(void)untrusted_lock.init();
	defer (void)untrusted_lock.destroy();
	(void)toolchain::host_target_arg(); // before the jobs run in threads
	Lock l;
	defer l.free();
	if (catch l.load(p.root))
	{
		app.ui.error("c3ro.lock is not valid; delete it and run `c3ro fetch`");
		return false;
	}
	String deps_dir = string::tformat("%s/%s", p.root, DEPS_DIR);
	sz direct;
	foreach (pkg : pkgs) direct += pkg.m.deps.len();
	if ((mode == FROZEN || mode == AUTO) && direct == 0 && !l.entries.len() && !file::is_dir(deps_dir)) return true;
	// --locked: the whole resolved graph must be the locked one, not only the direct requests
	String locked_text = mode == FROZEN ? l.tformat() : "";
	if (mode == FROZEN)
	{
		foreach (pkg : pkgs)
		{
			bool ok = l.satisfies(pkg.m, settings);
			if (pkg.dir != p.root)
			{
				// a member's path dependencies are recorded relative to the root
				ok = true;
				foreach (&d : pkg.m.deps)
				{
					Dep req = *(settings.override(d.name) ?? d);
					if (req.source == PATH && !sys::is_abs(
						req.location
					) && !@ok(settings.override(d.name))) req.location = tpath_location(pkg.dir, req.location, p.root);
					if (!@ok(l.find(&req))) ok = false;
				}
			}
			if (ok) continue;
			app.ui.error("c3ro.lock does not match c3ro.json");
			app.ui.hint("run `c3ro fetch`, or build without --locked");
			return false;
		}
	}
	if (catch path::mkdir(path::tnew(deps_dir)!!, true))
	{
		app.ui.error(string::tformat("cannot create %s", deps_dir));
		return false;
	}
	// other projects share the cache: a checkout, download or recipe build in progress is not theirs to remove
	File? cache_lock = lock_cache(app);
	defer if (try cache_lock) (void)cache_lock.close();
	if (direct) app.ui.step("Resolving", string::tformat("%d %s", direct, direct == 1 ? "dep" : "deps"));
	Resolver r = { .app = app, .p = p, .m = settings, .lock = &l, .mode = mode, .only = only };
	r.nodes.init(mem);
	defer r.free();
	if (catch recipe::init())
	{
		app.ui.error("cannot start recipes");
		return false;
	}
	defer recipe::destroy();
	// links made for a resolution that fails go again: c3c reads every .c3l in .c3ro/deps
	List{String} before;
	before.tinit();
	foreach (&e : l.entries) before.push(e.name.tcopy());
	// what c3ro put in project.json before: the rest of its "dependencies" was written by hand and stays
	if (try links = path::ls(tmem, path::tnew(deps_dir)!!))
	{
		foreach (f : links)
		{
			String n = (String)f;
			if (n.ends_with(".c3l") && !before.contains(n[:n.len - 4])) before.push(n[:n.len - 4].tcopy());
		}
	}
	// packages that build go first, so a library they share with an idle package is built (REQ-WS-006)
	List{sz} order;
	order.tinit();
	foreach (i, pkg : pkgs) if (!pkg.idle) order.push(i);
	foreach (i, pkg : pkgs) if (pkg.idle) order.push(i);
	foreach (i : order)
	{
		Pkg pkg = pkgs[i];
		r.owner = pkg.name;
		r.idle = pkg.idle;
		r.adopt = i == adopt_pkg ? adopt : "";
		List{Dep*} roots;
		roots.tinit();
		foreach (&d : pkg.m.deps) roots.push(d);
		if (!r.visit(roots.array_view(), -1, 0, pkg.dir))
		{
			prune_links(deps_dir, before.array_view());
			return false;
		}
	}
	if (r.conflict)
	{
		r.print_conflicts();
		prune_links(deps_dir, before.array_view());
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
	quicksort(names.array_view(), fn int (String a, String b) => a.compare_to(b));
	l.retain(names.array_view());
	if (mode == FROZEN && l.tformat() != locked_text)
	{
		prune_links(deps_dir, before.array_view());
		app.ui.error("c3ro.lock does not match c3ro.json");
		app.ui.hint("run `c3ro fetch`, or build without --locked");
		return false;
	}
	List{String} linked;
	linked.tinit();
	// a link stays while any request of the name is for this target (an idle package's included)
	foreach (&n : r.nodes) if (!n.skip && !linked.contains(n.dep.name)) linked.push(n.dep.name);
	prune_links(deps_dir, linked.array_view());
	// project.json first: when one cannot be written, c3ro.lock is left as it was
	foreach (pkg : pkgs)
	{
		// an idle package keeps its project.json until a command builds it
		if (pkg.idle || !file::is_file(pkg.dir.tconcat("/project.json"))) continue;
		List{String} own;
		own.tinit();
		foreach (n : r.nodes) if (n.depth == 0 && n.owner == pkg.name && !n.skip) r.reach(n.dep.name, &own);
		quicksort(own.array_view(), fn int (String a, String b) => a.compare_to(b));
		bool changed;
		if (!update_project_json(app, pkg.dir, p.root, own.array_view(), before.array_view(), &changed)) return false;
		if (!changed) continue;
		// a member packed as a path dependency above was packed from the old project.json: its .c3l lists the
		// old dependencies, which the members that use it would look for
		String here = sys::tnormal(pkg.dir) ?? pkg.dir;
		foreach (&n : r.nodes)
		{
			// a library a recipe built is not packed from project.json
			if (n.repeat || n.skip || n.idle || n.dep.source != PATH || n.recipe.len) continue;
			String abs = sys::is_abs(n.dep.location) ? n.dep.location : string::tformat("%s/%s", p.root, n.dep.location);
			if ((sys::tnormal(abs) ?? abs) != here) continue;
			String provides;
			if (catch library_in(pkg.dir, &provides, false, p.cross))
			{
				app.ui.error(string::tformat("%s: %s", n.dep.name, dep_error.len ? dep_error : "cannot build the library again"));
				return false;
			}
			break;
		}
	}
	if (!r.fix_packed()) return false;
	if (mode != FROZEN)
	{
		String lock_path = p.root.tconcat("/c3ro.lock");
		// git may check c3ro.lock out with CRLF line ends; that alone is no change
		String old = ((String)(file::load_temp(lock_path) ?? "")).treplace("\r\n", "\n");
		// AUTO: another c3c version alone does not rewrite the lock file
		if (mode != AUTO || old != l.tformat())
		{
			l.c3c.free(mem);
			l.c3c = toolchain::version() ?? "".copy(mem);
		}
		if (old != l.tformat())
		{
			if (catch l.save(p.root))
			{
				app.ui.error("cannot write c3ro.lock");
				return false;
			}
			if (mode == AUTO && old.len) app.ui.step("Updated", "c3ro.lock", "(it did not match c3ro.json)");
			if (mode == AUTO && !old.len) app.ui.step("Created", "c3ro.lock");
		}
	}
	return true;
}

<*
 REQ-DEP-010: a library packed from a project.json that c3ro did not write for this target (a dependency's, such
 as a workspace member reached by git) lists in its .c3l what its c3ro.json asks for here. The corrected .c3l
 goes beside the packed one, named by target: other projects, building for other targets, may read that one.
*>
fn bool Resolver.fix_packed(&self)
{
	String target = self.p.ttarget();
	foreach (i, n : self.nodes)
	{
		if (n.repeat || n.skip || n.idle || n.recipe.len || !n.dir.len) continue;
		if (!file::is_file(n.dir.tconcat("/c3ro.json")) || !file::is_file(n.dir.tconcat("/project.json"))) continue;
		if (file::is_file(n.dir.tconcat("/manifest.json"))) continue;
		dep_error = "";
		if (catch self.fix_one(i, n, target))
		{
			self.app.ui.error(string::tformat("%s: %s", n.dep.name, dep_error.len ? dep_error : "cannot rewrite the manifest of its .c3l"));
			return false;
		}
	}
	return true;
}

fn void? Resolver.fix_one(&self, sz i, Node n, String target)
{
	String provides;
	// already packed by materialize: this finds it again without building it
	String lib = library_in(n.dir, &provides, true, self.p.cross)!;
	String text = tc3l_manifest(lib)!;
	Object* o = json::tparse(text) ?? fail_dep(string::tformat("the manifest.json of %s is not valid JSON", lib))~!;
	List{String} want;
	want.tinit();
	// names c3ro does not resolve were written by hand and stay, as in update_project_json
	foreach (d : bundle::tstrings(o, "dependencies"))
	{
		bool ours;
		foreach (m : self.nodes) if (m.dep.name == d) ours = true;
		if (!ours && !want.contains(d)) want.push(d);
	}
	List{String} own;
	own.tinit();
	foreach (c : self.nodes) if (c.parent == (sz)i && !c.skip) self.reach(c.dep.name, &own);
	quicksort(own.array_view(), fn int (String a, String b) => a.compare_to(b));
	foreach (d : own) if (!want.contains(d)) want.push(d);
	String[] listed = bundle::tstrings(o, "dependencies");
	bool same = listed.len == want.len();
	foreach (d : listed) if (!want.contains(d)) same = false;
	if (same) return;
	String fixed = projedit::tset(text, "dependencies", jsonw::tarray(want.array_view())) ?? fail_dep("its manifest.json is not a JSON object")~!;
	String out = string::tformat("%s.%s.c3l", lib[:lib.len - 4], target);
	// a git checkout never changes: a copy for this target with this manifest is already right
	if (n.dep.source != GIT || !file::is_file(out) || (tc3l_manifest(out) ?? "") != fixed)
	{
		Lib packed = bundle::tload(provides, lib) ?? fail_dep(string::tformat("cannot read %s", lib))~!;
		packed.files.push({ "manifest.json", fixed });
		bundle::save(out, packed.files.array_view()) ?? fail_dep(string::tformat("cannot write %s", out))~!;
	}
	sys::relink(out, string::tformat("%s/%s/%s.c3l", self.p.root, DEPS_DIR, n.dep.name)) ?? fail_dep("cannot create the link in .c3ro/deps")~!;
	mark_used(out);
}

<* `name` and every name it leads to, once each. *>
fn void Resolver.reach(&self, String name, List{String}* out)
{
	if (out.contains(name)) return;
	// the request that resolved the name decides: one for another platform is not linked (REQ-DEP-013)
	foreach (n : self.nodes) if (!n.repeat && n.dep.name == name && n.skip) return;
	out.push(name);
	foreach (i, n : self.nodes)
	{
		if (n.repeat || n.dep.name != name) continue;
		foreach (c : self.nodes) if (c.parent == (sz)i && !c.skip) self.reach(c.dep.name, out);
	}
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

<*
 REQ-DEP-006: `.c3ro/deps` in dependency-search-paths, all names in dependencies. Names there that c3ro did not
 manage (`managed`: the lock's and .c3ro/deps' before this sync) were written by hand and stay first.
*>
fn bool update_project_json(App* app, String dir, String root, String[] names, String[] managed, bool* changed = null) @local
{
	String file_path = dir.tconcat("/project.json");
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
	// a workspace member uses the root's .c3ro/deps instead of its own (REQ-WS-002)
	String deps = dir == root ? DEPS_DIR : string::tformat("%s/%s", workspace::trelative(dir, root), DEPS_DIR);
	if (dir != root) while (try i = search.index_of(DEPS_DIR)) search.remove_at(i);
	if (!search.contains(deps)) search.push(deps);
	List{String} all;
	all.tinit();
	if (try listed = o.get("dependencies"))
	{
		for (sz i = 0; i < listed.get_len(); i++)
		{
			String n = listed.get_string_at(i) ?? "";
			bool ours;
			foreach (m : managed) if (m == n) ours = true;
			foreach (m : names) if (m == n) ours = true;
			if (n.len && !ours && !all.contains(n)) all.push(n);
		}
	}
	all.push_all(names);
	String? first = projedit::tset(text, "dependency-search-paths", jsonw::tarray(search.array_view()));
	String? edited = projedit::tset(first ?? text, "dependencies", jsonw::tarray(all.array_view()));
	if (!@ok(first) || !@ok(edited))
	{
		app.ui.error("cannot update project.json: it is not a JSON object");
		return false;
	}
	String result = edited!!;
	if (result == text) return true;
	if (catch sys::save_atomic(file_path, result))
	{
		app.ui.error("cannot write project.json");
		return false;
	}
	app.ui.ok(dir == root ? "project.json updated" : string::tformat("%s/project.json updated", workspace::trelative(root, dir)));
	if (changed) *changed = true;
	return true;
}
