module cubiq;
import std::math, std::collections::list;

<*
 A framed block with an optional title (REQ-UI-004); each paragraph is wrapped to the terminal width.

   ╭─ title ──────╮
   │ text         │
   ╰──────────────╯
*>
fn void Term.box(&self, String title, String[] paragraphs, Style border = {}, String indent = "  ") => @pool()
{
	int room = math::max(self.width() - display_width(indent) - 4, 10);
	title = truncate(title, room - 2);
	List{String} lines;
	lines.tinit();
	foreach (p : paragraphs) lines.push_all(twrap(p, room));
	int inner = title.len ? display_width(title) + 2 : 0;
	foreach (l : lines) inner = math::max(inner, display_width(l));
	DString top = dstring::temp();
	top.append("╭─");
	if (title.len)
	{
		top.append(" ");
		top.append(title);
		top.append(" ");
	}
	for (int i = title.len ? display_width(title) + 3 : 1; i < inner + 2; i++) top.append("─");
	top.append("╮\n");
	self.print(indent);
	self.print(top.str_view(), border);
	foreach (l : lines)
	{
		self.print(indent);
		self.print("│ ", border);
		self.print(l);
		self.print(string::tformat("%*s", inner - display_width(l), ""));
		self.print(" │\n", border);
	}
	DString bottom = dstring::temp();
	bottom.append("╰");
	for (int i = 0; i < inner + 2; i++) bottom.append("─");
	bottom.append("╯\n");
	self.print(indent);
	self.print(bottom.str_view(), border);
}
