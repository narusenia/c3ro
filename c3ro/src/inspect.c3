<* `tree`, `why` and `outdated` (REQ-DEP-011): what c3ro.lock resolved, and why. *>
module c3ro;
import std::io, std::math, std::collections::list;
import c3ro::ui, c3ro::lock, c3ro::manifest, c3ro::toolchain, c3ro::sys;

<* Open the scope, bring c3ro.lock in line with c3ro.json, and load it. *>
fn bool open_lock(App* app, Scope* s, Lock* l, String command, String detail) @local
{
	if (!open_scope(app, s)) return false;
	app.ui.header(command, detail);
	s.print_warnings(app);
	if (!s.sync(app, app.locked ? FROZEN : AUTO)) return false;
	if (catch l.load(s.root().root))
	{
		app.ui.error("c3ro.lock is not valid; delete it and run `c3ro fetch`");
		return false;
	}
	return true;
}

<* "(root)" or the member's name: how c3ro.lock's requested-by names package `i`. *>
fn String towner(Scope* s, sz i) @local => i == 0 ? "(root)" : s.names[i];

fn String tlabel_of(Scope* s, sz i) @local => i == 0 ? tdisplay_name(s.root(), "") : s.names[i];

fn bool asked_by(Entry* e, String who) @local
{
	foreach (b : e.by.tsplit(",")) if (b == who) return true;
	return false;
}

<* `git tag:v1 51b7f2a`, `path libs/core`, `registry t/twice@1.0.0`. Temp memory. *>
fn String tentry(Entry* e) @local
{
	switch (e.source)
	{
		case PATH: return string::tformat("path %s", e.location);
		case GIT: return string::tformat("git %s %s", e.request, e.commit[:math::min((sz)7, e.commit.len)]).trim();
		case REGISTRY: return string::tformat("registry %s", e.location);
	}
}

fn void print_children(Lock* l, String who, String indent, List{String}* shown, int depth) @local
{
	List{Entry*} kids;
	kids.tinit();
	foreach (&e : l.entries) if (asked_by(e, who)) kids.push(e);
	foreach (k, e : kids)
	{
		bool last = k == kids.len() - 1;
		bool again = shown.contains(e.name);
		io::printfn("%s%s %s  %s%s", indent, last ? "└──" : "├──", e.name, tentry(e), again ? " (*)" : "");
		if (again || depth > 64) continue;
		shown.push(e.name);
		print_children(l, e.name, indent.tconcat(last ? "    " : "│   "), shown, depth + 1);
	}
}

fn int cmd_tree(App* app)
{
	Scope s;
	defer s.free();
	Lock l;
	defer l.free();
	if (!open_lock(app, &s, &l, "tree", s.in_ws ? "workspace" : "")) return 1;
	foreach (n, i : s.chosen)
	{
		if (n) io::printn();
		io::printn(tlabel_of(&s, i));
		List{String} shown;
		shown.tinit();
		print_children(&l, towner(&s, i), "", &shown, 0);
	}
	return 0;
}

<* Every chain of requests from a package to `name`, as `app → core → leaf`. *>
fn void chains(Scope* s, Lock* l, String name, String tail, List{String}* out, int depth, List{String}* on_path) @local
{
	if (depth > 64 || on_path.contains(name)) return;
	on_path.push(name);
	defer on_path.pop()!!;
	Entry*? e = null;
	foreach (&x : l.entries) if (x.name == name) e = x;
	if (catch e) return;
	if (!e) return;
	foreach (who : e.by.tsplit(","))
	{
		String chain = string::tformat("%s → %s", who, tail);
		bool package;
		foreach (i, n : s.names)
		{
			if (towner(s, i) != who) continue;
			package = true;
			out.push(string::tformat("%s → %s", tlabel_of(s, i), tail));
		}
		// a member's name may also be a library someone asked for: follow both
		bool library;
		foreach (&x : l.entries) if (x.name == who) library = true;
		if (library) chains(s, l, who, chain, out, depth + 1, on_path);
		if (!package && !library) out.push(chain);
	}
}

fn int cmd_why(App* app, String name)
{
	Scope s;
	defer s.free();
	Lock l;
	defer l.free();
	if (!open_lock(app, &s, &l, "why", name)) return 1;
	bool known;
	foreach (&e : l.entries) if (e.name == name) known = true;
	if (!known)
	{
		app.ui.error(string::tformat("'%s' is not in c3ro.lock", name));
		return 1;
	}
	List{String} out;
	out.tinit();
	List{String} on_path;
	on_path.tinit();
	chains(&s, &l, name, name, &out, 0, &on_path);
	foreach (c : out) io::printn(c);
	return 0;
}

<* Compare `v1.2.10` and `1.3`: numbers part by part, after an optional `v`. Not a version: -2. *>
fn int compare_versions(String a, String b)
{
	if (!looks_like_version(a) || !looks_like_version(b)) return -2;
	String[] x = a.trim_left("v").tsplit(".");
	String[] y = b.trim_left("v").tsplit(".");
	for (sz i = 0; i < math::max(x.len, y.len); i++)
	{
		long p = i < x.len ? leading_number(x[i]) : 0;
		long q = i < y.len ? leading_number(y[i]) : 0;
		if (p != q) return p < q ? -1 : 1;
	}
	// the same numbers: a pre-release (`1.0.0-rc1`) comes before the release
	bool pa = a.contains("-");
	bool pb = b.contains("-");
	if (pa != pb) return pa ? -1 : 1;
	if (pa) return a.compare_to(b) < 0 ? -1 : a.compare_to(b) > 0 ? 1 : 0;
	return 0;
}

fn bool looks_like_version(String s)
{
	String t = s.starts_with("v") ? s[1..] : s;
	return t.len > 0 && t[0] >= '0' && t[0] <= '9';
}

fn long leading_number(String s) @local
{
	long n;
	foreach (c : s)
	{
		if (c < '0' || c > '9') break;
		n = n * 10 + (long)(c - '0');
	}
	return n;
}

<* The highest version-like tag of the mirror, or "". Temp memory. *>
fn String tlatest_tag(String mirror) @local
{
	String tags = git_output({ "--git-dir", mirror, "tag", "--list" }) ?? "";
	String best;
	foreach (t : tags.tsplit("\n"))
	{
		t = t.trim();
		if (!looks_like_version(t)) continue;
		if (!best.len || compare_versions(t, best) > 0) best = t;
	}
	return best;
}

<* `Latest: 1.0.1` of `c3c fetch-info`, or "". Temp memory. *>
fn String tregistry_latest(Project* p, String spec) @local
{
	List{String} argv;
	argv.tinit();
	argv.push(toolchain::tc3c());
	if (p.fetch_url.len) argv.push_all({ "--fetch-url", p.fetch_url });
	argv.push_all({ "fetch-info", spec[:spec.rindex_of("@") ?? spec.len] });
	toolchain::show(argv.array_view());
	DString out = dstring::temp();
	int? rc = toolchain::run_capture(argv.array_view(), &out);
	if (catch rc) return "";
	if (rc != 0) return "";
	foreach (line : out.str_view().tsplit("\n")) if (line.starts_with("Latest:")) return line["Latest:".len..].trim().tcopy();
	return "";
}

fn int cmd_outdated(App* app)
{
	Scope s;
	defer s.free();
	Lock l;
	defer l.free();
	if (!open_lock(app, &s, &l, "outdated", "")) return 1;
	String? cache = sys::tcache_dir();
	if (catch cache)
	{
		app.ui.error("cannot find a cache directory: set C3RO_CACHE");
		return 1;
	}
	// the mirrors are fetched: projects resolving at the same time share them
	File? cache_lock = lock_cache(app);
	defer if (try cache_lock) (void)cache_lock.close();
	List{String[3]} rows; // { name, current, newer }
	rows.tinit();
	foreach (&e : l.entries)
	{
		switch (e.source)
		{
			case PATH:
				continue;
			case REGISTRY:
				String current = manifest::registry_version(e.location);
				String latest = offline ? "" : tregistry_latest(s.root(), e.location);
				if (latest.len && compare_versions(latest, current) > 0) rows.push({ e.name, current, latest });
			case GIT:
				String mirror = string::tformat("%s/git/%s", cache, tsanitize(e.location));
				if (catch err = git_fetch(e.location, mirror))
				{
					app.ui.warn(string::tformat("%s: cannot look for newer commits (%s)", e.name, err));
					continue;
				}
				if (e.request.starts_with("tag:"))
				{
					String current = e.request[4..];
					String latest = tlatest_tag(mirror);
					if (latest.len && compare_versions(latest, current) > 0) rows.push({ e.name, current, latest });
				}
				else if (e.request.starts_with("branch:"))
				{
					String branch = e.request[7..];
					String head = git_output(
						{ "--git-dir", mirror, "rev-parse", "--verify", "--quiet", string::tformat("refs/heads/%s^{commit}", branch) }
					) ?? "";
					if (head.len && head != e.commit) rows.push(
						{ e.name, string::tformat("%s %s", branch, e.commit[:7]), string::tformat("%s %s", branch, head[:7]) }
					);
				}
		}
	}
	if (!rows.len())
	{
		app.ui.ok("every dependency is up to date");
		return 0;
	}
	sz w0 = 4;
	sz w1 = 7;
	foreach (r : rows)
	{
		w0 = math::max(w0, r[0].len);
		w1 = math::max(w1, r[1].len);
	}
	io::printfn("%-*s  %-*s  %s", (int)w0, "name", (int)w1, "current", "newer");
	foreach (r : rows) io::printfn("%-*s  %-*s  %s", (int)w0, r[0], (int)w1, r[1], r[2]);
	if (app.ui.normal()) app.ui.hint("move a branch with `c3ro update <name>`; a newer tag or version is a change to c3ro.json");
	return 0;
}
