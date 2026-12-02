module cubiq;
import std::io, std::thread;

const String[*] FRAMES @private = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" };

<*
 A one-line spinner (REQ-UI-003). In a TTY a thread redraws it every 80 ms; otherwise nothing
 is drawn until `finish`, so both end with the same text. Do not write to the same stream
 while it runs, except through `Spinner.print`.
*>
struct Spinner
{
	Term* term;
	String indent;
	String text;     // heap
	Style style;     // of the frame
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
	for (int frame = 0; ; frame++)
	{
		bool stop;
		s.lock.@in_lock()
		{
			stop = s.stopping;
			if (!stop) s.draw(FRAMES[frame % FRAMES.len]);
		};
		if (stop) return 0;
		thread::sleep_ms(80);
	}
}

fn void Spinner.draw(&self, String frame) @private => @pool()
{
	// shortcut: truncates by bytes, so a line of mostly non-ASCII text may be cut short; fine for c3ro's ASCII labels
	sz room = (sz)self.term.width() - self.indent.len - 3;
	String text = room > 0 && self.text.len > room ? self.text[:room] : self.text;
	self.term.print("\r\e[2K");
	self.term.print(self.indent);
	self.term.print(frame, self.style);
	self.term.print(" ");
	self.term.print(text);
	self.term.flush();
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
		self.term.print("\r\e[2K");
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
		self.term.print("\r\e[2K");
		self.term.flush();
		self.running = false;
	}
	self.text.free(mem);
	self.text = "";
}
