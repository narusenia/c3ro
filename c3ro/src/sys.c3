<* OS-dependent file operations and paths (ADR-0010, ADR-0014). Links are in sys_posix.c3 and sys_win32.c3. *>
module c3ro::sys;
import std::io, std::io::file, std::io::path, std::os::env, libc;

excuse SYS_FAILED;

<* `p` with `/` between its parts: Windows gives paths with `\`, c3ro handles them with `/`. Temp memory. *>
fn String tslashes(String p) => env::WIN32 ? p.treplace("\\", "/") : p;

<* True for `/x`, and on Windows also for `C:/x` and `C:\x`. *>
fn bool is_abs(String p)
{
	if (p.starts_with("/")) return true;
	return env::WIN32 && p.len >= 3 && p[0].is_alpha() && p[1] == ':' && (p[2] == '/' || p[2] == '\\');
}

<* `p` without `.` and `..` parts, with `/`. Temp memory. *>
fn String? tnormal(String p) => tslashes(path::normalize(tslashes(p).tcopy(), POSIX)!);

<* The current directory, with `/`. Temp memory. *>
fn String? tcwd() => tslashes((String)path::tcwd()!);

<* An executable's file name on this OS: `name.exe` on Windows. Temp memory. *>
fn String texe(String name, String os) => os == "windows" ? name.tconcat(".exe") : name;

<*
 Write `data` to `file` through a temporary file next to it, so an interrupted write never leaves `file`
 cut short (c3ro.json, c3ro.lock, project.json).
*>
fn void? save_atomic(String file, String data) => @pool()
{
	String tmp = file.tconcat(".tmp");
	file::save(tmp, data)!;
	if (catch err = replace_file(tmp, file))
	{
		(void)file::delete(tmp);
		return err~;
	}
}

<* Atomic rename within one file system. *>
fn void? rename(String from, String to) => @pool()
{
	if (libc::rename(from.zstr_tcopy(), to.zstr_tcopy()) != 0) return SYS_FAILED~;
}

<*
 REQ-DEP-008: $C3RO_CACHE, else %LOCALAPPDATA%\c3ro on Windows, else $XDG_CACHE_HOME/c3ro, else ~/.cache/c3ro. Temp
 memory.
*>
fn String? tcache_dir()
{
	if (try d = env::tget_var("C3RO_CACHE")) if (d.len) return tslashes(d);
	$if env::WIN32:
		return tslashes(env::tget_var("LOCALAPPDATA")!).tconcat("/c3ro");
	$else
		if (try x = env::tget_var("XDG_CACHE_HOME")) if (x.len) return x.tconcat("/c3ro");
		String home = env::tget_var("HOME")!;
		return home.tconcat("/.cache/c3ro");
	$endif
}
