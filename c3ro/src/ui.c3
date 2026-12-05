<* c3ro's look on top of cubiq (REQ-UI-006). Status goes to stderr so program output stays clean. *>
module c3ro::ui;
import std::io, std::io::file, std::math, cubiq, c3ro::diag;

enum Verbosity
{
	QUIET,
	NORMAL,
	VERBOSE,
}

struct Ui
{
	Term term;
	Verbosity verbosity;
}

const String VERSION = "0.6.0";

fn Ui new(Verbosity v) => { .term = cubiq::err(), .verbosity = v };

fn Style dim() => cubiq::style().dim();
fn Style green() => cubiq::style().fg(cubiq::GREEN);
fn Style red() => cubiq::style().fg(cubiq::RED);
fn Style cyan() => cubiq::style().fg(cubiq::CYAN);
fn Style yellow() => cubiq::style().fg(cubiq::YELLOW);
fn Style bold() => cubiq::style().bold();

fn bool Ui.normal(&self) => self.verbosity != QUIET;

<* `  C3RO v0.1.0  build • O0` *>
fn void Ui.header(&self, String command, String detail)
{
	if (!self.normal()) return;
	self.term.print("\n  ");
	self.term.print("C3RO", cubiq::style().bold().fg(cubiq::GREEN));
	self.term.print(string::tformat(" v%s  ", VERSION));
	self.term.print(string::tformat("%s • %s", command, detail), dim());
	self.term.print("\n\n");
}

<* `  ➜  Compiling   hello (O0)` *>
fn void Ui.step(&self, String verb, String name, String detail = "")
{
	if (!self.normal()) return;
	self.term.print("  ➜  ", green());
	self.term.print(string::tformat("%-11s ", verb));
	self.term.print(name, bold());
	if (detail.len) self.term.print(string::tformat(" %s", detail), dim());
	self.term.print("\n");
}

<* `  ready in 2.41s` *>
fn void Ui.ready(&self, double secs)
{
	if (!self.normal()) return;
	self.term.print("\n  ready in ", green());
	self.term.print(string::tformat("%.2fs\n", secs), cubiq::style().bold().fg(cubiq::GREEN));
}

<* `  ➜  output: build/hello` *>
fn void Ui.output(&self, String label, String value)
{
	if (!self.normal()) return;
	self.term.print(string::tformat("  ➜  %s: ", label), dim());
	self.term.print(value, cyan());
	self.term.print("\n");
}

<* `  ➜  failed in 0.31s`; shown at every verbosity. *>
fn void Ui.failed(&self, double secs)
{
	self.term.print("\n  ➜  ", red());
	self.term.print(string::tformat("failed in %.2fs\n", secs), red());
}

fn void Ui.ok(&self, String text)
{
	if (!self.normal()) return;
	self.term.print("  ✓  ", green());
	self.term.print(text);
	self.term.print("\n");
}

<* `  ✓  name        detail` *>
fn void Ui.task_ok(&self, String name, String detail)
{
	if (!self.normal()) return;
	self.term.print("  ✓  ", green());
	self.term.print(string::tformat("%-11s ", name));
	self.term.print(detail, dim());
	self.term.print("\n");
}

fn void Ui.task_failed(&self, String name)
{
	self.term.print("  ✗  ", red());
	self.term.print(name);
	self.term.print("\n");
}

fn void Ui.warn(&self, String text)
{
	self.term.print("  ", yellow());
	self.badge("WARN", cubiq::YELLOW);
	self.term.print(string::tformat(" %s\n", text));
}

fn void Ui.error(&self, String text)
{
	self.term.print("\n  ");
	self.badge("ERROR", cubiq::RED);
	self.term.print(string::tformat(" %s\n", text));
}

fn void Ui.hint(&self, String text)
{
	self.term.print(string::tformat("  ➜  %s\n", text), dim());
}

<* ` ERROR ` with a colored background, or `[ERROR]` without color (REQ-UI-004). *>
fn void Ui.badge(&self, String label, Color c)
{
	if (self.term.level == NONE)
	{
		self.term.print(string::tformat("[%s]", label));
		return;
	}
	self.term.print(string::tformat(" %s ", label), cubiq::style().bold().fg(cubiq::BLACK).bg(c));
}

fn void Ui.command(&self, String[] argv)
{
	if (self.verbosity != VERBOSE) return;
	self.term.print(string::tformat("  $ %s\n", string::tjoin(argv, " ")), dim());
}

<* A line of other programs' output. Blank lines are dropped; colors are removed when ours are off. *>
fn void Ui.raw(&self, String line)
{
	if (line.trim().len == 0) return;
	self.term.print(self.term.level == NONE ? strip_ansi(line) : line);
	self.term.print("\n");
}

<* Draw a c3c diagnostic with a source excerpt (REQ-CLI-003). `root` shortens the path. *>
fn void Ui.diag(&self, Diag* d, String root) => @pool()
{
	// c3c may print backslashes on Windows; a sibling such as /r/app_lib is not inside /r/app
	String shown = env::WIN32 ? d.path.treplace("\\", "/") : d.path;
	if (shown.starts_with(root.tconcat("/")) && shown.len > root.len + 1) shown = shown[root.len + 1..];
	self.term.print("\n  ");
	switch (d.severity)
	{
		case ERROR: self.badge("ERROR", cubiq::RED);
		case WARNING: self.badge("WARN", cubiq::YELLOW);
		case NOTE: self.badge("NOTE", cubiq::BLUE);
	}
	self.term.print(" ");
	self.term.print(string::tformat("%s:%d:%d", shown, d.line, d.col), cyan());
	self.term.print(string::tformat("\n  %s\n", d.message));
	char[]? data = file::load_temp(d.path);
	if (catch data) return;
	String[] lines = ((String)data).tsplit("\n");
	if (d.line < 1 || d.line > lines.len) return;
	self.term.print("\n");
	int first = d.line > 1 ? d.line - 1 : 1;
	int last = d.line < lines.len ? d.line + 1 : d.line;
	int digits = string::tformat("%d", last).len;
	for (int n = first; n <= last; n++)
	{
		self.term.print(string::tformat("    %*d │ ", digits, n), dim());
		self.term.print(expand_tabs(lines[n - 1]));
		self.term.print("\n");
		if (n == d.line)
		{
			self.term.print(string::tformat("    %*s │ ", digits, ""), dim());
			int pad = d.col > 1 ? expand_tabs(lines[n - 1][:math::min((sz)d.col - 1, lines[n - 1].len)]).len : 0;
			self.term.print(string::tformat("%*s", pad, ""));
			DString carets = dstring::temp();
			for (int i = 0; i < d.width; i++) carets.append("^");
			carets.append("\n");
			self.term.print(carets.str_view(), red());
		}
	}
}

<* Tabs as four spaces, like c3c's own excerpt. Temp memory. *>
fn String expand_tabs(String s) => s.treplace("\t", "    ");

<* `s` without CSI escape sequences (`ESC [ ... letter`). Temp memory. *>
fn String strip_ansi(String s)
{
	if (!s.contains("\e")) return s;
	DString out = dstring::temp();
	for (sz i = 0; i < s.len; i++)
	{
		if (s[i] == '\e' && i + 1 < s.len && s[i + 1] == '[')
		{
			i += 2;
			while (i < s.len && !s[i].is_alpha()) i++;
			continue;
		}
		out.append_char(s[i]);
	}
	return out.str_view();
}
