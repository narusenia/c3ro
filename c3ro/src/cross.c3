<* Cross builds (REQ-CLI-005, ADR-0011). *>
module c3ro;
import std::io, std::io::file, std::io::path;
import c3ro::project, c3ro::manifest, c3ro::recipe;

<*
 The C compiler for building `target` on this host: the command c3ro.json's "cc" sets for it, else
 `cc -arch <arch>` between macOS targets, else `<arch>-linux-gnu-gcc` between Linux targets (none on
 Windows, ADR-0014). It is written into the wrapper script `.c3ro/cc/<target>` (`<target>.cmd` on Windows),
 whose path c3c (`--cc`) and recipes (`c3ro.cc`) take. "" for the host, or when no compiler is known: c3c then links on its own. Temp memory.
*>
fn String? tcross_cc(Project* p, Manifest* m, String target)
{
	if (!target.len || target == recipe::ttarget()) return "";
	String command;
	if (try c = m.cc_for(target))
	{
		command = c;
	}
	else
	{
		sz dash = target.index_of("-") ?? target.len;
		String os = target[:dash];
		String arch = dash < target.len ? target[dash + 1..] : "";
		if (os == "macos" && env::DARWIN)
		{
			command = string::tformat("cc -arch %s", arch == "aarch64" ? "arm64" : arch == "x64" ? "x86_64" : arch);
		}
		else if (os == "linux" && env::LINUX)
		{
			command = string::tformat("%s-linux-gnu-gcc", arch == "x64" ? "x86_64" : arch);
		}
		else
		{
			return "";
		}
	}
	String wrapper = string::tformat("%s/.c3ro/cc/%s%s", p.root, target, env::WIN32 ? ".cmd" : "");
	path::mkdir(path::tnew(wrapper.path_tdirname()!)!, true)!;
	if (env::WIN32)
	{
		file::save(wrapper, string::tformat("@echo off\r\n%s %%*\r\n", command))!;
		return wrapper;
	}
	file::save(wrapper, string::tformat("#!/bin/sh\nexec %s \"$@\"\n", command))!;
	file::chmod(wrapper, (FilePermission)0o755)!;
	return wrapper;
}
