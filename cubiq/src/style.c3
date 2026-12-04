module cubiq;
import std::io;

bitstruct Attrs : char
{
	bool bold;
	bool dim;
	bool italic;
	bool underline;
	bool inverse;
}

<* Text style. The zero value is plain text. Build with `cubiq::style().bold().fg(cubiq::GREEN)`. *>
struct Style
{
	Color foreground;
	Color background;
	Attrs attrs;
}

fn Style style() => { };
fn Style Style.fg(self, Color c)
{
	self.foreground = c;
	return self;
}
fn Style Style.bg(self, Color c)
{
	self.background = c;
	return self;
}
fn Style Style.bold(self)
{
	self.attrs.bold = true;
	return self;
}
fn Style Style.dim(self)
{
	self.attrs.dim = true;
	return self;
}
fn Style Style.italic(self)
{
	self.attrs.italic = true;
	return self;
}
fn Style Style.underline(self)
{
	self.attrs.underline = true;
	return self;
}
fn Style Style.inverse(self)
{
	self.attrs.inverse = true;
	return self;
}

<* Append `text` with the style's SGR escape sequences, reduced to `level`. NONE appends `text` unchanged. *>
fn void Style.render(self, DString* out, String text, ColorLevel level)
{
	Color fg = self.foreground.reduce(level);
	Color bg = self.background.reduce(level);
	bool plain = level == NONE || ((char)self.attrs == 0 && fg.kind == DEFAULT && bg.kind == DEFAULT);
	if (plain)
	{
		out.append(text);
		return;
	}
	out.append("\e[");
	bool first = true;
	if (self.attrs.bold) sgr(out, &first, "1");
	if (self.attrs.dim) sgr(out, &first, "2");
	if (self.attrs.italic) sgr(out, &first, "3");
	if (self.attrs.underline) sgr(out, &first, "4");
	if (self.attrs.inverse) sgr(out, &first, "7");
	color_sgr(out, &first, fg, 30);
	color_sgr(out, &first, bg, 40);
	out.append("m");
	out.append(text);
	out.append("\e[0m");
}

<* `text` rendered into temp memory. *>
fn String Style.tpaint(self, String text, ColorLevel level)
{
	DString out = dstring::temp();
	self.render(&out, text, level);
	return out.str_view();
}

fn void sgr(DString* out, bool* first, String code) @private
{
	if (!*first) out.append(";");
	*first = false;
	out.append(code);
}

<* `base` is 30 for foreground, 40 for background. *>
fn void color_sgr(DString* out, bool* first, Color c, int base) @private
{
	switch (c.kind)
	{
		case DEFAULT:
			return;
		case BASIC:
			int code = c.index < 8 ? base + c.index : base + 60 + c.index - 8;
			sgr(out, first, string::tformat("%d", code));
		case INDEXED:
			sgr(out, first, string::tformat("%d;5;%d", base + 8, c.index));
		case RGB:
			sgr(out, first, string::tformat("%d;2;%d;%d;%d", base + 8, c.r, c.g, c.b));
	}
}
