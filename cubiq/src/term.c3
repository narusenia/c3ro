module cubiq;
import std::io, std::os::env, cubiq::sys;

<* An output stream with the color level detected for it. *>
struct Term
{
	File* file;
	ColorLevel level;
	bool tty;
}

fn Term out() => for_file(io::stdout());
fn Term err() => for_file(io::stderr());

fn Term for_file(File* f) => @pool()
{
	// a console that cannot take escape sequences is treated like a pipe
	bool tty = sys::is_tty(f) && sys::enable_vt(f);
	return {
		.file = f,
		.tty = tty,
		.level = detect_level(
			tty,
			env::tget_var("NO_COLOR") ?? "",
			@ok(env::tget_var("FORCE_COLOR")),
			env::tget_var("FORCE_COLOR") ?? "",
			env::tget_var("TERM") ?? "",
			env::tget_var("COLORTERM") ?? ""
		),
	};
}

<*
 Color level from the environment. NO_COLOR (non-empty) wins over FORCE_COLOR: it is the user's
 own preference. FORCE_COLOR "0"/"false" disables color, "1"/"2"/"3" pick a level, anything else
 enables color even without a TTY.
*>
fn ColorLevel detect_level(bool tty, String no_color, bool force_set, String force, String term, String colorterm)
{
	if (no_color.len > 0) return NONE;
	if (force_set)
	{
		switch (force)
		{
			case "0":
			case "false": return NONE;
			case "1": return BASIC;
			case "2": return ANSI256;
			case "3": return TRUECOLOR;
		}
	}
	else if (!tty || term == "dumb")
	{
		return NONE;
	}
	if (colorterm == "truecolor" || colorterm == "24bit") return TRUECOLOR;
	if (term.contains("256color")) return ANSI256;
	return BASIC;
}

fn void Term.print(&self, String text, Style s = { }) => @pool()
{
	(void)self.file.write(s.tpaint(text, self.level));
}

fn void Term.flush(&self)
{
	(void)self.file.flush();
}

<* Terminal columns: the terminal size, else COLUMNS, else 80. Read on every call (REQ-UI-002). *>
fn int Term.width(&self) => @pool()
{
	int w = self.tty ? sys::width(self.file) : 0;
	if (w > 0) return w;
	return env::tget_var("COLUMNS").to_int() ?? 80;
}
