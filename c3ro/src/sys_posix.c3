<* Links with symlinks (macOS, Linux). *>
module c3ro::sys @feat(!WIN32);
import std::io;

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
