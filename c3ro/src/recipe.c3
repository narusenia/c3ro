<* Lua build recipes (REQ-LUA-002, REQ-LUA-003, ADR-0005, ADR-0006). *>
module c3ro::recipe;
import std::io, std::thread, std::io::file, std::io::path, std::sort, std::encoding::hex, std::hash::sha256, std::collections::list;
import cubiq, c3ro::lua, c3ro::ui, c3ro::jsonw, c3ro::toolchain, c3ro::sys;

excuse RECIPE_FAILED;

<* Why the last call on this thread failed. Temp memory. *>
tlocal String last_error;

const String[*] RESULT_KEYS = { "provides", "sources", "c_sources", "linked_libs", "link", "version" };

<*
 REQ-LUA-002: the recipe for dependency `name`. `build` (the entry's own path) is relative to `base`,
 the directory of the c3ro.json that asks for it; `root` is the project's root; `asker` the workspace or
 package root around `base` when that is another project, else ""; `dep_dir` the checkout. NOT_FOUND when
 there is none. Sets `from_dep` for a recipe that comes from another project. Temp memory.
*>
fn String? tfind(String root, String base, String asker, String name, String build, String dep_dir, bool* from_dep)
{
	*from_dep = false;
	String consumer = string::tformat("%s/recipes/%s.lua", root, name);
	// for a dependency of a dependency, the consumer's own recipes/ comes before the asker's "build" (REQ-LUA-002)
	if (build.len && asker.len && file::is_file(consumer)) return consumer;
	if (build.len)
	{
		String f = sys::is_abs(build) ? build : string::tformat("%s/%s", base, build);
		if (!file::is_file(f))
		{
			last_error = string::tformat("recipe %s not found", f);
			return RECIPE_FAILED~;
		}
		*from_dep = asker.len > 0; // another package's "build"
		return f;
	}
	if (file::is_file(consumer)) return consumer;
	String asked = string::tformat("%s/recipes/%s.lua", asker, name);
	if (asker.len && file::is_file(asked))
	{
		*from_dep = true;
		return asked;
	}
	String own = dep_dir.tconcat("/c3ro.build.lua");
	if (dep_dir.len && file::is_file(own))
	{
		*from_dep = true;
		return own;
	}
	return NOT_FOUND~;
}

<* Hex sha256 of a file. Temp memory. *>
fn String? tsha256(String file)
{
	char[32] digest = sha256::hash(file::load_temp(file)!);
	return hex::tencode(digest[..]);
}

<* Hex sha256 over the paths and contents of the files in `dir`, without `.git/` and `.c3ro/`. Temp memory. *>
fn String? tsha256_dir(String dir)
{
	Sha256 h;
	h.init();
	List{String} files;
	files.tinit();
	foreach (f : path::ls(tmem, path::tnew(dir)!, true, false, "", true)!)
	{
		String rel = sys::tslashes((String)f); // .git\ on Windows
		if (!rel.starts_with(".git/") && !rel.starts_with(".c3ro/")) files.push(rel);
	}
	quicksort(files.array_view(), fn int (String a, String b) => a.compare_to(b));
	foreach (rel : files)
	{
		h.update(rel);
		h.update("\0");
		h.update(file::load_temp(string::tformat("%s/%s", dir, rel))!);
		h.update("\0");
	}
	char[32] digest = h.final();
	return hex::tencode(digest[..]);
}

<* c3c's name of the host target: "macos-aarch64", "linux-x64", "windows-x64". *>
fn String target_os() => env::DARWIN ? "macos" : env::LINUX ? "linux" : env::WIN32 ? "windows" : "unknown";
fn String target_arch() => env::AARCH64 ? "aarch64" : env::X86_64 ? "x64" : "unknown";
fn String ttarget() => string::tformat("%s-%s", target_os(), target_arch());

<* The library a recipe built before into `built`, if any. Temp memory. *>
fn String? tcached(String built)
{
	if (!file::is_dir(built)) return NOT_FOUND~;
	foreach (e : path::ls(tmem, path::tnew(built)!)!)
	{
		String n = (String)e;
		if (n.ends_with(".c3l") && file::is_dir(string::tformat("%s/%s", built, n))) return string::tformat("%s/%s", built, n);
	}
	return NOT_FOUND~;
}

// One recipe runs at a time: it changes the current directory. The Lua callbacks report to these.
Mutex running @local;
Tasks* progress @local;
sz progress_task @local;
DString output @local; // heap: output of the last c3ro.run
bool echo_output @local; // a task (REQ-CLI-010): the commands' output goes to the terminal as it comes

<* Before recipes may run on several threads. *>
fn void? init() => running.init();
fn void destroy() => running.destroy();

<*
 REQ-LUA-003: run the recipe `file` (shown as `shown` in messages) for the dependency checked out in
 `source_dir`, then assemble the library it describes into `<built>/<provides>.c3l`. The recipe's
 scratch directory is `<built>/out`. Relative paths in the recipe start at `source_dir`. Returns the
 library's path; on failure `last_error` says why. `tasks` (may be null) shows the commands' output on
 line `task`. Recipes wait for each other. `target` (`os-arch`) is what the library is for, `cc` its C
 compiler ("" for the host's `cc`). Temp memory.
*>
fn String? run(String file, String shown, String source_dir, String built, Tasks* tasks, sz task, String target, String cc)
{
	running.lock();
	defer running.unlock();
	String text = (String)file::load_temp(file) ?? fail(string::tformat("cannot read %s", file))~!;
	if (file::is_dir(built)) path::rmtree(path::tnew(built)!)!;
	String out_dir = built.tconcat("/out");
	path::mkdir(path::tnew(out_dir)!, true) ?? fail(string::tformat("cannot create %s", out_dir))~!;
	lua::State* l = lua::new_state();
	if (!l) return fail("cannot create a Lua state")~;
	defer lua::close(l);
	lua::open_libs(l);
	set_api(l, source_dir, out_dir, target, cc);
	progress = tasks;
	progress_task = task;
	output.init(mem);
	defer output.free();
	String cwd = (String)path::tcwd()!;
	path::chdir(source_dir) ?? fail(string::tformat("cannot enter %s", source_dir))~!;
	defer (void)path::chdir(cwd);
	if (lua::load_buffer(l, text.ptr, text.len, string::tformat("@%s", shown).zstr_tcopy()) != lua::OK)
	{
		return fail(lua::to_string(l, -1).tcopy())~;
	}
	if (lua::pcall(l, 0, 1, 0) != lua::OK)
	{
		String why = lua::to_string(l, -1).tcopy();
		String out = output.str_view().trim();
		return fail(out.len ? string::tformat("%s\n%s", why, out.tcopy()) : why)~;
	}
	Result r;
	read_result(l, shown, &r)!;
	return assemble(&r, built, target);
}

<*
 REQ-CLI-010: run the Lua task `file` in `dir` with the recipe API (`c3ro.run`, `c3ro.fs`, `c3ro.env`, ...) and
 `c3ro.args`; the commands' output is shown as it comes, and `c3ro.out_dir` is `<dir>/.c3ro/task`. On failure
 `last_error` says why. Temp memory.
*>
fn void? run_task(String file, String shown, String dir, String[] args, String target, String cc)
{
	String text = (String)file::load_temp(file) ?? fail(string::tformat("cannot read %s", file))~!;
	String out_dir = dir.tconcat("/.c3ro/task");
	path::mkdir(path::tnew(out_dir)!, true) ?? fail(string::tformat("cannot create %s", out_dir))~!;
	lua::State* l = lua::new_state();
	if (!l) return fail("cannot create a Lua state")~;
	defer lua::close(l);
	lua::open_libs(l);
	set_api(l, dir, out_dir, target, cc);
	(void)lua::get_global(l, "c3ro");
	lua::create_table(l);
	foreach (i, a : args)
	{
		lua::push_string(l, a);
		lua::raw_seti(l, -2, (long)i + 1);
	}
	lua::set_field(l, -2, "args");
	lua::pop(l, 1);
	output.init(mem);
	defer output.free();
	echo_output = true;
	defer echo_output = false;
	String cwd = (String)path::tcwd()!;
	path::chdir(dir) ?? fail(string::tformat("cannot enter %s", dir))~!;
	defer (void)path::chdir(cwd);
	if (lua::load_buffer(l, text.ptr, text.len, string::tformat("@%s", shown).zstr_tcopy()) != lua::OK)
	{
		return fail(lua::to_string(l, -1).tcopy())~;
	}
	if (lua::pcall(l, 0, 0, 0) != lua::OK) return fail(lua::to_string(l, -1).tcopy())~;
}

fn fault fail(String why) @local
{
	last_error = why;
	return RECIPE_FAILED;
}

<* The `c3ro` global table of a recipe. *>
fn void set_api(lua::State* l, String source_dir, String out_dir, String target, String cc) @local
{
	sz dash = target.index_of("-") ?? target.len;
	lua::create_table(l);
	lua::push_string(l, source_dir);
	lua::set_field(l, -2, "source_dir");
	lua::push_string(l, out_dir);
	lua::set_field(l, -2, "out_dir");
	lua::create_table(l);
	lua::push_string(l, target[:dash]);
	lua::set_field(l, -2, "os");
	lua::push_string(l, dash < target.len ? target[dash + 1..] : "");
	lua::set_field(l, -2, "arch");
	lua::set_field(l, -2, "target");
	lua::push_string(l, cc.len ? cc : env::WIN32 ? "cl" : "cc"); // MSVC on Windows, as c3c uses (ADR-0014)
	lua::set_field(l, -2, "cc");
	lua::push_cclosure(l, &l_run);
	lua::set_field(l, -2, "run");
	lua::create_table(l);
	lua::push_cclosure(l, &l_copy);
	lua::set_field(l, -2, "copy");
	lua::push_cclosure(l, &l_mkdir);
	lua::set_field(l, -2, "mkdir");
	lua::push_cclosure(l, &l_glob);
	lua::set_field(l, -2, "glob");
	lua::push_cclosure(l, &l_exists);
	lua::set_field(l, -2, "exists");
	lua::set_field(l, -2, "fs");
	lua::set_global(l, "c3ro");
	String env = "c3ro.env = setmetatable({}, { __index = function(_, k) return os.getenv(k) end })";
	if (lua::load_buffer(l, env.ptr, env.len, "=c3ro") != lua::OK || lua::pcall(l, 0, 0, 0) != lua::OK) unreachable("c3ro.env setup");
}

// The callbacks below may raise a Lua error, which longjmps out of them: no `defer` or `@pool` around it.

<* c3ro.run(cmd, args): no shell; output goes to the progress line and, on failure, into the error. *>
fn CInt l_run(lua::State* l) @local
{
	String cmd = lua::check_string(l, 1);
	List{String} argv;
	argv.tinit();
	argv.push(cmd.tcopy());
	if (lua::type(l, 2) == lua::TTABLE)
	{
		ulong n = lua::raw_len(l, 2);
		for (ulong i = 1; i <= n; i++)
		{
			lua::raw_geti(l, 2, (long)i);
			argv.push(lua::to_string(l, -1).tcopy());
			lua::pop(l, 1);
		}
	}
	else if (lua::type(l, 2) != lua::TNIL)
	{
		return lua::raise(l, "c3ro.run: args must be a table of strings");
	}
	output.clear();
	toolchain::show(argv.array_view());
	int? rc = toolchain::run_lines(argv.array_view(), &on_line, null);
	if (catch rc) return lua::raise(l, string::tformat("cannot run '%s'", cmd));
	if (rc != 0) return lua::raise(l, string::tformat("'%s' exited with code %d", cmd, rc));
	return 0;
}

fn void on_line(void* ctx, String line) @local
{
	if (echo_output) io::printn(line);
	output.append(line);
	output.append("\n");
	String shown = ui::strip_ansi(line).trim();
	if (progress && shown.len) progress.set_detail(progress_task, shown);
}

<* c3ro.fs.copy(from, to): a file, or a directory with everything in it. Into `to` when it is a directory. *>
fn CInt l_copy(lua::State* l) @local
{
	String from = lua::check_string(l, 1);
	String to = lua::check_string(l, 2);
	if (catch copy_any(from, to)) return lua::raise(l, string::tformat("cannot copy %s to %s", from, to));
	return 0;
}

fn CInt l_mkdir(lua::State* l) @local
{
	String dir = lua::check_string(l, 1);
	Path? p = path::tnew(dir);
	if (catch p) return lua::raise(l, string::tformat("cannot create '%s': not a path", dir));
	if (catch path::mkdir(p, true)) return lua::raise(l, string::tformat("cannot create %s", dir));
	return 0;
}

fn CInt l_exists(lua::State* l) @local
{
	lua::push_boolean(l, (CInt)file::exists(lua::check_string(l, 1)));
	return 1;
}

<* c3ro.fs.glob(pattern): a list of matching files. *>
fn CInt l_glob(lua::State* l) @local
{
	String pattern = lua::check_string(l, 1);
	Match[]? found = tglob(pattern);
	if (catch found) return lua::raise(l, string::tformat("cannot list %s", pattern));
	lua::create_table(l, (CInt)found.len);
	foreach (i, m : found)
	{
		lua::push_string(l, m.path);
		lua::raw_seti(l, -2, (long)i + 1);
	}
	return 1;
}

fn void? copy_file(String from, String to) @local
{
	path::mkdir(path::tnew(to.path_tdirname()!)!, true)!;
	file::save(to, file::load_temp(from)!)!;
}

fn void? copy_any(String from, String to) @local
{
	if (file::is_dir(from))
	{
		foreach (f : path::ls(tmem, path::tnew(from)!, true, false, "", true)!)
		{
			copy_file(string::tformat("%s/%s", from, (String)f), string::tformat("%s/%s", to, (String)f))!;
		}
		return;
	}
	copy_file(from, file::is_dir(to) ? string::tformat("%s/%s", to, from.file_tbasename()!) : to)!;
}

struct Match
{
	String path; // as found: the pattern's directory part, then `rel`
	String rel; // below the pattern's directory part
}

<*
 Files matching `pattern`, sorted. `*` and `?` stay within a path segment; a `**` segment matches any
 number of them. A pattern without wildcards names a file, or a directory meaning everything in it.
 Temp memory.
*>
fn Match[]? tglob(String pattern)
{
	pattern = sys::tslashes(pattern);
	List{Match} out;
	out.tinit();
	String[] segs = pattern.tsplit("/");
	sz first = segs.len;
	foreach (i, s : segs) if (first == segs.len && (s.contains("*") || s.contains("?"))) first = i;
	if (first == segs.len)
	{
		if (file::is_dir(pattern)) return tglob(pattern.trim_right("/").tconcat("/**"));
		if (file::is_file(pattern)) out.push({ pattern, segs[^1] });
		return out.array_view();
	}
	String base = string::tjoin(segs[:first], "/");
	String dir = base.len ? base : pattern.starts_with("/") ? "/" : ".";
	if (!file::is_dir(dir)) return out.array_view();
	foreach (f : path::ls(tmem, path::tnew(dir)!, true, false, "", true)!)
	{
		String rel = sys::tslashes((String)f);
		if (match_segments(segs[first..], rel.tsplit("/"))) out.push({ base.len ? string::tformat("%s/%s", base, rel) : rel, rel });
	}
	quicksort(out.array_view(), fn int (Match a, Match b) => a.path.compare_to(b.path));
	return out.array_view();
}

fn bool match_segments(String[] pat, String[] segs)
{
	if (!pat.len) return !segs.len;
	if (pat[0] == "**")
	{
		for (sz i = 0; i <= segs.len; i++) if (match_segments(pat[1..], segs[i..])) return true;
		return false;
	}
	return segs.len > 0 && match_name(pat[0], segs[0]) && match_segments(pat[1..], segs[1..]);
}

<* `*` and `?` wildcards within one name. *>
fn bool match_name(String pat, String s)
{
	sz p;
	sz i;
	sz star = -1;
	sz mark;
	while (i < s.len)
	{
		if (p < pat.len && (pat[p] == '?' || pat[p] == s[i]))
		{
			p++;
			i++;
		}
		else if (p < pat.len && pat[p] == '*')
		{
			star = p++;
			mark = i;
		}
		else if (star >= 0)
		{
			p = star + 1;
			i = ++mark;
		}
		else
		{
			return false;
		}
	}
	while (p < pat.len && pat[p] == '*') p++;
	return p == pat.len;
}

<* What a recipe returns (REQ-LUA-003). Temp memory. *>
struct Result
{
	String provides;
	String version;
	List{String} sources;
	List{String} c_sources;
	List{String} linked_libs;
	List{String} link;
}

<* The table on top of the stack as a Result. *>
fn void? read_result(lua::State* l, String shown, Result* r) @local
{
	r.sources.tinit();
	r.c_sources.tinit();
	r.linked_libs.tinit();
	r.link.tinit();
	if (lua::type(l, -1) != lua::TTABLE) return fail(string::tformat("%s must return a table describing the library", shown))~;
	lua::push_nil(l);
	while (lua::next(l, -2) != 0)
	{
		String key = lua::type(l, -2) == lua::TSTRING ? lua::to_string(l, -2).tcopy() : "?";
		switch (key)
		{
			case "provides": r.provides = string_value(l, shown, key)!;
			case "version": r.version = string_value(l, shown, key)!;
			case "sources": list_value(l, shown, key, &r.sources)!;
			case "c_sources": list_value(l, shown, key, &r.c_sources)!;
			case "linked_libs": list_value(l, shown, key, &r.linked_libs)!;
			case "link": list_value(l, shown, key, &r.link)!;
			default:
				return fail(string::tformat("%s: unknown key '%s' in the result (use %s)", shown, key, string::tjoin(&RESULT_KEYS, ", ")))~;
		}
		lua::pop(l, 1);
	}
	if (!r.provides.len) return fail(string::tformat("%s: the result has no \"provides\"", shown))~;
}

fn String? string_value(lua::State* l, String shown, String key) @local
{
	if (lua::type(l, -1) != lua::TSTRING) return fail(string::tformat("%s: \"%s\" must be a string", shown, key))~;
	return lua::to_string(l, -1).tcopy();
}

fn void? list_value(lua::State* l, String shown, String key, List{String}* to) @local
{
	if (lua::type(l, -1) != lua::TTABLE) return fail(string::tformat("%s: \"%s\" must be a list of strings", shown, key))~;
	ulong n = lua::raw_len(l, -1);
	for (ulong i = 1; i <= n; i++)
	{
		bool ok = lua::raw_geti(l, -1, (long)i) == lua::TSTRING;
		if (ok) to.push(lua::to_string(l, -1).tcopy());
		lua::pop(l, 1);
		if (!ok) return fail(string::tformat("%s: \"%s\" must be a list of strings", shown, key))~;
	}
}

<* `<built>/<provides>.c3l` from `r`: sources in src/, C sources in csrc/, binaries in linked-libs/<target>/. *>
fn String? assemble(Result* r, String built, String target) @local
{
	String lib = string::tformat("%s/%s.c3l", built, r.provides);
	String tmp = lib.tconcat(".tmp");
	if (file::is_dir(tmp)) path::rmtree(path::tnew(tmp)!)!;
	path::mkdir(path::tnew(tmp)!, true) ?? fail(string::tformat("cannot create %s", tmp))~!;
	copy_matches(r.sources.array_view(), "sources", tmp.tconcat("/src"))!;
	copy_matches(r.c_sources.array_view(), "c_sources", tmp.tconcat("/csrc"))!;
	foreach (pat : r.linked_libs)
	{
		Match[] found = tglob(pat) ?? fail(string::tformat("cannot list %s", pat))~!;
		if (!found.len) return fail(string::tformat("linked_libs: %s matches no file", pat))~;
		foreach (m : found)
		{
			String to = string::tformat("%s/linked-libs/%s/%s", tmp, target, m.path.file_tbasename()!);
			copy_file(m.path, to) ?? fail(string::tformat("cannot copy %s", m.path))~!;
		}
	}
	DString json = dstring::temp();
	json.appendf("{\n  \"provides\": %s", jsonw::tquote(r.provides));
	if (r.version.len) json.appendf(",\n  \"version\": %s", jsonw::tquote(r.version));
	if (r.sources.len()) json.append(",\n  \"sources\": [ \"src/**\" ]");
	if (r.c_sources.len()) json.append(",\n  \"c-sources\": [ \"csrc/**\" ],\n  \"c-include-dirs\": [ \"csrc\" ]");
	if (r.linked_libs.len() || r.link.len())
	{
		json.append(",\n  \"linklib-dir\": \"linked-libs\"");
		json.appendf(",\n  \"targets\": { %s: { \"linked-libraries\": %s } }", jsonw::tquote(target), jsonw::tarray(r.link.array_view()));
	}
	json.append("\n}\n");
	file::save(tmp.tconcat("/manifest.json"), json.str_view()) ?? fail("cannot write manifest.json")~!;
	sys::rename(tmp, lib) ?? fail(string::tformat("cannot move %s into place", tmp))~!;
	return lib;
}

fn void? copy_matches(String[] patterns, String key, String to) @local
{
	foreach (pat : patterns)
	{
		Match[] found = tglob(pat) ?? fail(string::tformat("cannot list %s", pat))~!;
		if (!found.len) return fail(string::tformat("%s: %s matches no file", key, pat))~;
		foreach (m : found) copy_file(m.path, string::tformat("%s/%s", to, m.rel)) ?? fail(string::tformat("cannot copy %s", m.path))~!;
	}
}
