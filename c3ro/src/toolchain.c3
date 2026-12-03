<* Running c3c (REQ-CLI-002, REQ-OPS-001). *>
module c3ro::toolchain;
import std::io, std::os::process, std::os::env, std::collections::list;

excuse C3C_NOT_FOUND, COMMAND_FAILED;

<* The c3c command: $C3C, else `c3c` from PATH. Temp memory. *>
fn String tc3c() => env::tget_var("C3C") ?? "c3c";

<* Version from `c3c --version` ("C3 Compiler Version:       0.8.6"). Heap result. *>
fn String? version()
{
	char[4096] buf;
	String out = process::run_capture_stdout(&buf, { tc3c(), "--version" }, INHERIT_ENV) ?? C3C_NOT_FOUND~!;
	foreach (line : out.tsplit("\n"))
	{
		if (line.starts_with("C3 Compiler Version:")) return line["C3 Compiler Version:".len ..].trim().copy(mem);
	}
	return C3C_NOT_FOUND~;
}

alias LineFn = fn void(void* ctx, String line);

<* Run `argv` with stderr merged into stdout and call `on_line` for each line. Returns the exit code. *>
fn int? run_lines(String[] argv, LineFn on_line, void* ctx)
{
	Process proc = process::spawn(argv, INHERIT_ENV | STDERR_TO_STDOUT) ?? C3C_NOT_FOUND~!;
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

<* Run `argv` with the terminal (stdin, stdout, stderr) passed through. Returns the exit code. *>
fn int? run_inherit(String[] argv)
{
	Process proc = process::spawn(argv, INHERIT_ENV | INHERIT_STDIO)!;
	defer proc.destroy();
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
	Process proc = process::spawn(argv, INHERIT_ENV | STDERR_TO_STDOUT) ?? COMMAND_FAILED~!;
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
