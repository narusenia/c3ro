<* `cache` (REQ-DEP-012): what the shared cache holds, and removing it. *>
module c3ro;
import std::io, std::io::file, std::io::path, std::collections::list, std::time;
import c3ro::ui, c3ro::sys;

const String[] CACHE_KINDS = { "git", "src", "built", "registry" };

<* Record that a build used the cache entry holding `p` (`<kind>/<entry>/...`); outside the cache, nothing. *>
fn void mark_used(String p) => @pool()
{
	String cache = (sys::tcache_dir() ?? "").trim_right("/");
	if (!cache.len || !p.starts_with(cache.tconcat("/"))) return;
	String[] parts = p[cache.len + 1..].tsplit("/");
	if (parts.len < 2 || parts[0] == "used") return;
	String dir = string::tformat("%s/used/%s", cache, parts[0]);
	// worker threads mark at once: mkdir_all copes with a parent another one just made
	if (catch mkdir_all(dir)) return;
	(void)file::save(string::tformat("%s/%s", dir, parts[1]), "");
}

<* Bytes in `p`, a file or a directory. *>
fn long tree_size(String p) @local
{
	if (!file::is_dir(p)) return file::get_size(p) ?? 0;
	long total;
	PathList? all = path::ls(tmem, path::tnew(p)!!, true, true, "", true);
	if (catch all) return 0;
	foreach (f : all) total += file::get_size(string::tformat("%s/%s", p, (String)f)) ?? 0;
	return total;
}

fn String tbytes(long n) @local
{
	if (n < 1024) return string::tformat("%d B", n);
	if (n < 1024 * 1024) return string::tformat("%.1f KiB", (double)n / 1024);
	if (n < 1024 * 1024 * 1024) return string::tformat("%.1f MiB", (double)n / (1024 * 1024));
	return string::tformat("%.1f GiB", (double)n / (1024 * 1024 * 1024));
}

fn String[] tentries(String dir) @local
{
	List{String} out;
	out.tinit();
	PathList? all = path::ls(tmem, path::tnew(dir)!!);
	if (catch all) return { };
	foreach (f : all) out.push(((String)f).tcopy());
	return out.array_view();
}

fn bool remove_any(String p) @local
{
	if (sys::is_link(p)) return @ok(sys::remove_link(p));
	if (!file::is_dir(p)) return @ok(file::delete(p));
	if (@ok(path::rmtree(path::tnew(p)!!))) return true;
	// git keeps its packs read-only, and Windows does not delete read-only files
	PathList? all = path::ls(tmem, path::tnew(p)!!, true, true, "", true);
	if (catch all) return false;
	foreach (f : all) (void)file::chmod(string::tformat("%s/%s", p, (String)f), FilePermission.USER_READ | FilePermission.USER_WRITE);
	return @ok(path::rmtree(path::tnew(p)!!));
}

fn int cmd_cache(App* app, String sub, int days)
{
	String? cache = sys::tcache_dir();
	if (catch cache)
	{
		app.ui.error("cannot find a cache directory: set C3RO_CACHE");
		return 1;
	}
	switch (sub)
	{
		case "":
		case "list":
			io::printn(cache);
			foreach (kind : CACHE_KINDS)
			{
				String dir = string::tformat("%s/%s", cache, kind);
				String[] names = tentries(dir);
				io::printfn("  %-9s %4d %-8s %s", kind, names.len, names.len == 1 ? "entry" : "entries", tbytes(tree_size(dir)));
			}
			return 0;
		case "clean":
		case "prune":
			break;
		default:
			app.ui.error(string::tformat("unknown cache command '%s'", sub));
			app.ui.hint("use `c3ro cache list`, `c3ro cache clean` or `c3ro cache prune [--days <n>]`");
			return 2;
	}
	app.ui.header("cache", sub == "clean" ? "clean" : string::tformat("prune • unused for %d days", days));
	// projects resolving now would lose what they just fetched
	File? held = lock_cache(app);
	if (catch err = held)
	{
		app.ui.error(string::tformat("cannot lock the cache (%s)", err));
		return 1;
	}
	defer (void)held.close();
	Time limit = time::now().add_days(-(long)days);
	int removed;
	long freed;
	bool failed;
	foreach (kind : CACHE_KINDS)
	{
		String dir = string::tformat("%s/%s", cache, kind);
		// shortcut: paths stay in the temp allocator until the command ends; fine for a cache of thousands of files
		foreach (name : tentries(dir))
		{
			String entry = string::tformat("%s/%s", dir, name);
			String marker = string::tformat("%s/used/%s/%s", cache, kind, name);
			if (sub == "prune")
			{
				Time used = file::last_modified(file::is_file(marker) ? marker : entry) ?? time::now();
				if (used > limit) continue;
			}
			long size = tree_size(entry);
			if (!remove_any(entry))
			{
				app.ui.warn(string::tformat("cannot remove %s", entry));
				failed = true;
				continue;
			}
			(void)file::delete(marker);
			removed++;
			freed += size;
		}
	}
	if (sub == "clean") (void)path::rmtree(path::tnew(string::tformat("%s/used", cache))!!);
	app.ui.ok(string::tformat("removed %d %s, %s", removed, removed == 1 ? "entry" : "entries", tbytes(freed)));
	if (removed && app.ui.normal()) app.ui.hint("projects fetch what they need again on their next build; plain c3c needs `c3ro fetch` first");
	return failed ? 1 : 0;
}
