module cubiq;
import std::io, std::collections::list, cubiq::sys;

excuse PROMPT_CANCELLED, PROMPT_NO_TTY;

enum Key @private
{
	TEXT,
	ENTER,
	BACKSPACE,
	UP,
	DOWN,
	CANCEL,
	OTHER,
}

<* The next key on stdin; `c` holds the byte for TEXT. Ctrl-C, Ctrl-D, Esc and the end of input cancel. *>
fn Key read_key(char* c) @private
{
	int b = sys::read_byte();
	switch (b)
	{
		case -1:
		case 3:
		case 4: return CANCEL;
		case '\r':
		case '\n': return ENTER;
		case 8:
		case 127: return BACKSPACE;
		case 0x1b:
			// Esc alone cancels at once; an arrow key's sequence follows right after it
			if (!sys::byte_ready(50) || sys::read_byte() != '[') return CANCEL;
			switch (sys::read_byte())
			{
				case 'A': return UP;
				case 'B': return DOWN;
				default: return OTHER;
			}
		default:
			if (b < 0x20) return OTHER;
			*c = (char)b;
			return TEXT;
	}
}

<*
 Prompts (REQ-UI-005) read keys from stdin in raw mode and draw on this stream. Both must be a
 terminal, else PROMPT_NO_TTY. Ctrl-C cancels with PROMPT_CANCELLED. The terminal mode is restored
 in every case.
*>
macro void? Term.@raw(&self; @body)
{
	if (!self.tty || !sys::is_tty(io::stdin())) return PROMPT_NO_TTY~;
	sys::Saved saved;
	if (!sys::raw_mode(&saved)) return PROMPT_NO_TTY~;
	defer sys::restore(&saved);
	@body();
}

<* The line a prompt ends with: `✓ question · answer`, or `✗ question` when cancelled. *>
fn void Term.answered(&self, String question, String answer, bool ok)
{
	self.print("\r\e[2K  ");
	self.print(ok ? "✓" : "✗", style().fg(ok ? GREEN : RED));
	self.print("  ");
	self.print(question, style().bold());
	if (ok)
	{
		self.print(" · ", style().dim());
		self.print(answer, style().fg(CYAN));
	}
	self.print("\n");
}

<* Ask for a line of text. Enter on an empty line takes `initial`, shown dimmed. *>
fn String? Term.text(&self, String question, String initial = "", Allocator alloc = mem)
{
	DString value;
	value.init(mem);
	defer value.free();
	bool ok;
	self.@raw()
	{
		for (bool done = false; !done;)
		{
			self.print("\r\e[2K  ");
			self.print("?", style().fg(CYAN));
			self.print("  ");
			self.print(question, style().bold());
			self.print(" › ", style().dim());
			if (value.len())
			{
				self.print(value.str_view());
			}
			else
			{
				self.print(initial, style().dim());
				if (initial.len) self.print(string::tformat("\e[%dD", display_width(initial)));
			}
			self.flush();
			char c;
			switch (read_key(&c))
			{
				case TEXT: value.append_char(c);
				case BACKSPACE:
					// drop the last code point, with its continuation bytes
					while (value.len() && (value.str_view()[^1] & 0xc0) == 0x80) value.chop(value.len() - 1);
					if (value.len()) value.chop(value.len() - 1);
				case ENTER:
					ok = true;
					done = true;
				case CANCEL: done = true;
				default: break;
			}
		}
	}!;
	String answer = value.len() ? value.str_view() : initial;
	self.answered(question, answer, ok);
	if (!ok) return PROMPT_CANCELLED~;
	return answer.copy(alloc);
}

<* Ask yes or no: y, n, or Enter for `initial`. *>
fn bool? Term.confirm(&self, String question, bool initial = true)
{
	bool answer = initial;
	bool ok;
	self.@raw()
	{
		self.print("\r\e[2K  ");
		self.print("?", style().fg(CYAN));
		self.print("  ");
		self.print(question, style().bold());
		self.print(initial ? " (Y/n) " : " (y/N) ", style().dim());
		self.flush();
		for (bool done = false; !done;)
		{
			char c;
			switch (read_key(&c))
			{
				case TEXT:
					if (c == 'y' || c == 'Y' || c == 'n' || c == 'N')
					{
						answer = c == 'y' || c == 'Y';
						ok = done = true;
					}
				case ENTER: ok = done = true;
				case CANCEL: done = true;
				default: break;
			}
		}
	}!;
	self.answered(question, answer ? "yes" : "no", ok);
	if (!ok) return PROMPT_CANCELLED~;
	return answer;
}

<* Pick one of `choices` with the arrow keys or j/k, then Enter. Returns its index. *>
fn sz? Term.select(&self, String question, String[] choices, sz initial = 0)
{
	sz at = initial < choices.len ? initial : 0;
	bool ok;
	self.@raw()
	{
		self.print("\e[?25l");
		defer self.print("\e[?25h");
		for (bool done = false; !done;)
		{
			self.print("\r\e[2K  ");
			self.print("?", style().fg(CYAN));
			self.print("  ");
			self.print(question, style().bold());
			self.print(" ›", style().dim());
			foreach (i, choice : choices)
			{
				self.print("\n\r\e[2K");
				if (i == at)
				{
					self.print("  ❯  ", style().fg(CYAN));
					self.print(choice, style().fg(CYAN));
				}
				else
				{
					self.print("     ");
					self.print(choice);
				}
			}
			self.flush();
			char c;
			Key k = read_key(&c);
			if (k == TEXT && c == 'k') k = UP;
			if (k == TEXT && c == 'j') k = DOWN;
			switch (k)
			{
				case UP: at = at > 0 ? at - 1 : choices.len - 1;
				case DOWN: at = at + 1 < choices.len ? at + 1 : 0;
				case ENTER: ok = done = true;
				case CANCEL: done = true;
				default: break;
			}
			// back to the question line, clearing the choices
			for (sz i = 0; i < choices.len; i++) self.print("\r\e[2K\e[1A");
		}
	}!;
	self.answered(question, choices[at], ok);
	if (!ok) return PROMPT_CANCELLED~;
	return at;
}
