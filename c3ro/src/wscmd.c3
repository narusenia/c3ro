<* `workspace init`, `workspace add`, and members made by `new` and `init` (REQ-WS-004). *>
module c3ro;
import std::io, std::io::file, std::io::path;
import c3ro::ui, c3ro::manifest, c3ro::toolchain, c3ro::workspace, c3ro::sys;

<* List the package in `dir` (absolute) in the members of the workspace at `root`, unless a pattern names it already. *>
fn bool register_member(App* app, String root, String dir)
{
	Workspace? ws = workspace::load(root);
	if (catch ws)
	{
		app.ui.error(workspace::last_error);
		return false;
	}
	defer ws.free();
	String rel = workspace::trelative(root, dir);
	if (ws.covers(rel)) return true;
	String manifest_path = root.tconcat("/c3ro.json");
	String old = (String)file::load_temp(manifest_path) ?? "";
	ws.m.members.push(rel.copy(mem));
	if (catch ws.m.save(root))
	{
		app.ui.error(string::tformat("cannot write %s/c3ro.json", root));
		return false;
	}
	// a member with a taken name, or a workspace itself, would break the workspace: put c3ro.json back
	Workspace? check = workspace::load(root);
	if (catch check)
	{
		app.ui.error(workspace::last_error);
		if (old.len) (void)file::save(manifest_path, old);
		return false;
	}
	check.free();
	app.ui.ok(string::tformat("added %s to the workspace's members", rel));
	return true;
}

<* The workspace root that `dir` (absolute) is inside of, or "". Temp memory. *>
fn String tworkspace_around(String dir) => workspace::tfind_root(dir) ?? "";

fn int cmd_workspace_init(App* app)
{
	String? cwd = current_dir(app);
	if (catch cwd) return 1;
	app.ui.header("workspace", "init");
	String around = tworkspace_around(cwd);
	if (around == cwd)
	{
		app.ui.error("this directory is a workspace root already");
		return 1;
	}
	if (around.len)
	{
		app.ui.error(string::tformat("this directory is inside the workspace at %s; workspaces do not nest", around));
		return 1;
	}
	Manifest m;
	defer m.free();
	bool existed = file::is_file("c3ro.json");
	if (catch m.load(cwd))
	{
		app.ui.error(m.error.len ? m.error : "cannot read c3ro.json");
		return 1;
	}
	if (!existed) m.c3c = toolchain::version() ?? { };
	m.workspace = true;
	if (catch m.save(cwd))
	{
		app.ui.error("cannot write c3ro.json");
		return 1;
	}
	app.ui.ok(existed ? "c3ro.json is a workspace root now; its dependencies stay with the root package" : "Created a workspace root");
	if (app.ui.normal()) app.ui.hint("add members with `c3ro new <dir>` or `c3ro workspace add <dir>`");
	return 0;
}

fn int cmd_workspace_add(App* app, String dir)
{
	String? cwd = current_dir(app);
	if (catch cwd) return 1;
	app.ui.header("workspace", string::tformat("add %s", dir));
	String root = tworkspace_around(cwd);
	if (!root.len)
	{
		app.ui.error("no workspace here or in any parent");
		app.ui.hint("make one with `c3ro workspace init` in the repository's top directory");
		return 1;
	}
	String abs = sys::tnormal(sys::is_abs(dir) ? dir : string::tformat("%s/%s", cwd, dir))!!;
	if (!file::is_file(abs.tconcat("/project.json")))
	{
		app.ui.error(string::tformat("%s has no project.json", dir));
		return 1;
	}
	if (abs == root || !workspace::inside(abs, root))
	{
		app.ui.error(string::tformat("%s is not inside the workspace at %s", dir, root));
		return 1;
	}
	root = root.tcopy();
	if (!register_member(app, root, abs)) return 1;
	// point its project.json at the root's .c3ro/deps (REQ-WS-002)
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	s.print_warnings(app);
	if (!s.sync(app, SYNC)) return 1;
	app.ui.ok(string::tformat("%s is a member", workspace::trelative(root, abs)));
	return 0;
}
