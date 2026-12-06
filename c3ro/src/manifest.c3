<* c3ro.json (REQ-DEP-001). *>
module c3ro::manifest;
import std::io, std::io::file, std::encoding::json, std::collections::object, std::collections::list, std::sort;
import c3ro::jsonw, c3ro::ui, c3ro::sys;

excuse INVALID_MANIFEST;

enum Source
{
	PATH,
	GIT,
	REGISTRY,
}

enum RefKind
{
	NONE,
	TAG,
	REV,
	BRANCH,
}

struct Dep
{
	String name;
	Source source;
	String location; // path, git URL or registry spec
	RefKind ref_kind; // git only
	String ref;
	String build; // recipe path (M4); kept and written back
	String platforms; // REQ-DEP-013: "platforms", comma separated (`windows,linux-x64`); empty for every platform
}

<* A task of "tasks" (REQ-CLI-010). *>
struct TaskDef
{
	String name;
	String value; // a shell command or `lua:<file>`; for a command list, its words joined by "\n"
	bool list; // a command list, run without a shell
}

<* A c3fmt setting from "fmt" (REQ-CLI-006). *>
struct FmtOption
{
	String key;
	String value; // as c3fmt's config file takes it: `ALLMAN`, `100`, `true`
	bool text; // a JSON string, written back quoted
}

struct Manifest
{
	String c3c;
	String fetch_url; // registry to fetch from instead of c3c's default (REQ-DEP-004)
	List{Dep} deps;
	List{Dep} overrides; // REQ-DEP-007: replace every request of the name in the tree; read from the root only
	List{String[2]} cc; // REQ-CLI-005: { target, C compiler command } for cross builds; heap
	List{FmtOption} fmt; // REQ-CLI-006: c3fmt settings, sorted by key; read from the root only; heap
	bool workspace; // REQ-WS-001: this c3ro.json is a workspace root
	List{String} members; // paths and globs of the members; heap
	String ws_output; // REQ-WS-005: "output" of "workspace": members build into <root>/<ws_output>/<member>; heap
	String error; // why parsing failed (heap), for the message
	String recipe_policy; // REQ-LUA-005: "policy" of "recipes": ask (also when empty), allow or deny; root only; heap
	List{String[2]} trusted; // REQ-LUA-005: { dependency, sha256 } of recipes of dependencies allowed to run; heap
	List{TaskDef} tasks; // REQ-CLI-010, by name; heap
	String platforms; // REQ-WS-006: "platforms" of a member, comma separated; empty for every platform; heap
	List{String[2]} bundle_cflags; // REQ-CLI-007: { OS or target, C flags } of "bundle"."cflags"; root only; heap
}

<* "platforms" (comma separated) admits `target` (`macos-aarch64`): empty, or naming its OS or the target. *>
fn bool platforms_admit(String platforms, String target)
{
	if (!platforms.len) return true;
	String os = target[:target.index_of("-") ?? target.len];
	if (os == "mingw") os = "windows"; // c3c's mingw-x64 is a Windows target
	foreach (p : platforms.tsplit(",")) if (p == target || p == os) return true;
	return false;
}

<* REQ-WS-006: this package is built for `target`. *>
fn bool Manifest.for_target(&self, String target) => platforms_admit(self.platforms, target);

<* REQ-LUA-005: the recipe with this sha256 may run for dependency `name`. *>
fn bool Manifest.trusts(&self, String name, String sha)
{
	// the sha256 names the script; the dependency name is a label (`add` may rename the dependency afterwards)
	foreach (t : self.trusted) if (t[1] == sha) return true;
	return false;
}

<* REQ-LUA-005: trust `sha` for `name`, replacing what `name` had. *>
fn void Manifest.set_trusted(&self, String name, String sha)
{
	for (sz i = self.trusted.len(); i > 0; i--)
	{
		if (self.trusted[i - 1][0] != name) continue;
		self.trusted[i - 1][0].free(mem);
		self.trusted[i - 1][1].free(mem);
		self.trusted.remove_at(i - 1);
	}
	self.trusted.push({ name.copy(mem), sha.copy(mem) });
	quicksort(self.trusted.array_view(), fn int (String[2] a, String[2] b) => a[0].compare_to(b[0]));
}

<* The version of a registry spec `ns/name@version`, or "". *>
fn String registry_version(String spec)
{
	sz at = spec.rindex_of("@") ?? -1;
	return at > (spec.rindex_of("/") ?? -1) ? spec[at + 1..] : "";
}

fn String source_name(Source s) => s == PATH ? "path" : s == GIT ? "git" : "registry";
fn String ref_name(RefKind k) => k == TAG ? "tag" : k == REV ? "rev" : k == BRANCH ? "branch" : "";

<* `tag:v1.0`, `rev:abc`, `branch:main`, or "" (the lock file stores the request in this form). Temp memory. *>
fn String Dep.tref(&self) => self.ref_kind == NONE ? "" : string::tformat("%s:%s", ref_name(self.ref_kind), self.ref);

fn Dep Dep.copy(&self)
{
	return {
		.name = self.name.copy(mem),
		.source = self.source,
		.location = self.location.copy(mem),
		.ref_kind = self.ref_kind,
		.ref = self.ref.copy(mem),
		.build = self.build.copy(mem),
		.platforms = self.platforms.copy(mem)
	};
}

fn void Dep.free(&self)
{
	self.name.free(mem);
	self.location.free(mem);
	self.ref.free(mem);
	self.build.free(mem);
	self.platforms.free(mem);
}

<* REQ-DEP-013: the dependency is for `target` (`macos-aarch64`): no "platforms", or one naming its OS or the target. *>
fn bool Dep.applies(&self, String target) => platforms_admit(self.platforms, target);

fn void Manifest.free(&self)
{
	foreach (&d : self.deps) d.free();
	self.deps.free();
	foreach (&d : self.overrides) d.free();
	self.overrides.free();
	foreach (c : self.cc)
	{
		c[0].free(mem);
		c[1].free(mem);
	}
	self.cc.free();
	foreach (f : self.fmt)
	{
		f.key.free(mem);
		f.value.free(mem);
	}
	self.fmt.free();
	foreach (s : self.members) s.free(mem);
	self.members.free();
	foreach (t : self.trusted)
	{
		t[0].free(mem);
		t[1].free(mem);
	}
	self.trusted.free();
	foreach (c : self.bundle_cflags)
	{
		c[0].free(mem);
		c[1].free(mem);
	}
	self.bundle_cflags.free();
	self.platforms.free(mem);
	self.platforms = "";
	self.recipe_policy.free(mem);
	foreach (t : self.tasks)
	{
		t.name.free(mem);
		t.value.free(mem);
	}
	self.tasks.free();
	self.c3c.free(mem);
	self.ws_output.free(mem);
	self.fetch_url.free(mem);
	self.error.free(mem);
}

<* The override for `name`, if any. *>
fn Dep*? Manifest.override(&self, String name)
{
	foreach (&d : self.overrides) if (d.name == name) return d;
	return NOT_FOUND~;
}

<* The C compiler command c3ro.json sets for `target`, if any. *>
fn String? Manifest.cc_for(&self, String target)
{
	foreach (c : self.cc) if (c[0] == target) return c[1];
	return NOT_FOUND~;
}

fn sz Manifest.find(&self, String name)
{
	foreach (i, d : self.deps) if (d.name == name) return i;
	return -1;
}

<* Load `<root>/c3ro.json`. A missing file is an empty manifest. On INVALID_MANIFEST, `error` says why. *>
fn void? Manifest.load(&self, String root)
{
	self.deps.init(mem);
	self.overrides.init(mem);
	self.cc.init(mem);
	self.fmt.init(mem);
	self.members.init(mem);
	self.trusted.init(mem);
	self.tasks.init(mem);
	String p = root.tconcat("/c3ro.json");
	if (!file::is_file(p)) return;
	return self.parse((String)file::load_temp(p)!);
}

fn void? Manifest.parse(&self, String text)
{
	if (!self.deps.allocator) self.deps.init(mem);
	if (!self.overrides.allocator) self.overrides.init(mem);
	if (!self.cc.allocator) self.cc.init(mem);
	if (!self.fmt.allocator) self.fmt.init(mem);
	if (!self.members.allocator) self.members.init(mem);
	if (!self.trusted.allocator) self.trusted.init(mem);
	if (!self.tasks.allocator) self.tasks.init(mem);
	if (!self.bundle_cflags.allocator) self.bundle_cflags.init(mem);
	@pool()
	{
		Object*? root = json::tparse(text);
		if (catch root) return self.fail("c3ro.json is not valid JSON");
		if (!root.is_map()) return self.fail("c3ro.json must be an object");
		String? bad = NOT_FOUND~;
		root.@each_entry(; String key, Object* value)
		{
			switch (key)
			{
				case "c3c":
					if (!value.is_string()) bad = "\"c3c\" must be a string";
					if (value.is_string()) self.c3c = value.s.copy(mem);
				case "fetch-url":
					if (!value.is_string()) bad = "\"fetch-url\" must be a string";
					if (value.is_string()) self.fetch_url = value.s.copy(mem);
				case "dependencies":
					if (!value.is_map()) bad = "\"dependencies\" must be an object";
				case "overrides":
					if (!value.is_map()) bad = "\"overrides\" must be an object";
				case "cc":
					if (!value.is_map())
					{
						bad = "\"cc\" must be an object of target: command";
						break;
					}
					value.@each_entry(; String target, Object* command)
					{
						if (!command.is_string() || !command.s.len)
						{
							bad = string::tformat("\"cc\" of \"%s\" must be a command", target);
						}
						else
						{
							self.cc.push({ target.copy(mem), command.s.copy(mem) });
						}
					};
				case "fmt":
					if (!value.is_map())
					{
						bad = "\"fmt\" must be an object of c3fmt settings";
						break;
					}
					value.@each_entry(; String k, Object* v)
					{
						String? setting = tfmt_value(v);
						if (catch setting)
						{
							bad = string::tformat("\"fmt\" setting \"%s\" must be a string, an integer or a boolean", k);
						}
						else
						{
							self.fmt.push({ k.copy(mem), setting.copy(mem), v.is_string() });
						}
					};
				case "tasks":
					if (!value.is_map())
					{
						bad = "\"tasks\" must be an object of name: command";
						break;
					}
					value.@each_entry(; String name, Object* v)
					{
						if (v.is_string() && v.s.len)
						{
							self.tasks.push({ name.copy(mem), v.s.copy(mem), false });
						}
						else if (v.is_array() && v.get_len())
						{
							// shortcut: words are joined by "\n", so a word cannot hold a line break
							List{String} words;
							words.tinit();
							for (sz i = 0; i < v.get_len(); i++)
							{
								String w = v.get_string_at(i) ?? "\n";
								if (w.contains("\n")) bad = string::tformat("task \"%s\" must be a list of words", name);
								if (!w.contains("\n")) words.push(w);
							}
							self.tasks.push({ name.copy(mem), string::tjoin(words.array_view(), "\n").copy(mem), true });
						}
						else
						{
							bad = string::tformat("task \"%s\" must be a command: a string, a list of words or \"lua:<file>\"", name);
						}
					};
				case "platforms":
					List{String} list;
					list.tinit();
					for (sz i = 0; value.is_array() && i < value.get_len(); i++)
					{
						String pl = value.get_string_at(i) ?? "";
						if (!pl.len || pl.contains(",")) bad = "\"platforms\" must list OS or target names";
						list.push(pl);
					}
					if (!value.is_array() || !list.len()) bad = "\"platforms\" must be a list such as [ \"macos\" ]";
					replace(&self.platforms, string::tjoin(list.array_view(), ","));
				case "bundle":
					if (!value.is_map())
					{
						bad = "\"bundle\" must be an object such as { \"cflags\": { \"macos\": \"...\" } }";
						break;
					}
					value.@each_entry(; String k, Object* v)
					{
						if (k != "cflags" || !v.is_map()) bad = "\"bundle\" takes \"cflags\": { \"<OS or target>\": \"<flags>\" }";
						if (k == "cflags" && v.is_map()) v.@each_entry(; String target, Object* flags)
						{
							if (!target.len || target.contains(","))
							{
								bad = "\"cflags\" of \"bundle\" must be keyed by an OS or target name";
							}
							else if (!flags.is_string() || !flags.s.len)
							{
								bad = string::tformat("\"cflags\" of \"bundle\" for \"%s\" must be a string", target);
							}
							else
							{
								self.bundle_cflags.push({ target.copy(mem), flags.s.copy(mem) });
							}
						};
					};
				case "recipes":
					if (!value.is_map())
					{
						bad = "\"recipes\" must be an object such as { \"policy\": \"ask\" }";
						break;
					}
					value.@each_entry(; String k, Object* v)
					{
						if (k == "policy")
						{
							if (!v.is_string() || (v.s != "ask" && v.s != "allow" && v.s != "deny"))
							{
								bad = "\"policy\" of \"recipes\" must be \"ask\", \"allow\" or \"deny\"";
							}
							else
							{
								replace(&self.recipe_policy, v.s);
							}
						}
						else if (k == "trusted" && v.is_map())
						{
							v.@each_entry(; String name, Object* sha)
							{
								if (!sha.is_string() || sha.s.len != 64)
								{
									bad = string::tformat("\"trusted\" recipe of \"%s\" must be its sha256", name);
								}
								else
								{
									self.trusted.push({ name.copy(mem), sha.s.copy(mem) });
								}
							};
						}
						else if (k == "trusted")
						{
							bad = "\"trusted\" of \"recipes\" must be an object of dependency: sha256";
						}
						else
						{
							bad = tunknown(string::tformat("\"%s\" in \"recipes\"", k));
						}
					};
				case "workspace":
					self.workspace = true;
					if (!value.is_map())
					{
						bad = "\"workspace\" must be an object";
						break;
					}
					value.@each_entry(; String k, Object* list)
					{
						if (k == "output")
						{
							if (!list.is_string() || !plain_dir(list.s))
							{
								bad = "\"output\" of \"workspace\" must be a directory inside the root, such as \"build\"";
							}
							else
							{
								self.ws_output = list.s.copy(mem);
							}
						}
						else if (k != "members")
						{
							bad = tunknown(string::tformat("\"%s\" in \"workspace\"", k));
						}
						else if (!list.is_array())
						{
							bad = "\"members\" must be an array of paths";
						}
						else
						{
							for (sz i = 0; i < list.get_len(); i++)
							{
								String? m = list.get_string_at(i);
								if (try m && m.len) self.members.push(m.copy(mem));
								if (catch m) bad = "\"members\" must be an array of paths";
							}
						}
					};
				default:
					bad = tunknown(string::tformat("\"%s\"", key));
			}
		};
		if (try b = bad) return self.fail(b);
		String why = parse_deps(root, "dependencies", &self.deps);
		if (!why.len) why = parse_deps(root, "overrides", &self.overrides);
		if (why.len) return self.fail(why);
	};
	quicksort(self.deps.array_view(), fn int (Dep a, Dep b) => a.name.compare_to(b.name));
	quicksort(self.overrides.array_view(), fn int (Dep a, Dep b) => a.name.compare_to(b.name));
	quicksort(self.fmt.array_view(), fn int (FmtOption a, FmtOption b) => a.key.compare_to(b.key));
	quicksort(self.trusted.array_view(), fn int (String[2] a, String[2] b) => a[0].compare_to(b[0]));
	quicksort(self.tasks.array_view(), fn int (TaskDef a, TaskDef b) => a.name.compare_to(b.name));
	// by key, so an OS ("macos") comes before its targets ("macos-aarch64") and later flags win
	quicksort(self.bundle_cflags.array_view(), fn int (String[2] a, String[2] b) => a[0].compare_to(b[0]));
}

<* A relative path without "." or ".." segments. *>
fn bool plain_dir(String dir)
{
	if (!dir.len || dir.starts_with("/") || dir.contains("\\") || dir.contains(":")) return false;
	foreach (s : dir.tsplit("/")) if (!s.len || s == "." || s == "..") return false;
	return true;
}

<* A "fmt" value as c3fmt's config file takes it. Temp memory. *>
fn String? tfmt_value(Object* v) @local
{
	if (v.is_string()) return v.s;
	if (v.is_bool()) return v.b ? "true" : "false";
	if (v.is_int()) return string::tformat("%d", (long)v.i);
	if (v.is_float() && v.f == (double)(long)v.f) return string::tformat("%d", (long)v.f);
	return NOT_FOUND~;
}

<* Parse the entries of `root.<key>` into `into`. Returns why one failed, or "". *>
fn String parse_deps(Object* root, String key, List{Dep}* into) @local
{
	String bad;
	if (try deps = root.get(key))
	{
		deps.@each_entry(; String name, Object* entry)
		{
			// `return` here would leave parse_deps(), so failures only set `bad`
			if (!bad.len)
			{
				Dep? d = parse_dep(name, entry);
				if (try d) into.push(d);
				if (catch d) bad = d_error;
			}
		};
	}
	return bad;
}

tlocal String d_error @local; // message of the last parse_dep failure; resolver threads parse too

fn Dep? parse_dep(String name, Object* e) @local
{
	if (!e.is_map())
	{
		d_error = string::tformat("dependency \"%s\" must be an object", name);
		return INVALID_MANIFEST~;
	}
	Dep d = { .name = name.copy(mem) };
	int sources;
	int refs;
	String? bad = NOT_FOUND~;
	e.@each_entry(; String key, Object* v)
	{
		if (key == "platforms")
		{
			List{String} list;
			list.tinit();
			for (sz i = 0; v.is_array() && i < v.get_len(); i++)
			{
				String p = v.get_string_at(i) ?? "";
				if (!p.len || p.contains(",")) bad = string::tformat("\"platforms\" of dependency \"%s\" must list OS or target names", name);
				list.push(p);
			}
			if (!v.is_array() || !list.len()) bad = string::tformat(
				"\"platforms\" of dependency \"%s\" must be a list such as [ \"windows\" ]",
				name
			);
			replace(&d.platforms, string::tjoin(list.array_view(), ","));
		}
		String s = v.is_string() ? v.s : "";
		if (!v.is_string() && key != "platforms") bad = string::tformat("\"%s\" of dependency \"%s\" must be a string", key, name);
		switch (key)
		{
			case "platforms": break;
			case "path": d.source = PATH; replace(&d.location, s); sources++;
			case "git": d.source = GIT; replace(&d.location, s); sources++;
			case "registry": d.source = REGISTRY; replace(&d.location, s); sources++;
			case "tag": d.ref_kind = TAG; replace(&d.ref, s); refs++;
			case "rev": d.ref_kind = REV; replace(&d.ref, s); refs++;
			case "branch": d.ref_kind = BRANCH; replace(&d.ref, s); refs++;
			case "build": replace(&d.build, s);
			default: bad = tunknown(string::tformat("\"%s\" in dependency \"%s\"", key, name));
		}
	};
	if (catch bad)
	{
		if (sources != 1)
		{
			bad = string::tformat("dependency \"%s\" needs exactly one of \"path\", \"git\", \"registry\"", name);
		}
		else if (d.source == GIT && refs != 1)
		{
			bad = string::tformat("git dependency \"%s\" needs exactly one of \"tag\", \"rev\", \"branch\"", name);
		}
		else if (d.source != GIT && refs > 0)
		{
			bad = string::tformat("only git dependencies take \"tag\", \"rev\" or \"branch\" (\"%s\")", name);
		}
		else if (d.source == REGISTRY && !registry_version(d.location).len)
		{
			bad = string::tformat("registry dependency \"%s\" needs a version: \"ns/name@version\"", name);
		}
	}
	if (try b = bad)
	{
		d.free();
		d_error = b;
		return INVALID_MANIFEST~;
	}
	return d;
}

<* A key may appear twice in an invalid entry; free the earlier value. *>
fn void replace(String* field, String value) @local
{
	field.free(mem);
	*field = value.copy(mem);
}

fn void? Manifest.fail(&self, String why)
{
	self.error = why.copy(mem);
	return INVALID_MANIFEST~;
}

<* The file text: keys in a fixed order, dependencies sorted by name. Temp memory. *>
fn String Manifest.tformat(&self)
{
	DString out = dstring::temp();
	out.append("{\n");
	if (self.c3c.len) out.appendf("  \"c3c\": %s,\n", jsonw::tquote(self.c3c));
	if (self.fetch_url.len) out.appendf("  \"fetch-url\": %s,\n", jsonw::tquote(self.fetch_url));
	if (self.cc.len())
	{
		out.append("  \"cc\": {");
		foreach (i, c : self.cc) out.appendf("%s %s: %s", i ? "," : "", jsonw::tquote(c[0]), jsonw::tquote(c[1]));
		out.append(" },\n");
	}
	if (self.fmt.len())
	{
		out.append("  \"fmt\": {");
		foreach (i, f : self.fmt) out.appendf("%s %s: %s", i ? "," : "", jsonw::tquote(f.key), f.text ? jsonw::tquote(f.value) : f.value);
		out.append(" },\n");
	}
	if (self.tasks.len())
	{
		out.append("  \"tasks\": {");
		foreach (i, t : self.tasks)
		{
			out.appendf("%s\n    %s: %s", i ? "," : "", jsonw::tquote(t.name), t.list ? jsonw::tarray(t.value.tsplit("\n")) : jsonw::tquote(t.value));
		}
		out.append("\n  },\n");
	}
	if (self.recipe_policy.len || self.trusted.len())
	{
		out.append("  \"recipes\": {");
		if (self.recipe_policy.len) out.appendf(" \"policy\": %s%s", jsonw::tquote(self.recipe_policy), self.trusted.len() ? "," : "");
		if (self.trusted.len())
		{
			out.append(" \"trusted\": {");
			foreach (i, t : self.trusted) out.appendf("%s\n    %s: %s", i ? "," : "", jsonw::tquote(t[0]), jsonw::tquote(t[1]));
			out.append("\n  }");
		}
		out.append(" },\n");
	}
	if (self.platforms.len) out.appendf("  \"platforms\": %s,\n", jsonw::tarray(self.platforms.tsplit(",")));
	if (self.bundle_cflags.len())
	{
		out.append("  \"bundle\": { \"cflags\": {");
		foreach (i, c : self.bundle_cflags) out.appendf("%s %s: %s", i ? "," : "", jsonw::tquote(c[0]), jsonw::tquote(c[1]));
		out.append(" } },\n");
	}
	if (self.workspace)
	{
		out.appendf("  \"workspace\": { \"members\": %s", jsonw::tarray(self.members.array_view()));
		if (self.ws_output.len) out.appendf(", \"output\": %s", jsonw::tquote(self.ws_output));
		out.append(" },\n");
	}
	append_deps(&out, "dependencies", self.deps.array_view(), self.overrides.len() > 0);
	if (self.overrides.len()) append_deps(&out, "overrides", self.overrides.array_view(), false);
	out.append("}\n");
	return out.str_view();
}

fn void append_deps(DString* out, String key, Dep[] deps, bool more) @local
{
	String end = more ? ",\n" : "\n";
	if (deps.len == 0)
	{
		out.appendf("  \"%s\": {}%s", key, end);
		return;
	}
	out.appendf("  \"%s\": {\n", key);
	foreach (i, d : deps)
	{
		out.appendf("    %s: { %s: %s", jsonw::tquote(d.name), jsonw::tquote(source_name(d.source)), jsonw::tquote(d.location));
		if (d.ref_kind != NONE) out.appendf(", %s: %s", jsonw::tquote(ref_name(d.ref_kind)), jsonw::tquote(d.ref));
		if (d.build.len) out.appendf(", \"build\": %s", jsonw::tquote(d.build));
		if (d.platforms.len) out.appendf(", \"platforms\": %s", jsonw::tarray(d.platforms.tsplit(",")));
		out.append(i + 1 < deps.len ? " },\n" : " }\n");
	}
	out.appendf("  }%s", end);
}

fn void? Manifest.save(&self, String root) => @pool()
{
	sys::save_atomic(root.tconcat("/c3ro.json"), self.tformat())!;
}

<* The error for a key c3ro does not know: the file may have been written for a newer c3ro. Temp memory. *>
fn String tunknown(
	String what
) @local => string::tformat("unknown key %s; c3ro %s does not know it, so the file may need a newer c3ro", what, ui::VERSION);
