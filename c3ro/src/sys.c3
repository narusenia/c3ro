<* OS-dependent file operations (ADR-0010). macOS and Linux only for now. *>
module c3ro::sys;
import std::io, std::os::env, libc;

excuse SYS_FAILED;

extern fn CInt symlink(ZString target, ZString link) @local;
extern fn CInt unlink(ZString path) @local;

<* Make `link` a symlink to `target`, replacing a file or link already there. *>
fn void? relink(String target, String link) => @pool()
{
	(void)unlink(link.zstr_tcopy());
	if (symlink(target.zstr_tcopy(), link.zstr_tcopy()) != 0) return SYS_FAILED~;
}

fn void? remove_link(String link) => @pool()
{
	if (unlink(link.zstr_tcopy()) != 0) return SYS_FAILED~;
}

<* Atomic rename within one file system. *>
fn void? rename(String from, String to) => @pool()
{
	if (libc::rename(from.zstr_tcopy(), to.zstr_tcopy()) != 0) return SYS_FAILED~;
}

<* REQ-DEP-008: $C3RO_CACHE, else $XDG_CACHE_HOME/c3ro, else ~/.cache/c3ro. Temp memory. *>
fn String? tcache_dir()
{
	if (try d = env::tget_var("C3RO_CACHE")) if (d.len) return d;
	if (try x = env::tget_var("XDG_CACHE_HOME")) if (x.len) return x.tconcat("/c3ro");
	String home = env::tget_var("HOME")!;
	return home.tconcat("/.cache/c3ro");
}
