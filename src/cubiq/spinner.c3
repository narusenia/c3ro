module cubiq;
import std::io, std::thread;

const String[*] FRAMES @private = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" };

<*
 A spinner (REQ-UI-003): one line, plus a dim detail line under it once `set_detail` is called.
 In a TTY a thread redraws it every 80 ms; otherwise nothing is drawn until `finish`, so both
 end with the same text. Do not write to the same stream while it runs, except through
 `Spinner.print`.
*>
struct Spinner
{
	Term* term;
	String indent;
	String text;     // heap
	String detail;   // heap; "" draws no second line
	Style style;     // of the frame
	int lines;       // lines on screen now
	Thread thread;
	Mutex lock;
	bool stopping;
	bool running;
}

fn void Spinner.start(&self, Term* term, String text, String indent = "  ", Style frame_style = {})
{
	*self = { .term = term, .indent = indent, .text = text.copy(mem), .style = frame_style };
	if (!term.tty) return;
	if (catch self.lock.init()) return;
	if (catch self.thread.create(&spin, self)) return;
	self.running = true;
}

fn int spin(void* arg) @private
{
	Spinner* s = arg;
	// only the main thread gets a temp allocator by itself; draw uses @pool
	@pool_init(mem, 4096)
	{
		for (int frame = 0; ; frame++)
		{
			bool stop;
			s.lock.@in_lock()
			{
				stop = s.stopping;
				if (!stop) s.draw(FRAMES[frame % FRAMES.len]);
			};
			if (stop) break;
			thread::sleep_ms(80);
		}
	};
	return 0;
}

fn void Spinner.draw(&self, String frame) @private => @pool()
{
	// shortcut: truncates by bytes, so a line of mostly non-ASCII text may be cut short; fine for c3ro's ASCII labels
	sz room = (sz)self.term.width() - self.indent.len - 3;
	self.clear();
	self.term.print(self.indent);
	self.term.print(frame, self.style);
	self.term.print(" ");
	self.term.print(room > 0 && self.text.len > room ? self.text[:room] : self.text);
	self.lines = 1;
	if (self.detail.len)
	{
		self.term.print("\n");
		self.term.print(self.indent);
		self.term.print("  ");
		self.term.print(room > 0 && self.detail.len > room ? self.detail[:room] : self.detail, style().dim());
		self.lines = 2;
	}
	self.term.flush();
}

<* Erase what the spinner drew; the cursor ends at the start of its first line. *>
fn void Spinner.clear(&self)
{
	for (int i = 1; i < self.lines; i++) self.term.print("\r\e[2K\e[1A");
	self.term.print("\r\e[2K");
	self.lines = 0;
}

<* Show `line` (one line, no escape sequences) under the spinner, e.g. the latest output of a command. *>
fn void Spinner.set_detail(&self, String line)
{
	if (!self.running) return;
	self.lock.@in_lock()
	{
		self.detail.free(mem);
		self.detail = line.copy(mem);
	};
}

<* Print a line above the spinner without corrupting it. *>
fn void Spinner.print(&self, String line, Style s = {})
{
	if (!self.running)
	{
		self.term.print(line, s);
		return;
	}
	self.lock.@in_lock()
	{
		self.clear();
		self.term.print(line, s);
	};
}

<* Stop and clear the spinner. The caller then prints the final line. *>
fn void Spinner.finish(&self)
{
	if (self.running)
	{
		self.lock.@in_lock() { self.stopping = true; };
		(void)self.thread.join();
		self.lock.destroy();
		self.clear();
		self.term.flush();
		self.running = false;
	}
	self.text.free(mem);
	self.text = "";
	self.detail.free(mem);
	self.detail = "";
}
