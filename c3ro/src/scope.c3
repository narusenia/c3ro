<* What a command works on: a standalone project, or the members of a workspace (REQ-WS-002, REQ-WS-003). *>
module c3ro;
import std::io, std::io::file, std::io::path, std::sort, std::collections::list;
import c3ro::ui, c3ro::project, c3ro::manifest, c3ro::workspace, c3ro::sys, c3ro::recipe;

struct Scope
{
	bool in_ws;
	Workspace ws; // when in_ws
	List{Project} projects; // per package; [0] is the root: the project, or the workspace root (maybe virtual)
	List{Manifest} manifests; // per package; [0] holds the settings (overrides, cc, ...)
	List{Pkg} pkgs; // per package, for sync_all
	List{String} names; // per package: the member's name, for -p and messages
	sz current; // the package the command runs in, or -1
	List{sz} chosen; // what build, run, test and clean work on, dependencies first
	List{String} warnings; // heap; printed after the header
	List{String} skipped; // REQ-WS-006: members left out because their "platforms" do not name the target; borrowed
	File lock; // .c3ro/lock, held from the first sync until unlock() or free()
	bool locked;
}

fn void Scope.free(&self)
{
	self.unlock();
	if (self.in_ws) self.ws.free();
	foreach (&p : self.projects) p.free();
	self.projects.free();
	foreach (&m : self.manifests) m.free();
	self.manifests.free();
	self.pkgs.free();
	self.names.free();
	self.chosen.free();
	self.skipped.free();
	foreach (w : self.warnings) w.free(mem);
	self.warnings.free();
}

<* The project that owns c3ro.lock and .c3ro/. *>
fn Project* Scope.root(&self) => &self.projects[0];

fn void Scope.warn(&self, String text) => self.warnings.push(text.copy(mem));

<*
 Find the project or workspace around the current directory and what the command works on (`app.member`, `app.all`).
*>
fn bool open_scope(App* app, Scope* s)
{
	s.projects.init(mem);
	s.manifests.init(mem);
	s.pkgs.init(mem);
	s.names.init(mem);
	s.chosen.init(mem);
	s.warnings.init(mem);
	s.skipped.init(mem);
	s.current = -1;
	String? cwd = current_dir(app);
	if (catch cwd) return false;
	String pkg_root = project::find_root(cwd) ?? "";
	defer if (pkg_root.len) pkg_root.free(mem);
	if (try ws_root = workspace::tfind_root(cwd))
	{
		Workspace? ws = workspace::load(ws_root);
		if (catch ws)
		{
			app.ui.error(workspace::last_error);
			return false;
		}
		s.ws = ws;
		s.in_ws = true;
		if (pkg_root.len && workspace::inside(pkg_root, ws_root) && !@ok(s.ws.at(pkg_root)))
		{
			// a package the workspace does not list stays standalone (REQ-WS-001)
			if (app.ui.verbosity == VERBOSE) app.ui.hint(string::tformat("%s is not a member of the workspace at %s", pkg_root, ws_root));
			s.ws.free();
			s.in_ws = false;
		}
	}
	if (!s.in_ws && (app.member.len || app.all || app.exclude.len))
	{
		app.ui.error(string::tformat("%s works inside a workspace only", app.member.len ? "-p" : app.all ? "--workspace" : "--exclude"));
		return false;
	}
	if (!s.in_ws && !pkg_root.len)
	{
		app.ui.error("no project.json in this directory or any parent");
		app.ui.hint("create one with `c3ro new <name>`");
		return false;
	}
	String root = s.in_ws ? s.ws.root : pkg_root;
	// before any c3ro.json is read: another c3ro (an `add`, say) may be about to change them
	if (!s.lock_at(app, root)) return false;
	if (!add_package(app, s, root, "", "(root)")) return false;
	if (s.in_ws)
	{
		foreach (&mb : s.ws.members)
		{
			if (!mb.rel.len)
			{
				s.names[0] = mb.name;
				continue;
			}
			if (!add_package(app, s, mb.dir, mb.rel, mb.name)) return false;
			check_member(s, &s.manifests[^1], mb);
		}
	}
	if (s.in_ws && s.ws.m.ws_output.len)
	{
		// REQ-WS-005: members build into <root>/<output>/<member>; the root package keeps its own output
		foreach (i, &p : s.projects)
		{
			if (!p.rel.len) continue;
			String abs = string::tformat("%s/%s/%s", s.ws.root, s.ws.m.ws_output, s.names[i]);
			p.out_abs = abs.copy(mem);
			p.output.free(mem);
			p.output = workspace::trelative(p.root, abs).copy(mem);
		}
	}
	foreach (i, &m : s.manifests)
	{
		// REQ-WS-006: a member for other platforms is neither built nor its dependencies
		bool off = i > 0 && !app.edits && !m.for_target(app.target.len ? app.target : recipe::ttarget());
		s.pkgs.push({ i == 0 ? "(root)" : s.names[i], s.projects[i].root, m, s.projects[i].out_abs, off });
	}
	if (s.manifests[0].platforms.len) s.warn("c3ro.json: \"platforms\" is for workspace members; ignored here");
	foreach (i, p : s.projects) if (p.root == pkg_root) s.current = i;
	if (app.opt.len)
	{
		foreach (&p : s.projects)
		{
			p.opt.free(mem);
			p.opt = app.opt.copy(mem);
			p.opt_forced = true;
		}
	}
	return choose(app, s);
}

fn bool add_package(App* app, Scope* s, String dir, String rel, String name) @local
{
	Project? p = project::load(dir);
	if (catch err = p)
	{
		app.ui.error(string::tformat("cannot read the project in %s (%s)", dir, err));
		return false;
	}
	p.rel = rel;
	s.projects.push(p);
	Manifest m;
	if (catch m.load(dir))
	{
		app.ui.error(string::tformat("%s%s", rel.len ? rel.tconcat("/c3ro.json: ") : "", m.error.len ? m.error : "cannot read c3ro.json"));
		m.free();
		return false;
	}
	s.manifests.push(m);
	s.names.push(rel.len ? name : "");
	return true;
}

<* REQ-WS-002: what a member's c3ro.json or directory holds that the workspace does not use. *>
fn void check_member(Scope* s, Manifest* m, Member* mb) @local
{
	List{String} keys;
	keys.tinit();
	if (m.overrides.len()) keys.push("overrides");
	if (m.c3c.len && m.c3c != s.manifests[0].c3c) keys.push("c3c");
	if (m.fetch_url.len) keys.push("fetch-url");
	if (m.cc.len()) keys.push("cc");
	if (m.fmt.len()) keys.push("fmt");
	if (m.recipe_policy.len || m.trusted.len()) keys.push("recipes");
	if (m.bundle_cflags.len()) keys.push("bundle");
	if (keys.len()) s.warn(
		string::tformat(
			"%s/c3ro.json: %s ignored in a workspace member; set it in the root's c3ro.json",
			mb.rel,
			string::tjoin(keys.array_view(), ", ")
		)
	);
	if (file::is_file(mb.dir.tconcat("/c3ro.lock")) || file::is_dir(mb.dir.tconcat("/.c3ro")))
	{
		s.warn(string::tformat("%s: its own c3ro.lock and .c3ro/ are not used in the workspace; they can be deleted", mb.rel));
	}
	if (file::is_dir(
		mb.dir.tconcat("/recipes")
	)) s.warn(string::tformat("%s/recipes/ is not searched; recipes of a workspace go in the root's recipes/", mb.rel));
}

fn void Scope.print_warnings(&self, App* app)
{
	foreach (w : self.warnings) app.ui.warn(w);
	String target = app.target.len ? app.target : recipe::ttarget();
	foreach (n : self.skipped) app.ui.step("Skipping", n, string::tformat("(\"platforms\" leave out %s)", target));
}

<* REQ-WS-006: build, check, run, test and package build only what they chose; the other packages' dependencies are locked, not built. *>
fn void Scope.build_chosen_only(&self, App* app)
{
	// members the chosen ones use through path dependencies (for this target) are built too, so c3c reads
	// their project.json: it must be written for this target like the chosen ones'
	String target = app.target.len ? app.target : recipe::ttarget();
	List{sz} used;
	used.tinit();
	foreach (i : self.chosen) used.push(i);
	for (sz at = 0; at < used.len(); at++)
	{
		sz i = used[at];
		for (sz k = 0; k < self.projects.len(); k++)
		{
			if (used.contains(k) || self.pkgs[k].idle || !self.uses_on(i, k, target)) continue;
			used.push(k);
		}
	}
	foreach (i, &pkg : self.pkgs) if (!used.contains(i)) pkg.idle = true;
}

<* True when package `i` has a path dependency on package `k` that is for `target` (REQ-DEP-013). *>
fn bool Scope.uses_on(&self, sz i, sz k, String target) @local
{
	if (i == k) return false;
	foreach (d : self.manifests[i].deps)
	{
		if (d.source != PATH || !d.applies(target)) continue;
		String dir = sys::is_abs(d.location) ? d.location : string::tformat("%s/%s", self.projects[i].root, d.location);
		if ((sys::tnormal(dir) ?? dir) == self.projects[k].root) return true;
	}
	return false;
}

<* The package named `name` (-p), or -1. *>
fn sz Scope.find(&self, String name)
{
	foreach (i, n : self.names) if (n == name) return i;
	return -1;
}

<* REQ-WS-003: -p, --workspace, the member the command runs in, else every member; dependencies first. *>
fn bool choose(App* app, Scope* s) @local
{
	if (!s.in_ws)
	{
		s.chosen.push(0);
		return true;
	}
	List{sz} wanted;
	wanted.tinit();
	if (app.member.len)
	{
		sz i = s.find(app.member);
		if (i < 0)
		{
			app.ui.error(string::tformat("no member named '%s'", app.member));
			List{String} known;
			known.tinit();
			foreach (n : s.names) if (n.len) known.push(n);
			if (known.len()) app.ui.hint(string::tformat("members: %s", string::tjoin(known.array_view(), ", ")));
			return false;
		}
		if (app.builds && s.pkgs[i].idle)
		{
			app.ui.error(string::tformat("member '%s' is not for %s", app.member, app.target.len ? app.target : recipe::ttarget()));
			app.ui.hint(string::tformat("its c3ro.json has \"platforms\": %s", s.manifests[i].platforms));
			return false;
		}
		wanted.push(i);
	}
	else if (!app.all && !app.exclude.len && s.current > 0)
	{
		wanted.push(s.current);
	}
	else
	{
		foreach (i, p : s.projects) if (!p.virtual) wanted.push(i);
	}
	foreach (name : app.exclude)
	{
		sz i = s.find(name);
		if (i < 0 || !s.names[i].len)
		{
			app.ui.error(string::tformat("--exclude: no member named '%s'", name));
			return false;
		}
		if (try at = wanted.index_of(i)) wanted.remove_at(at);
	}
	// order: each package after the packages it has path dependencies on, else by name
	List{sz} by_name;
	by_name.tinit();
	for (sz i = 0; i < s.projects.len(); i++) by_name.push(i);
	quicksort(by_name.array_view(), fn int (sz a, sz b, Scope* sc) => sc.names[a].compare_to(sc.names[b]), s);
	List{sz} order;
	order.tinit();
	foreach (i : by_name) s.visit_order(i, &order, 0);
	foreach (i : order)
	{
		if (!wanted.contains(i)) continue;
		if (app.builds && s.pkgs[i].idle)
		{
			s.skipped.push(s.names[i]);
			continue;
		}
		s.chosen.push(i);
	}
	if (!s.chosen.len() && s.skipped.len())
	{
		app.ui.error(string::tformat("no member here is for %s", app.target.len ? app.target : recipe::ttarget()));
		return false;
	}
	if (!s.chosen.len() && app.exclude.len)
	{
		app.ui.error("--exclude left no member");
		return false;
	}
	if (!s.chosen.len())
	{
		app.ui.error("this workspace has no members yet");
		app.ui.hint("create one with `c3ro new <dir>` in the workspace, or list it in \"members\"");
		return false;
	}
	return true;
}

fn void Scope.visit_order(&self, sz i, List{sz}* out, int depth)
{
	if (out.contains(i) || depth > 64) return;
	for (sz k = 0; k < self.projects.len(); k++) if (self.depends_on(i, k)) self.visit_order(k, out, depth + 1);
	if (!out.contains(i)) out.push(i);
}

<* True when package `i` has a path dependency on package `k`. *>
fn bool Scope.depends_on(&self, sz i, sz k)
{
	if (i == k) return false;
	foreach (d : self.manifests[i].deps)
	{
		if (d.source != PATH) continue;
		String dir = sys::is_abs(d.location) ? d.location : string::tformat("%s/%s", self.projects[i].root, d.location);
		if ((sys::tnormal(dir) ?? dir) == self.projects[k].root) return true;
	}
	return false;
}

<* Bring the dependencies of every package in line (REQ-WS-002). *>
fn bool Scope.sync(&self, App* app, SyncMode mode, String only = "", String adopt = "", sz adopt_pkg = 0)
{
	if (!self.take_lock(app)) return false;
	if (app.builds) self.build_chosen_only(app);
	// c3c does not create the parents of --build-dir; one at a time here, before members build in parallel
	foreach (p : self.projects)
	{
		if (!p.out_abs.len || file::is_dir(p.out_abs)) continue;
		if (catch err = path::mkdir(path::tnew(p.out_abs)!!, true))
		{
			app.ui.error(string::tformat("cannot create %s (%s)", p.tshown(p.output), err));
			return false;
		}
	}
	// REQ-LUA-005: a recipe of a dependency not trusted yet is asked about in a terminal, then resolution goes again
	for (int round = 0; round < 16; round++)
	{
		if (sync_all(app, self.root(), &self.manifests[0], self.pkgs.array_view(), mode, only, adopt, adopt_pkg)) return true;
		if (!untrusted.len()) return false;
		if (!app.ui.term.tty || !io::stdin().isatty())
		{
			app.ui.hint("recipes of dependencies run any code: trust one in a terminal when c3ro asks, or list it in the root's c3ro.json:");
			foreach (u : untrusted) app.ui.hint(string::tformat("  \"recipes\": { \"trusted\": { \"%s\": \"%s\" } }", u.name, u.sha));
			return false;
		}
		foreach (u : untrusted)
		{
			bool? yes = app.ui.term.confirm(string::tformat("Run %s for %s? It is not sandboxed", u.shown, u.name), false);
			if (catch yes) return false;
			if (!yes) return false;
			if (!trust(app, self.root().root, &self.manifests[0], u)) return false;
		}
	}
	return false;
}

<* Record `u` as trusted in the root's c3ro.json on disk (not the copy in memory, which a failed `add` must not save) and in `m`. *>
fn bool trust(App* app, String root, Manifest* m, Untrusted u) @local
{
	Manifest disk;
	defer disk.free();
	if (catch disk.load(root))
	{
		app.ui.error("cannot read c3ro.json to trust the recipe");
		return false;
	}
	disk.set_trusted(u.name, u.sha);
	if (catch disk.save(root))
	{
		app.ui.error("cannot write c3ro.json");
		return false;
	}
	m.set_trusted(u.name, u.sha);
	app.ui.ok(string::tformat("trusted the recipe of %s in c3ro.json", u.name));
	return true;
}

<* The header's detail: the optimization level of the one package, or how many members. Temp memory. *>
fn String Scope.tdetail(&self, App* app)
{
	String d = self.chosen.len() == 1 ? self.projects[self.chosen[0]].opt : string::tformat("%d members", self.chosen.len());
	return app.target.len ? string::tformat("%s • %s", d, app.target) : d;
}


<*
 Another c3ro in the same project would change .c3ro/deps and rebuild library members under this one, so
 syncing and building wait for it. Held until unlock() or free().
*>
fn bool Scope.take_lock(&self, App* app) => self.lock_at(app, self.root().root);

<* Take the lock of the project or workspace at `root`. *>
fn bool Scope.lock_at(&self, App* app, String root)
{
	if (self.locked) return true;
	String dir = string::tformat("%s/.c3ro", root);
	String f = dir.tconcat("/lock");
	if (catch path::mkdir(path::tnew(dir)!!, true))
	{
		app.ui.error(string::tformat("cannot create %s", dir));
		return false;
	}
	File? lock = file::open(f, "a");
	if (catch lock)
	{
		app.ui.error(string::tformat("cannot open %s", f));
		return false;
	}
	sys::keep_from_children(lock);
	if (!sys::try_lock(lock))
	{
		app.ui.step("Waiting", "for another c3ro in this project");
		if (catch sys::lock(lock))
		{
			(void)lock.close();
			app.ui.error(string::tformat("cannot lock %s", f));
			return false;
		}
	}
	self.lock = lock;
	self.locked = true;
	return true;
}

<* Let other c3ro processes sync and build, such as while `run` runs the program. *>
fn void Scope.unlock(&self)
{
	if (!self.locked) return;
	(void)self.lock.close();
	self.locked = false;
}
