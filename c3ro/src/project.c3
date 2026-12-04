<* The project around the current directory: project.json (c3c) and c3ro.json (c3ro). *>
module c3ro::project;
import std::io, std::io::file, std::encoding::json, std::collections::object, std::collections::list, c3ro::recipe, c3ro::sys;

excuse NO_PROJECT, BAD_PROJECT_JSON, BAD_C3RO_JSON;

struct Project
{
	String root; // absolute
	String output; // relative to root
	String opt;
	bool opt_forced; // `-O<level>` set `opt`, so c3c gets it too
	List{String} executables; // executable target names
	List{String} targets; // all target names
	String c3c_version; // from c3ro.json; empty when not set
	String fetch_url; // "fetch-url" of c3ro.json, else of project.json; empty for c3c's default
	String cross; // REQ-CLI-005: target of a cross build (`--target`); empty for the host
	String cross_cc; // the C compiler for `cross` (a wrapper script), or empty
	bool virtual; // REQ-WS-001: a workspace root without project.json
	String rel; // in a workspace: the directory relative to the root, for messages; borrowed
	List{String} sources; // patterns of "sources" and "test-sources", for `fmt` (REQ-CLI-006)
	String out_abs; // REQ-WS-005: absolute output directory from the workspace's "output", else ""; heap
	List{String} libraries; // source-lib target names, for `package` (REQ-CLI-007)
	String version; // "version" of project.json, or ""; heap
}

<* Walk up from the absolute directory `start` to the first one with a project.json. Heap result. *>
fn String? find_root(String start) => @pool()
{
	String dir = start;
	while (true)
	{
		if (file::is_file(dir.tconcat("/project.json"))) return dir.copy(mem);
		sz slash = dir.rindex_of("/") ?? -1;
		if (slash < 0 || dir == "/") return NO_PROJECT~;
		dir = slash == 0 ? "/" : dir[:slash];
	}
}

fn Project? load(String root)
{
	Project p = { .root = root.copy(mem), .output = "out", .opt = "O0" };
	p.executables.init(mem);
	p.targets.init(mem);
	p.sources.init(mem);
	p.libraries.init(mem);
	@pool()
	{
		String fetch_url;
		String project_json = root.tconcat("/project.json");
		p.virtual = !file::is_file(project_json);
		if (!p.virtual)
		{
			char[] data = file::load_temp(project_json) ?? BAD_PROJECT_JSON~!;
			Object* o = json::tparse((String)data) ?? BAD_PROJECT_JSON~!;
			if (try out = o.get_string("output")) p.output = out;
			if (try opt = o.get_string("opt")) p.opt = opt;
			fetch_url = o.get_string("fetch-url") ?? "";
			foreach (String key : { "sources", "test-sources" })
			{
				Object*? list = o.get(key);
				if (catch list) continue;
				if (!list.is_array()) continue;
				for (sz i = 0; i < list.get_len(); i++)
				{
					if (try pat = list.get_string_at(i)) p.sources.push(pat.copy(mem));
				}
			}
			if (try targets = o.get("targets"))
			{
				targets.@each_entry(; String name, Object* t)
				{
					p.targets.push(name.copy(mem));
					String type = t.get_string("type") ?? "";
					if (type == "executable") p.executables.push(name.copy(mem));
					if (type == "source-lib") p.libraries.push(name.copy(mem));
				};
			}
			p.version = (o.get_string("version") ?? "").copy(mem);
		}
		p.output = p.output.copy(mem);
		p.opt = p.opt.copy(mem);
		String c3ro_json = root.tconcat("/c3ro.json");
		if (file::is_file(c3ro_json))
		{
			char[] cdata = file::load_temp(c3ro_json) ?? BAD_C3RO_JSON~!;
			Object* c = json::tparse((String)cdata) ?? BAD_C3RO_JSON~!;
			if (try v = c.get_string("c3c")) p.c3c_version = v.copy(mem);
			if (try u = c.get_string("fetch-url")) fetch_url = u;
		}
		if (fetch_url.len) p.fetch_url = fetch_url.copy(mem);
	};
	return p;
}

<* Path of an executable target's binary, relative to the root. Temp memory. *>
fn String Project.tbinary(&self, String target)
{
	// ADR-0014: executables for Windows end in .exe
	String file = sys::texe(target, self.ttarget().starts_with("windows") ? "windows" : "");
	return self.cross.len ? string::tformat("%s/%s/%s", self.output, self.cross, file) : string::tformat("%s/%s", self.output, file);
}

<* `file` (relative to the project) as shown to the user: relative to the workspace root in a workspace. Temp memory. *>
fn String Project.tshown(&self, String file)
{
	if (!self.rel.len) return file;
	String shown = string::tformat("%s/%s", self.rel, file);
	// an output in the workspace's "output" is outside the member (REQ-WS-005)
	return file.starts_with("../") ? sys::tnormal(shown) ?? shown : shown;
}

<* The target libraries are built for: `cross`, else the host. Temp memory. *>
fn String Project.ttarget(&self) => self.cross.len ? self.cross : recipe::ttarget();

fn void Project.free(&self)
{
	self.root.free(mem);
	self.cross.free(mem);
	self.cross_cc.free(mem);
	self.output.free(mem);
	self.out_abs.free(mem);
	self.opt.free(mem);
	foreach (s : self.executables) s.free(mem);
	foreach (s : self.targets) s.free(mem);
	foreach (s : self.sources) s.free(mem);
	foreach (s : self.libraries) s.free(mem);
	self.libraries.free();
	self.version.free(mem);
	self.executables.free();
	self.targets.free();
	self.sources.free();
	if (self.c3c_version.len) self.c3c_version.free(mem);
	if (self.fetch_url.len) self.fetch_url.free(mem);
}
