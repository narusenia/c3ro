module cubiq;
import std::collections::list;

<* Terminal columns of a code point: 0 for controls and combining marks, 2 for East Asian wide and fullwidth, else 1. *>
fn int rune_width(uint cp)
{
	if (cp < 0x20 || (cp >= 0x7f && cp < 0xa0)) return 0;
	if ((cp >= 0x300 && cp <= 0x36f) || (cp >= 0x200b && cp <= 0x200f) || (cp >= 0xfe00 && cp <= 0xfe0f)) return 0;
	if ((cp >= 0x1100 && cp <= 0x115f) || (cp >= 0x2e80 && cp <= 0x303e) || (cp >= 0x3041 && cp <= 0x33ff)
		|| (cp >= 0x3400 && cp <= 0x4dbf)
		|| (cp >= 0x4e00 && cp <= 0x9fff)
		|| (cp >= 0xa000 && cp <= 0xa4cf)
		|| (cp >= 0xac00 && cp <= 0xd7a3)
		|| (cp >= 0xf900 && cp <= 0xfaff)
		|| (cp >= 0xfe30 && cp <= 0xfe4f)
		|| (cp >= 0xff00 && cp <= 0xff60)
		|| (cp >= 0xffe0 && cp <= 0xffe6)
		|| (cp >= 0x1f300 && cp <= 0x1f64f)
		|| (cp >= 0x1f900 && cp <= 0x1f9ff)
		|| (cp >= 0x20000 && cp <= 0x3fffd)) return 2;
	return 1;
}

<* The code point starting at `s[i]` and its length in bytes; invalid UTF-8 counts as one byte '?'. *>
fn uint decode(String s, sz i, sz* len) @private
{
	char c = s[i];
	uint cp;
	sz n;
	switch
	{
		case c < 0x80: cp = c; n = 1;
		case (c & 0xe0) == 0xc0: cp = c & 0x1f; n = 2;
		case (c & 0xf0) == 0xe0: cp = c & 0x0f; n = 3;
		case (c & 0xf8) == 0xf0: cp = c & 0x07; n = 4;
		default: *len = 1; return '?';
	}
	if (i + n > s.len)
	{
		*len = 1;
		return '?';
	}
	for (sz k = 1; k < n; k++) cp = (cp << 6) | (uint)(s[i + k] & 0x3f);
	*len = n;
	return cp;
}

<* Terminal columns `s` takes (REQ-UI-004). No escape sequences expected. *>
fn int display_width(String s)
{
	int w;
	for (sz i = 0; i < s.len;)
	{
		sz n;
		w += rune_width(decode(s, i, &n));
		i += n;
	}
	return w;
}

<* `s` cut to at most `cols` columns, on a code point boundary. *>
fn String truncate(String s, int cols)
{
	int w;
	for (sz i = 0; i < s.len;)
	{
		sz n;
		int rw = rune_width(decode(s, i, &n));
		if (w + rw > cols) return s[:i];
		w += rw;
		i += n;
	}
	return s;
}

<* `text` broken at spaces into lines of at most `cols` columns; a longer word is cut. Temp memory. *>
fn String[] twrap(String text, int cols)
{
	List{String} lines;
	lines.tinit();
	if (cols < 1) cols = 1;
	DString line = dstring::temp();
	foreach (word : text.tsplit(" "))
	{
		if (!word.len) continue;
		int lw = display_width(line.str_view());
		if (line.len() && lw + 1 + display_width(word) > cols)
		{
			lines.push(line.copy_str(tmem));
			line.clear();
			lw = 0;
		}
		while (display_width(word) > cols - (line.len() ? lw + 1 : 0))
		{
			if (line.len())
			{
				lines.push(line.copy_str(tmem));
				line.clear();
				lw = 0;
			}
			String head = truncate(word, cols);
			if (!head.len) head = word[:1];
			lines.push(head);
			word = word[head.len..];
		}
		if (!word.len) continue;
		if (line.len()) line.append(" ");
		line.append(word);
	}
	if (line.len() || !lines.len()) lines.push(line.copy_str(tmem));
	return lines.array_view();
}
