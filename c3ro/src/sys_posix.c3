<* Links with symlinks (macOS, Linux). *>
module c3ro::sys @feat(!WIN32);
import std::io, std::io::file, std::io::path, libc;

extern fn CInt symlink(ZString target, ZString link) @local;
extern fn CInt unlink(ZString path) @local;
extern fn sz readlink(ZString path, char* buf, usz size) @local;
extern fn CInt getpid() @local;
extern fn CInt flock(CInt fd, CInt operation) @local;
extern fn CInt fcntl(CInt fd, CInt cmd, ...) @local;

const CInt LOCK_EX @local = 2;
const CInt LOCK_NB @local = 4;
const CInt F_SETFD @local = 2;
const CInt FD_CLOEXEC @local = 1;

<*
 Make `link` a symlink to `target`, replacing a file or link already there. Another c3ro in the same
 project may be reading the link: one that is already right is kept, and a new one replaces it at once.
*>
fn void? relink(String target, String link) => @pool()
{
	char[4096] buf;
	sz n = readlink(link.zstr_tcopy(), &buf[0], buf.len);
	if (n >= 0 && (String)buf[:n] == target) return;
	String tmp = string::tformat("%s.%d.tmp", link, getpid());
	(void)unlink(tmp.zstr_tcopy());
	if (symlink(target.zstr_tcopy(), tmp.zstr_tcopy()) != 0) return SYS_FAILED~;
	if (libc::rename(tmp.zstr_tcopy(), link.zstr_tcopy()) != 0)
	{
		// a directory in its place (an unpacked .c3l, say) cannot be renamed over: remove it, then try again
		if (n < 0 && file::is_dir(link) && @ok(path::rmtree(path::tnew(link)!)) && libc::rename(tmp.zstr_tcopy(), link.zstr_tcopy()) == 0) return;
		(void)unlink(tmp.zstr_tcopy());
		return SYS_FAILED~;
	}
}

<* True when `p` is a symlink. *>
fn bool is_link(String p) => @pool()
{
	char[1] buf;
	return readlink(p.zstr_tcopy(), &buf[0], buf.len) >= 0;
}

fn void? remove_link(String link) => @pool()
{
	if (unlink(link.zstr_tcopy()) != 0) return SYS_FAILED~;
}

<* Take the exclusive lock on `f` if no other process holds it. Closing `f` releases it. *>
fn bool try_lock(File f) => flock((CInt)f.fd(), LOCK_EX | LOCK_NB) == 0;

<* Wait for the exclusive lock on `f`. *>
fn void? lock(File f)
{
	while (flock((CInt)f.fd(), LOCK_EX) != 0)
	{
		if (libc::errno() != Errno.EINTR) return SYS_FAILED~;
	}
}

<* Keep `f` from programs c3ro starts, so a program left running does not hold the project lock. *>
fn void keep_from_children(File f) => (void)fcntl((CInt)f.fd(), F_SETFD, FD_CLOEXEC);

<* Rename `from` over `to` in one step. *>
fn void? replace_file(String from, String to) => @pool()
{
	if (libc::rename(from.zstr_tcopy(), to.zstr_tcopy()) != 0) return SYS_FAILED~;
}
