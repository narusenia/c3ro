<* c3ro.lock (REQ-DEP-005): what each dependency resolved to. *>
module c3ro::lock;
import std::io, std::io::file, std::encoding::json, std::collections::object, std::collections::list, std::sort;
import c3ro::jsonw, c3ro::manifest, c3ro::sys;

excuse INVALID_LOCK;

struct Entry
{
	String name;
	Source source;
	String location;
	String request; // Dep.tref(): "tag:v1", "branch:main", ...
	String commit; // git: the commit; registry: the sha256 of the .c3l
	String by; // requested-by, comma separated: "(root)" for c3ro.json, else dependency names
	String recipe; // sha256 of the Lua recipe that built the library; "" without one
}

struct Lock
{
	String c3c;
	List{Entry} entries;
}

fn void Entry.free(&self)
{
	self.name.free(mem);
	self.location.free(mem);
	self.request.free(mem);
	self.commit.free(mem);
	self.by.free(mem);
	self.recipe.free(mem);
}

fn void Lock.free(&self)
{
	foreach (&e : self.entries) e.free();
	self.entries.free();
	self.c3c.free(mem);
}

<* The entry recorded for `d`, if it was resolved from the same request. *>
fn Entry*? Lock.find(&self, Dep* d)
{
	foreach (&e : self.entries)
	{
		if (e.name == d.name && e.source == d.source && e.location == d.location && e.request == d.tref()) return e;
	}
	return NOT_FOUND~;
}

<* `commit` may point into the entry being replaced, so the new entry is copied before the old one is freed. *>
fn void Lock.set(&self, Dep* d, String commit, String by = "(root)", String recipe = "")
{
	Entry fresh = { .name = d.name.copy(mem), .source = d.source, .location = d.location.copy(mem), .request = d.tref()
		.copy(mem), .commit = commit.copy(mem), .by = by.copy(mem), .recipe = recipe.copy(mem) };
	foreach (i, &e : self.entries)
	{
		if (e.name == d.name)
		{
			e.free();
			self.entries.remove_at(i);
			break;
		}
	}
	self.entries.push(fresh);
	quicksort(self.entries.array_view(), fn int (Entry a, Entry b) => a.name.compare_to(b.name));
}

<* Drop entries whose name is not in `names`. *>
fn void Lock.retain(&self, String[] names)
{
	for (sz i = self.entries.len() - 1; i >= 0; i--)
	{
		bool keep;
		foreach (n : names) if (n == self.entries[i].name) keep = true;
		if (!keep)
		{
			self.entries[i].free();
			self.entries.remove_at(i);
		}
	}
}

<*
 True when every direct dependency of `m` (after the overrides of `settings`, else of `m`) has a matching
 entry. Transitive ones are checked while resolving.
*>
fn bool Lock.satisfies(&self, Manifest* m, Manifest* settings = null)
{
	Manifest* o = settings ?: m;
	foreach (&d : m.deps) if (!@ok(self.find(o.override(d.name) ?? d))) return false;
	return true;
}

fn void? Lock.load(&self, String root)
{
	self.entries.init(mem);
	String p = root.tconcat("/c3ro.lock");
	if (!file::is_file(p)) return;
	@pool()
	{
		Object* o = json::tparse((String)file::load_temp(p)!) ?? INVALID_LOCK~!;
		self.c3c = (o.get_string("c3c") ?? "").copy(mem);
		Object* list = o.get("packages") ?? INVALID_LOCK~!;
		for (sz i = 0; i < list.get_len(); i++)
		{
			Object* e = list.get_at(i);
			Source s;
			switch (e.get_string("source") ?? "")
			{
				case "git": s = GIT;
				case "path": s = PATH;
				case "registry": s = REGISTRY;
				default: return INVALID_LOCK~;
			}
			String name = e.get_string("name") ?? INVALID_LOCK~!;
			// a missing or cut pin would let a git checkout or a registry download go unchecked
			String pin = e.get_string(s == REGISTRY ? "sha256" : "commit") ?? "";
			if (s == GIT && !hex_of(pin, 40) && !hex_of(pin, 64)) return INVALID_LOCK~;
			if (s == REGISTRY && !hex_of(pin, 64)) return INVALID_LOCK~;
			foreach (&x : self.entries) if (x.name == name) return INVALID_LOCK~;
			self.entries.push(
				{
					.name = name.copy(mem),
					.source = s,
					.location = (e.get_string("location") ?? "").copy(mem),
					.request = (e.get_string("request") ?? "").copy(mem),
					.commit = pin.copy(mem),
					.by = tby(e)
				.copy(mem), .recipe = (e.get_string("recipe") ?? "").copy(mem) });
		}
	};
}

<* True when `s` is `len` hex digits. *>
fn bool hex_of(String s, usz len) @local
{
	if (s.len != len) return false;
	foreach (c : s) if (!c.is_xdigit()) return false;
	return true;
}

fn String tby(Object* e) @local
{
	List{String} by;
	by.tinit();
	if (try list = e.get("requested-by")) for (sz i = 0; i < list.get_len(); i++) by.push(list.get_string_at(i) ?? "");
	return string::tjoin(by.array_view(), ",");
}

fn String Lock.tformat(&self)
{
	DString out = dstring::temp();
	out.append("{\n  \"version\": 1,\n");
	out.appendf("  \"c3c\": %s,\n", jsonw::tquote(self.c3c));
	out.append("  \"packages\": [");
	foreach (i, e : self.entries)
	{
		out.append(i == 0 ? "\n" : ",\n");
		out.appendf(
			"    { \"name\": %s, \"source\": %s, \"location\": %s",
			jsonw::tquote(e.name),
			jsonw::tquote(manifest::source_name(e.source)),
			jsonw::tquote(e.location)
		);
		if (e.request.len) out.appendf(", \"request\": %s", jsonw::tquote(e.request));
		if (e.commit.len) out.appendf(", %s: %s", e.source == REGISTRY ? "\"sha256\"" : "\"commit\"", jsonw::tquote(e.commit));
		if (e.recipe.len) out.appendf(", \"recipe\": %s", jsonw::tquote(e.recipe));
		if (e.by.len) out.appendf(", \"requested-by\": %s", jsonw::tarray(e.by.tsplit(",")));
		out.append(" }");
	}
	out.append(self.entries.len() ? "\n  ]\n}\n" : "]\n}\n");
	return out.str_view();
}

fn void? Lock.save(&self, String root) => @pool()
{
	sys::save_atomic(root.tconcat("/c3ro.lock"), self.tformat())!;
}
