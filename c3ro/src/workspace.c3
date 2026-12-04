<* Workspaces: one root, several member packages, one dependency resolution (REQ-WS-001, ADR-0012). *>
module c3ro::workspace;
import std::io, std::io::file, std::io::path, std::encoding::json, std::collections::object, std::collections::list;
import std::sort, c3ro::manifest, c3ro::recipe, c3ro::sys;

excuse BAD_WORKSPACE;

<* Why `load` failed. Temp memory. *>
tlocal String last_error;

struct Member
{
	String name; // the directory's name; heap
	String dir; // absolute; heap
	String rel; // relative to the root, "" for the root package; heap
}

struct Workspace
{
	String root; // absolute; heap
	Manifest m; // the root's c3ro.json
	List{Member} members; // sorted by rel, so the root package comes first
}

fn void Workspace.free(&self)
{
	self.root.free(mem);
	self.m.free();
	foreach (&mb : self.members)
	{
		mb.name.free(mem);
		mb.dir.free(mem);
		mb.rel.free(mem);
	}
	self.members.free();
}

<* True when `dir` has a c3ro.json with a "workspace" key. *>
fn bool is_root(String dir) => @pool()
{
	char[]? data = file::load_temp(dir.tconcat("/c3ro.json"));
	if (catch data) return false;
	Object*? o = json::tparse((String)data);
	if (catch o) return false;
	return o.is_map() && @ok(o.get("workspace"));
}

<* Walk up from the absolute directory `start` to the first workspace root. Temp memory. *>
fn String? tfind_root(String start)
{
	String dir = start;
	while (true)
	{
		if (is_root(dir)) return dir;
		sz slash = dir.rindex_of("/") ?? -1;
		if (slash < 0 || dir == "/") return NOT_FOUND~;
		dir = slash == 0 ? "/" : dir[:slash];
	}
}

<* `path` without "./", "/" at the end or "." segments. Temp memory. *>
fn String tclean(String rel)
{
	List{String} parts;
	parts.tinit();
	foreach (s : rel.tsplit("/")) if (s.len && s != ".") parts.push(s);
	return string::tjoin(parts.array_view(), "/");
}

<* `path` (absolute) relative to `dir` (absolute), with "../" where needed. Temp memory. *>
fn String trelative(String dir, String to)
{
	String[] a = tclean(dir).tsplit("/");
	String[] b = tclean(to).tsplit("/");
	if (!tclean(dir).len) a = { };
	if (!tclean(to).len) b = { };
	// on another Windows drive no relative path leads there
	if (a.len && b.len && a[0].ends_with(":"))
	{
		if (a[0].to_lower_tcopy() != b[0].to_lower_tcopy()) return to;
		b[0] = a[0]; // C: and c: are one drive
	}
	sz common;
	while (common < a.len && common < b.len && a[common] == b[common]) common++;
	List{String} parts;
	parts.tinit();
	for (sz i = common; i < a.len; i++) parts.push("..");
	for (sz i = common; i < b.len; i++) parts.push(b[i]);
	return parts.len() ? string::tjoin(parts.array_view(), "/") : ".";
}

<* True when the absolute `path` is `dir` or below it. *>
fn bool inside(String path, String dir) => path == dir || path.starts_with(dir == "/" ? "/" : dir.tconcat("/"));

fn bool has_wildcard(String s) @local => s.contains("*") || s.contains("?");

<* True when a pattern of `members` names the directory `rel` (relative to the root). *>
fn bool Workspace.covers(&self, String rel)
{
	String r = tclean(rel);
	foreach (pat : self.m.members)
	{
		String p = tclean(pat);
		if (has_wildcard(p) ? recipe::match_segments(p.tsplit("/"), r.tsplit("/")) : p == r) return true;
	}
	return false;
}

<* The member whose directory is `dir` (absolute). *>
fn Member*? Workspace.at(&self, String dir)
{
	foreach (&mb : self.members) if (mb.dir == dir) return mb;
	return NOT_FOUND~;
}

fn Member*? Workspace.named(&self, String name)
{
	foreach (&mb : self.members) if (mb.name == name) return mb;
	return NOT_FOUND~;
}

fn void? fail(String why) @local
{
	last_error = why;
	return BAD_WORKSPACE~;
}

fn void Workspace.add(&self, String dir)
{
	foreach (mb : self.members) if (mb.dir == dir) return;
	String rel = dir == self.root ? "" : dir[self.root.len + 1..];
	String name = dir.file_tbasename() ?? dir;
	self.members.push({ name.copy(mem), dir.copy(mem), rel.copy(mem) });
}

<* Read the workspace at `root` (absolute) and find its members. On BAD_WORKSPACE, `last_error` says why. *>
fn Workspace? load(String root)
{
	Workspace ws = { .root = root.copy(mem) };
	ws.members.init(mem);
	if (catch ws.m.load(root))
	{
		last_error = string::tformat("%s/c3ro.json: %s", root, ws.m.error.len ? ws.m.error : "cannot read it");
		ws.free();
		return BAD_WORKSPACE~;
	}
	if (catch find_members(&ws))
	{
		ws.free();
		return BAD_WORKSPACE~;
	}
	return ws;
}

fn void? find_members(Workspace* ws) @local
{
	if (file::is_file(ws.root.tconcat("/project.json"))) ws.add(ws.root);
	foreach (pat : ws.m.members)
	{
		String p = tclean(pat);
		if (p.starts_with("..") || sys::is_abs(pat)) return fail(string::tformat("member \"%s\" is outside the workspace", pat));
		if (!has_wildcard(p))
		{
			String dir = p.len ? string::tformat("%s/%s", ws.root, p) : ws.root;
			if (!file::is_file(dir.tconcat("/project.json"))) return fail(string::tformat("member \"%s\" has no project.json", pat));
			ws.add(dir);
			continue;
		}
		Match[]? found = recipe::tglob(string::tformat("%s/%s/project.json", ws.root, p));
		if (catch found) return fail(string::tformat("cannot read the directories of member \"%s\"", pat));
		foreach (f : found) ws.add(sys::tslashes(f.path.path_tdirname()!!));
	}
	quicksort(ws.members.array_view(), fn int (Member a, Member b) => a.rel.compare_to(b.rel));
	foreach (i, a : ws.members)
	{
		for (sz k = i + 1; k < ws.members.len(); k++)
		{
			if (ws.members[k].name == a.name) return fail(
				string::tformat("two members are named '%s': %s and %s", a.name, a.rel.len ? a.rel : ".", ws.members[k].rel)
			);
		}
		if (a.rel.len && is_root(a.dir)) return fail(string::tformat("member %s is a workspace itself; workspaces do not nest", a.rel));
	}
}
