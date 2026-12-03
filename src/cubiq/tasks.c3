module cubiq;
import std::io, std::thread, std::collections::list;

const String[*] FRAMES @private = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" };

struct TaskLine @private
{
	String text;   // heap
	String detail; // heap; shown dim after the text
	String mark;   // heap; "" while running, else shown instead of the frame
	Style mark_style;
}

<*
 Multi-line progress (REQ-UI-003): one line per task, each with a spinner frame until `done`.
 In a TTY a thread redraws them every 80 ms; otherwise nothing is drawn, so both end with the
 same text once the caller prints the final lines after `finish`. The methods may be called from
 several threads. Do not write to the same stream while it runs, except through `Tasks.print`.
*>
struct Tasks
{
	Term* term;
	String indent;
	Style style;     // of the frames
	List{TaskLine} lines;
	Thread thread;
	Mutex lock;
	bool stopping;
	bool running;    // the redraw thread is on
	int drawn;       // lines on screen now
}

fn void Tasks.start(&self, Term* term, String[] texts, String indent = "  ", Style frame_style = {})
{
	*self = { .term = term, .indent = indent, .style = frame_style };
	self.lines.init(mem);
	foreach (t : texts) self.lines.push({ .text = t.copy(mem) });
	if (catch self.lock.init()) return;
	if (!term.tty) return;
	if (catch self.thread.create(&redraw, self)) return;
	self.running = true;
}

fn int redraw(void* arg) @private
{
	Tasks* t = arg;
	// only the main thread gets a temp allocator by itself; draw uses @pool
	@pool_init(mem, 4096)
	{
		for (int frame = 0; ; frame++)
		{
			bool stop;
			t.lock.@in_lock()
			{
				stop = t.stopping;
				if (!stop) t.draw(FRAMES[frame % FRAMES.len]);
			};
			if (stop) break;
			thread::sleep_ms(80);
		}
	};
	return 0;
}

fn void Tasks.draw(&self, String frame) => @pool()
{
	// shortcut: truncates by bytes, so a line of mostly non-ASCII text may be cut short; fine for c3ro's ASCII labels
	sz room = (sz)self.term.width() - self.indent.len - 3;
	self.clear();
	foreach (i, l : self.lines)
	{
		if (i > 0) self.term.print("\n");
		self.term.print(self.indent);
		if (l.mark.len)
		{
			self.term.print(l.mark, l.mark_style);
		}
		else
		{
			self.term.print(frame, self.style);
		}
		self.term.print(" ");
		String text = room > 0 && l.text.len > room ? l.text[:room] : l.text;
		self.term.print(text);
		sz left = room - text.len - 2;
		if (l.detail.len && left > 0)
		{
			self.term.print("  ");
			self.term.print(l.detail.len > left ? l.detail[:left] : l.detail, style().dim());
		}
	}
	self.drawn = (int)self.lines.len();
	self.term.flush();
}

<* Erase what was drawn; the cursor ends at the start of the first line. *>
fn void Tasks.clear(&self)
{
	for (int i = 1; i < self.drawn; i++) self.term.print("\r\e[2K\e[1A");
	self.term.print("\r\e[2K");
	self.drawn = 0;
}

<* Show `line` (one line, no escape sequences) after task `i`'s text, e.g. the latest output of a command. *>
fn void Tasks.set_detail(&self, sz i, String line)
{
	if (!self.running) return;
	self.lock.@in_lock()
	{
		self.lines[i].detail.free(mem);
		self.lines[i].detail = line.copy(mem);
	};
}

<* Task `i` ended: show `mark` (such as ✓) instead of its frame, and drop its detail. *>
fn void Tasks.done(&self, sz i, String mark, Style s = {})
{
	if (!self.running) return;
	self.lock.@in_lock()
	{
		TaskLine* l = &self.lines[i];
		l.mark.free(mem);
		l.mark = mark.copy(mem);
		l.mark_style = s;
		l.detail.free(mem);
		l.detail = {};
	};
}

<* Print a line above the tasks without corrupting them. *>
fn void Tasks.print(&self, String line, Style s = {})
{
	self.lock.@in_lock()
	{
		if (self.running) self.clear();
		self.term.print(line, s);
	};
}

<* Stop and clear the tasks. The caller then prints the final lines. *>
fn void Tasks.finish(&self)
{
	if (self.running)
	{
		self.lock.@in_lock() { self.stopping = true; };
		(void)self.thread.join();
		self.clear();
		self.term.flush();
		self.running = false;
	}
	(void)self.lock.destroy();
	foreach (&l : self.lines)
	{
		l.text.free(mem);
		l.detail.free(mem);
		l.mark.free(mem);
	}
	self.lines.free();
}
