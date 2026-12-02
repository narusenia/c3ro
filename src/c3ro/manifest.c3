<* c3ro.json (REQ-DEP-001). *>
module c3ro::manifest;
import std::io, std::io::file, std::encoding::json, std::collections::object, std::collections::list, std::sort;
import c3ro::jsonw;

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
	String location;  // path, git URL or registry spec
	RefKind ref_kind; // git only
	String ref;
	String build;     // recipe path (M4); kept and written back
}

struct Manifest
{
	String c3c;
	String fetch_url; // registry to fetch from instead of c3c's default (REQ-DEP-004)
	List{Dep} deps;
	String error;     // why parsing failed (heap), for the message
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
	return { .name = self.name.copy(mem), .source = self.source, .location = self.location.copy(mem),
		.ref_kind = self.ref_kind, .ref = self.ref.copy(mem), .build = self.build.copy(mem) };
}

fn void Dep.free(&self)
{
	self.name.free(mem);
	self.location.free(mem);
	self.ref.free(mem);
	self.build.free(mem);
}

fn void Manifest.free(&self)
{
	foreach (&d : self.deps) d.free();
	self.deps.free();
	self.c3c.free(mem);
	self.fetch_url.free(mem);
	self.error.free(mem);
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
	String p = root.tconcat("/c3ro.json");
	if (!file::is_file(p)) return;
	return self.parse((String)file::load_temp(p)!);
}

fn void? Manifest.parse(&self, String text)
{
	if (!self.deps.allocator) self.deps.init(mem);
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
					if (!value.is_map() || value.len() > 0) bad = "\"overrides\" is not supported yet (planned with transitive dependencies)";
				default:
					bad = string::tformat("unknown key \"%s\"", key);
			}
		};
		if (try b = bad) return self.fail(b);
		if (try deps = root.get("dependencies"))
		{
			deps.@each_entry(; String name, Object* entry)
			{
				// `return` here would leave parse(), so failures only set `bad`
				if (!@ok(bad))
				{
					Dep? d = parse_dep(name, entry);
					if (try d) self.deps.push(d);
					if (catch d) bad = d_error;
				}
			};
		}
		if (try b = bad) return self.fail(b);
	};
	quicksort(self.deps.array_view(), fn int(Dep a, Dep b) => a.name.compare_to(b.name));
}

String d_error @local;   // shortcut: message of the last parse_dep failure; fine while parsing is single threaded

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
		String s = v.is_string() ? v.s : "";
		if (!v.is_string()) bad = string::tformat("\"%s\" of dependency \"%s\" must be a string", key, name);
		switch (key)
		{
			case "path": d.source = PATH; replace(&d.location, s); sources++;
			case "git": d.source = GIT; replace(&d.location, s); sources++;
			case "registry": d.source = REGISTRY; replace(&d.location, s); sources++;
			case "tag": d.ref_kind = TAG; replace(&d.ref, s); refs++;
			case "rev": d.ref_kind = REV; replace(&d.ref, s); refs++;
			case "branch": d.ref_kind = BRANCH; replace(&d.ref, s); refs++;
			case "build": replace(&d.build, s);
			default: bad = string::tformat("unknown key \"%s\" in dependency \"%s\"", key, name);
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

fn void? Manifest.fail(&self, String why) @local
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
	if (self.deps.len() == 0)
	{
		out.append("  \"dependencies\": {}\n}\n");
		return out.str_view();
	}
	out.append("  \"dependencies\": {\n");
	foreach (i, d : self.deps)
	{
		out.appendf("    %s: { %s: %s", jsonw::tquote(d.name), jsonw::tquote(source_name(d.source)), jsonw::tquote(d.location));
		if (d.ref_kind != NONE) out.appendf(", %s: %s", jsonw::tquote(ref_name(d.ref_kind)), jsonw::tquote(d.ref));
		if (d.build.len) out.appendf(", \"build\": %s", jsonw::tquote(d.build));
		out.append(i + 1 < self.deps.len() ? " },\n" : " }\n");
	}
	out.append("  }\n}\n");
	return out.str_view();
}

fn void? Manifest.save(&self, String root) => @pool()
{
	file::save(root.tconcat("/c3ro.json"), self.tformat())!;
}
