module cubiq;

<* A one-line spinner (REQ-UI-003): `Tasks` with a single task. *>
struct Spinner
{
	Tasks tasks;
}

fn void Spinner.start(
	&self,
	Term* term,
	String text,
	String indent = "  ",
	Style frame_style = { }
) => self.tasks.start(term, { text }, indent, frame_style);

<* Show `line` (one line, no escape sequences) after the text, e.g. the latest output of a command. *>
fn void Spinner.set_detail(&self, String line) => self.tasks.set_detail(0, line);

<* Print a line above the spinner without corrupting it. *>
fn void Spinner.print(&self, String line, Style s = { }) => self.tasks.print(line, s);

<* Stop and clear the spinner. The caller then prints the final line. *>
fn void Spinner.finish(&self) => self.tasks.finish();
