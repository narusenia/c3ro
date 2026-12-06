<* Running c3c (REQ-CLI-002, REQ-OPS-001). *>
module c3ro::toolchain;
import std::io, std::io::file, std::os::process, std::os::env, std::collections::list, c3ro::ui;

excuse C3C_NOT_FOUND, COMMAND_FAILED;

<* Where `-v` shows the commands run for dependencies and recipes (`main` sets it); null shows nothing. *>
Ui* command_ui;

<* Show `argv` with `-v`, as c3ro does for c3c. *>
fn void show(String[] argv)
{
	if (command_ui) command_ui.command(argv);
}

<* The c3c command: $C3C, else `c3c` from PATH. Temp memory. *>
fn String tc3c() => env::tget_var("C3C") ?? "c3c";

<*
 `argv` ready to start. On Windows a bare command is looked up in PATH with PATHEXT, as a shell would:
 CreateProcess finds only `.exe`, while tools such as mise's shims are `.cmd` scripts, which run through
 `cmd /c` (ADR-0014). Elsewhere `argv` as is. Temp memory.
*>
fn String[] targv(String[] argv)
{
	$if env::WIN32:
		if (!argv.len) return argv;
		String cmd = argv[0];
		String low = cmd.to_lower_tcopy();
		if (low.ends_with(".cmd") || low.ends_with(".bat"))
		{
			// a script named with its path or extension (C3C, the cross compiler wrappers) runs through cmd too
			List{String} out;
			out.tinit();
			out.push_all({ "cmd", "/c", cmd.treplace("/", "\\") });
			out.push_all(argv[1..]);
			return out.array_view();
		}
		if (cmd.contains("/") || cmd.contains("\\") || cmd.contains(".")) return argv;
		String exts = env::tget_var("PATHEXT") ?? ".COM;.EXE;.BAT;.CMD";
		foreach (entry : (env::tget_var("PATH") ?? "").tsplit(";"))
		{
			// PATH entries may be quoted ("C:\Program Files\x") or end in a backslash
			String dir = entry.trim("\"").trim_right("\\");
			if (!dir.len) continue;
			foreach (ext : exts.tsplit(";"))
			{
				String found = string::tformat("%s\\%s%s", dir, cmd, ext.to_lower_tcopy());
				if (!file::is_file(found)) continue;
				List{String} out;
				out.tinit();
				if (ext.to_lower_tcopy() == ".cmd" || ext.to_lower_tcopy() == ".bat") out.push_all({ "cmd", "/c" });
				out.push(found);
				out.push_all(argv[1..]);
				return out.array_view();
			}
		}
		return argv;
	$else
		return argv;
	$endif
}

<* Version from `c3c --version` ("C3 Compiler Version:       0.8.6"). Heap result. *>
fn String? version()
{
	char[4096] buf;
	String out = process::run_capture_stdout(&buf, targv({ tc3c(), "--version" }), INHERIT_ENV) ?? C3C_NOT_FOUND~!;
	foreach (line : out.tsplit("\n"))
	{
		if (line.starts_with("C3 Compiler Version:")) return line["C3 Compiler Version:".len..].trim().copy(mem);
	}
	return C3C_NOT_FOUND~;
}

<* c3c's name of the host target: "macos-aarch64", "linux-x64", "windows-x64". Temp memory. *>
fn String thost()
{
	String os = env::DARWIN ? "macos" : env::LINUX ? "linux" : env::WIN32 ? "windows" : "unknown";
	String arch = env::AARCH64 ? "aarch64" : env::X86_64 ? "x64" : "unknown";
	return string::tformat("%s-%s", os, arch);
}

<* c3c's name for an LLVM triple ("x86_64-unknown-linux-gnu" is "linux-x64"), or "" when it has none. Temp memory. *>
fn String ttriple_target(String triple)
{
	String arch = triple[:triple.index_of("-") ?? triple.len];
	switch (arch)
	{
		case "x86_64":
		case "amd64":
			arch = "x64";
		case "aarch64":
		case "arm64":
			arch = "aarch64";
		default:
			return "";
	}
	String os = triple.contains("darwin") || triple.contains("apple") ? "macos"
		: triple.contains("linux") ? "linux"
		: triple.contains("windows") || triple.contains("mingw") ? "windows"
		: "";
	return os.len ? string::tformat("%s-%s", os, arch) : "";
}

bool host_checked @local;
String host_arg @local;

<*
 The host target when c3c's default target is another one, else "". A c3c binary for linux-aarch64 can
 default to linux-x64; c3ro then passes `--target <host>`, as recipes build for the host. Call it first
 from one thread (check_c3c, sync_all): the answer is kept without a lock.
*>
fn String host_target_arg()
{
	if (host_checked) return host_arg;
	host_checked = true;
	@pool()
	{
		char[4096] buf;
		String? out = process::run_capture_stdout(&buf, targv({ tc3c(), "--version" }), INHERIT_ENV);
		if (catch out) return "";
		foreach (line : out.tsplit("\n"))
		{
			if (!line.starts_with("LLVM default target:")) continue;
			String def = ttriple_target(line["LLVM default target:".len..].trim());
			String host = thost();
			if (def.len && def != host && !host.contains("unknown")) host_arg = host.copy(mem);
		}
	};
	return host_arg;
}

alias LineFn = fn void(void* ctx, String line);

<* Run `argv` with stderr merged into stdout and call `on_line` for each line. Returns the exit code. *>
fn int? run_lines(String[] argv, LineFn on_line, void* ctx)
{
	Process proc = process::spawn(targv(argv), INHERIT_ENV | STDERR_TO_STDOUT) ?? C3C_NOT_FOUND~!;
	defer proc.destroy();
	File out = proc.stdout();
	while (true)
	{
		bool done;
		@pool()
		{
			String? line = io::treadline(&out);
			if (catch line)
			{
				done = true;
			}
			else
			{
				on_line(ctx, line.trim_right("\r"));
			}
		};
		if (done) break;
	}
	return proc.join()!;
}

alias StartedFn = fn void(void* ctx);

<*
 Run `argv` with the terminal (stdin, stdout, stderr) passed through, calling `started` once it runs.
 Returns the exit code.
*>
fn int? run_inherit(String[] argv, StartedFn started = null, void* ctx = null)
{
	Process proc = process::spawn(targv(argv), INHERIT_ENV | INHERIT_STDIO)!;
	defer proc.destroy();
	if (started) started(ctx);
	return proc.join()!;
}

fn void append_line(void* ctx, String line) @local
{
	DString* out = ctx;
	out.append(line);
	out.append("\n");
}

<* Run `argv` (stderr merged) and collect its output. Returns the exit code; COMMAND_FAILED when it cannot start. *>
fn int? run_capture(String[] argv, DString* out)
{
	Process proc = process::spawn(targv(argv), INHERIT_ENV | STDERR_TO_STDOUT) ?? COMMAND_FAILED~!;
	defer proc.destroy();
	File f = proc.stdout();
	while (true)
	{
		bool done;
		@pool()
		{
			String? line = io::treadline(&f);
			if (catch line) done = true;
			if (try line) append_line(out, line);
		};
		if (done) break;
	}
	return proc.join()!;
}
