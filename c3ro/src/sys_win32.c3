<*
 Links on Windows (ADR-0014): a symlink when Windows allows it, else a junction (directories) or a hard
 link (files), else a copy.
*>
module c3ro::sys @feat(WIN32);
import std::io, std::io::file, std::io::path, std::os::win32, std::os::process;

const Win32_DWORD REPARSE_POINT @local = 0x400; // FILE_ATTRIBUTE_REPARSE_POINT
const Win32_DWORD DIRECTORY @local = 0x10; // FILE_ATTRIBUTE_DIRECTORY
const Win32_DWORD NO_FILE @local = 0xFFFFFFFF; // INVALID_FILE_ATTRIBUTES
const ulong SYMLINK_DIR @local = 0x1; // SYMBOLIC_LINK_FLAG_DIRECTORY
const ulong SYMLINK_UNPRIVILEGED @local = 0x2; // SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE (developer mode)

extern fn char create_symlink(WString link, WString target, Win32_DWORD flags) @cname("CreateSymbolicLinkW") @local;
extern fn Win32_BOOL create_hard_link(WString link, WString target, void* security) @cname("CreateHardLinkW") @local;

fn WString? wide(String p) @local => p.treplace("/", "\\").to_temp_wstring();

<* Make `link` point to `target`, replacing a file, link or copy already there. *>
fn void? relink(String target, String link) => @pool()
{
	// writing through a link that is still there would change what it points to
	if (catch remove_link(link)) if (win32::getFileAttributesW(wide(link)!) != NO_FILE) return SYS_FAILED~;
	bool dir = file::is_dir(target);
	WString wl = wide(link)!;
	WString wt = wide(target)!;
	if (create_symlink(wl, wt, (Win32_DWORD)((dir ? SYMLINK_DIR : 0) | SYMLINK_UNPRIVILEGED))) return;
	if (dir)
	{
		// a junction needs no privilege; mklink is the plain way to make one
		int? rc = process::run({ "cmd", "/c", "mklink", "/J", link.treplace("/", "\\"), target.treplace("/", "\\") }, INHERIT_ENV);
		if (try rc && rc == 0) return;
		copy_tree(target, link)!;
		return;
	}
	if (create_hard_link(wl, wt, null)) return;
	file::save(link, file::load_temp(target)!)!;
}

<* True when `p` is a symlink or junction. *>
fn bool is_link(String p) => @pool()
{
	WString? w = wide(p);
	if (catch w) return false;
	Win32_DWORD attrs = win32::getFileAttributesW(w);
	return attrs != NO_FILE && (attrs & REPARSE_POINT) != 0;
}

<* Remove a link made by `relink` without touching what it points to. *>
fn void? remove_link(String link) => @pool()
{
	WString w = wide(link)!;
	Win32_DWORD attrs = win32::getFileAttributesW(w);
	if (attrs == NO_FILE) return SYS_FAILED~;
	if (attrs & DIRECTORY)
	{
		// a junction or a directory symlink goes with RemoveDirectory; a copy needs its contents removed
		if (attrs & REPARSE_POINT)
		{
			if (!win32::removeDirectoryW(w)) return SYS_FAILED~;
			return;
		}
		path::rmtree(path::tnew(link)!) ?? SYS_FAILED~!;
		return;
	}
	if (!win32::deleteFileW(w)) return SYS_FAILED~;
}

fn void? copy_tree(String from, String to) @local
{
	path::mkdir(path::tnew(to)!, true)!;
	foreach (f : path::ls(tmem, path::tnew(from)!)!)
	{
		String name = (String)f;
		String src = string::tformat("%s/%s", from, name);
		String dst = string::tformat("%s/%s", to, name);
		if (file::is_dir(src))
		{
			copy_tree(src, dst)!;
		}
		else
		{
			// one file at a time in temp memory, not the whole tree
			@pool()
			{
				file::save(dst, file::load_temp(src)!)!;
			};
		}
	}
}

const Win32_DWORD LOCK_FAIL_IMMEDIATELY @local = 0x1; // LOCKFILE_FAIL_IMMEDIATELY
const Win32_DWORD LOCK_EXCLUSIVE @local = 0x2; // LOCKFILE_EXCLUSIVE_LOCK

extern fn Win32_BOOL lock_file_ex(
	Win32_HANDLE file,
	Win32_DWORD flags,
	Win32_DWORD reserved,
	Win32_DWORD bytes_low,
	Win32_DWORD bytes_high,
	Win32_OVERLAPPED* overlapped
) @cname("LockFileEx") @local;

<* Lock the first byte of `f`; closing `f` releases it. *>
fn bool lock_byte(File f, Win32_DWORD flags) @local
{
	Win32_OVERLAPPED at;
	return lock_file_ex((Win32_HANDLE)win32::_get_osfhandle(f.fd()), LOCK_EXCLUSIVE | flags, 0, 1, 0, &at) != 0;
}

<* Take the exclusive lock on `f` if no other process holds it. Closing `f` releases it. *>
fn bool try_lock(File f) => lock_byte(f, LOCK_FAIL_IMMEDIATELY);

<* Wait for the exclusive lock on `f`. *>
fn void? lock(File f)
{
	if (!lock_byte(f, 0)) return SYS_FAILED~;
}

<* Keep `f` from programs c3ro starts, so a program left running does not hold the project lock. *>
fn void keep_from_children(File f)
{
	(void)win32::setHandleInformation((Win32_HANDLE)win32::_get_osfhandle(f.fd()), win32::HANDLE_FLAG_INHERIT, 0);
}

extern fn Win32_BOOL move_file_ex(WString from, WString to, Win32_DWORD flags) @cname("MoveFileExW") @local;
const Win32_DWORD MOVE_REPLACE @local = 0x1; // MOVEFILE_REPLACE_EXISTING

<* Move `from` over `to`, which Windows' rename refuses when `to` exists. *>
fn void? replace_file(String from, String to) => @pool()
{
	if (!move_file_ex(wide(from)!, wide(to)!, MOVE_REPLACE)) return SYS_FAILED~;
}
