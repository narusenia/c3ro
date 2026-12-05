<* `package --bundle` (REQ-CLI-007, ADR-0019): a library and every library it needs as one .c3l. *>
module c3ro::bundle;
import std::io, std::io::file, std::io::path, std::encoding::json, std::collections::object, std::collections::list;
import std::compression::zip, std::sort;
import c3ro::jsonw, c3ro::sys;

<* The directory that holds every library's linked libraries in the bundle. *>
const String LINK_DIR = "linked-libs";

const String[] TOP_KEYS = { "provides", "version", "langrev", "authors", "vendor", "sources", "c-sources", "c-include-dirs",
	"cflags", "wincrt", "dependencies", "linklib-dir", "targets" };
const String[] TARGET_KEYS = { "sources", "c-sources", "c-include-dirs", "linked-libraries", "link-args", "dependencies", "vendor" };

struct BundleFile
{
	String path; // with `/`
	char[] data;
}

<* A library to bundle. Its files go below `<name>/`. *>
struct Lib
{
	String name;
	Object* manifest;
	List{BundleFile} files; // without manifest.json
}

<* Read a .c3l: a zip as c3c packs it, or a directory as recipes leave it. Temp memory. *>
fn Lib? tload(String name, String c3l)
{
	Lib lib = { .name = name };
	lib.files.tinit();
	String text;
	if (file::is_dir(c3l))
	{
		foreach (f : path::ls(tmem, path::tnew(c3l)!, true, false, "", true)!)
		{
			String rel = sys::tslashes((String)f);
			char[] data = file::load_temp(string::tformat("%s/%s", c3l, rel))!;
			if (rel == "manifest.json")
			{
				text = (String)data;
				continue;
			}
			lib.files.push({ rel, data });
		}
	}
	else
	{
		ZipArchive z = zip::open(tmem, c3l)!;
		defer (void)z.close();
		for (sz i = 0; i < z.count(); i++)
		{
			ZipEntry e = z.stat_at(i)!;
			if (e.is_directory) continue;
			char[] data = z.read_file_all(tmem, e.name)!;
			if (e.name == "manifest.json")
			{
				text = (String)data;
				continue;
			}
			lib.files.push({ e.name.tcopy(), data });
		}
	}
	lib.manifest = json::tparse(text)!;
	if (!lib.manifest.is_map()) return json::UNEXPECTED_CHARACTER~;
	return lib;
}

<* The strings of the array `key` of `o`; none when it is missing. Temp memory. *>
fn String[] tstrings(Object* o, String key)
{
	List{String} out;
	out.tinit();
	Object*? a = o.get(key);
	if (catch a) return { };
	for (sz i = 0; i < a.get_len(); i++) if (try s = a.get_string_at(i)) out.push(s);
	return out.array_view();
}

fn void add_unique(List{String}* to, String[] items) @local
{
	foreach (s : items) if (!to.contains(s)) to.push(s);
}

<* Paths of a library, as seen from the bundle's root. *>
fn void add_prefixed(List{String}* to, String lib, String[] paths) @local
{
	// shortcut: absolute paths get the prefix too; c3c-made manifests have none
	foreach (p : paths) to.push(string::tformat("%s/%s", lib, p));
}

<* The modules a C3 source declares. *>
fn void add_modules(List{String}* to, String text) @local
{
	// shortcut: a `module` line inside a block comment counts too; none is known in a library
	foreach (line : text.tsplit("\n"))
	{
		String t = line.trim();
		if (!t.starts_with("module ")) continue;
		String rest = t[7..].trim();
		sz end = rest.len;
		foreach (i, c : rest)
		{
			if (c == ';' || c == ' ' || c == '\t' || c == '@' || c == '{' || c == '<')
			{
				end = i;
				break;
			}
		}
		if (end && !to.contains(rest[:end])) to.push(rest[:end]);
	}
}

fn bool has_c(Object* m) @local
{
	if (tstrings(m, "c-sources").len) return true;
	if (try t = m.get("targets"))
	{
		bool found;
		t.@each_entry(; String k, Object* v)
		{
			if (v.is_map() && tstrings(v, "c-sources").len) found = true;
		};
		return found;
	}
	return false;
}

<*
 Merge `libs` (the chosen library first, then each library before the ones it needs) into the files of one
 library: each library below `<name>/`, every linked library below `linked-libs/`, and one manifest.json.
 Returns why it cannot, or "". Temp memory.
*>
fn String tmerge(Lib[] libs, String provides, String version, List{BundleFile}* out)
{
	List{String} names;
	names.tinit();
	foreach (&l : libs) names.push(l.name);

	// keys c3c applies to all of a library's C sources or runs, which cannot stay one library's
	String cflags;
	String cflags_from;
	String wincrt;
	String wincrt_from;
	foreach (&l : libs)
	{
		String why;
		l.manifest.@each_entry(; String key, Object* v)
		{
			bool known;
			foreach (k : TOP_KEYS) if (k == key) known = true;
			if (!known && !why.len) why = string::tformat("%s: \"%s\" cannot be bundled", l.name, key);
		};
		if (why.len) return why;
		if (try t = l.manifest.get("targets"))
		{
			if (!t.is_map()) return string::tformat("%s: \"targets\" is not an object", l.name);
			t.@each_entry(; String target, Object* v)
			{
				if (!v.is_map())
				{
					if (!why.len) why = string::tformat("%s: \"targets\".\"%s\" is not an object", l.name, target);
					v = object::new_obj(tmem);
				}
				v.@each_entry(; String key, Object* x)
				{
					bool known;
					foreach (k : TARGET_KEYS) if (k == key) known = true;
					if (!known && !why.len) why = string::tformat("%s: \"%s\" of target %s cannot be bundled", l.name, key, target);
				};
			};
			if (why.len) return why;
		}
		if (has_c(l.manifest))
		{
			String c = l.manifest.get_string("cflags") ?? "";
			if (!cflags_from.len)
			{
				cflags = c;
				cflags_from = l.name;
			}
			else if (c != cflags)
			{
				return string::tformat("%s and %s have C sources with different \"cflags\"", cflags_from, l.name);
			}
		}
		if (try w = l.manifest.get_string("wincrt"))
		{
			if (!wincrt_from.len)
			{
				wincrt = w;
				wincrt_from = l.name;
			}
			else if (w != wincrt)
			{
				return string::tformat("%s and %s have different \"wincrt\"", wincrt_from, l.name);
			}
		}
	}

	// files: a module or a linked library in two libraries is an error, not a choice
	List{String[2]} owners; // { module, library }
	owners.tinit();
	List{String[2]} linked; // { path in the bundle, library }
	linked.tinit();
	bool any_linked;
	foreach (&l : libs)
	{
		String dir = (l.manifest.get_string("linklib-dir") ?? "").trim_right("/");
		if (dir.starts_with("./")) dir = dir[2..];
		if (dir == ".") return string::tformat("%s: \"linklib-dir\" \".\" cannot be bundled", l.name);
		if (dir.len) any_linked = true;
		List{String} mods;
		mods.tinit();
		foreach (f : l.files)
		{
			if (dir.len && f.path.starts_with(dir.tconcat("/")))
			{
				String to = string::tformat("%s%s", LINK_DIR, f.path[dir.len..]);
				foreach (e : linked) if (e[0] == to) return string::tformat(
					"linked library %s is in both %s and %s",
					f.path[dir.len + 1..],
					e[1],
					l.name
				);
				linked.push({ to, l.name });
				out.push({ to, f.data });
				continue;
			}
			if (f.path.ends_with(".c3") || f.path.ends_with(".c3i")) add_modules(&mods, (String)f.data);
			out.push({ string::tformat("%s/%s", l.name, f.path), f.data });
		}
		foreach (mod : mods)
		{
			foreach (e : owners) if (e[0] == mod) return string::tformat("module %s is in both %s and %s", mod, e[1], l.name);
			owners.push({ mod, l.name });
		}
	}

	List{String} sources;
	List{String} c_sources;
	List{String} includes;
	List{String} deps;
	sources.tinit();
	c_sources.tinit();
	includes.tinit();
	deps.tinit();
	foreach (&l : libs)
	{
		add_prefixed(&sources, l.name, tstrings(l.manifest, "sources"));
		// without "sources", c3c reads the .c3 and .c3i files at the library's top
		if (!l.manifest.has_key("sources"))
		{
			foreach (f : l.files) if (!f.path.contains(
				"/"
			) && (f.path.ends_with(".c3") || f.path.ends_with(".c3i"))) sources.push(string::tformat("%s/%s", l.name, f.path));
		}
		add_prefixed(&c_sources, l.name, tstrings(l.manifest, "c-sources"));
		add_prefixed(&includes, l.name, tstrings(l.manifest, "c-include-dirs"));
		foreach (d : tstrings(l.manifest, "dependencies")) if (!names.contains(d) && !deps.contains(d)) deps.push(d);
	}

	// targets: without "targets" a library supports every platform, so the bundle supports what all the others do
	List{String} targets;
	targets.tinit();
	bool first = true;
	foreach (&l : libs)
	{
		Object*? t = l.manifest.get("targets");
		if (catch t) continue;
		List{String} keys;
		keys.tinit();
		t.@each_entry(; String k, Object* v)
		{
			keys.push(k);
		};
		if (first)
		{
			targets.push_all(keys.array_view());
			first = false;
			continue;
		}
		for (sz i = targets.len(); i > 0; i--) if (!keys.contains(targets[i - 1])) targets.remove_at(i - 1);
	}
	if (!first && !targets.len()) return "the libraries have no target in common";
	quicksort(targets.array_view(), fn int (String a, String b) => a.compare_to(b));

	DString m = dstring::temp();
	m.appendf("{\n  \"provides\": %s", jsonw::tquote(provides));
	if (version.len) m.appendf(",\n  \"version\": %s", jsonw::tquote(version));
	if (try rev = libs[0].manifest.get_string("langrev")) m.appendf(",\n  \"langrev\": %s", jsonw::tquote(rev));
	field(&m, "authors", tstrings(libs[0].manifest, "authors"));
	field(&m, "sources", sources.array_view());
	field(&m, "c-sources", c_sources.array_view());
	field(&m, "c-include-dirs", includes.array_view());
	if (cflags.len) m.appendf(",\n  \"cflags\": %s", jsonw::tquote(cflags));
	if (wincrt.len) m.appendf(",\n  \"wincrt\": %s", jsonw::tquote(wincrt));
	field(&m, "dependencies", deps.array_view());
	if (any_linked) m.appendf(",\n  \"linklib-dir\": %s", jsonw::tquote(LINK_DIR));
	if (!first)
	{
		m.append(",\n  \"targets\": {");
		foreach (i, target : targets)
		{
			List{String} t_sources;
			List{String} t_c;
			List{String} t_inc;
			List{String} t_libs;
			List{String} t_args;
			List{String} t_deps;
			t_sources.tinit();
			t_c.tinit();
			t_inc.tinit();
			t_libs.tinit();
			t_args.tinit();
			t_deps.tinit();
			foreach (&l : libs)
			{
				Object* entry = (l.manifest.get("targets") ?? object::new_obj(tmem)).get(target) ?? object::new_obj(tmem);
				add_prefixed(&t_sources, l.name, tstrings(entry, "sources"));
				add_prefixed(&t_c, l.name, tstrings(entry, "c-sources"));
				add_prefixed(&t_inc, l.name, tstrings(entry, "c-include-dirs"));
				add_unique(&t_libs, tstrings(entry, "linked-libraries"));
				// flags may come in pairs (`-framework Cocoa`), so nothing is dropped
				t_args.push_all(tstrings(entry, "link-args"));
				foreach (d : tstrings(entry, "dependencies")) if (!names.contains(d) && !t_deps.contains(d)) t_deps.push(d);
			}
			DString e = dstring::temp();
			field(&e, "sources", t_sources.array_view(), " ");
			field(&e, "c-sources", t_c.array_view(), " ");
			field(&e, "c-include-dirs", t_inc.array_view(), " ");
			field(&e, "linked-libraries", t_libs.array_view(), " ");
			field(&e, "link-args", t_args.array_view(), " ");
			field(&e, "dependencies", t_deps.array_view(), " ");
			String body = e.str_view();
			m.appendf("%s\n    %s: {%s }", i ? "," : "", jsonw::tquote(target), body.len ? body[1..] : "");
		}
		m.append("\n  }");
	}
	m.append("\n}\n");
	out.push({ "manifest.json", m.str_view() });
	return "";
}

<* `,\n  "key": [ ... ]` (or `, "key": [ ... ]` with sep " "), when `items` is not empty. *>
fn void field(DString* m, String key, String[] items, String sep = "\n  ") @local
{
	if (items.len) m.appendf(",%s%s: %s", sep, jsonw::tquote(key), jsonw::tarray(items));
}

<* Write `items` as the zip `file`, through a temporary file. *>
fn void? save(String c3l, BundleFile[] items) => @pool()
{
	String tmp = c3l.tconcat(".tmp");
	ZipArchive z = zip::open(tmem, tmp, "w")!;
	foreach (it : items)
	{
		if (catch err = z.write_file(it.path, it.data))
		{
			(void)z.close();
			(void)file::delete(tmp);
			return err~;
		}
	}
	z.close()!;
	if (catch err = sys::replace_file(tmp, c3l))
	{
		(void)file::delete(tmp);
		return err~;
	}
}
