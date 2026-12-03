<* Writing JSON text. c3ro writes its own files (c3ro.json, c3ro.lock) in a fixed, diff-friendly layout. *>
module c3ro::jsonw;

<* `s` as a JSON string literal. Temp memory. *>
fn String tquote(String s)
{
	DString out = dstring::temp();
	out.append_char('"');
	foreach (c : s)
	{
		switch (c)
		{
			case '"': out.append(`\"`);
			case '\\': out.append(`\\`);
			case '\n': out.append(`\n`);
			case '\r': out.append(`\r`);
			case '\t': out.append(`\t`);
			default:
				if (c < 0x20)
				{
					out.appendf(`\u%04x`, c);
				}
				else
				{
					out.append_char(c);
				}
		}
	}
	out.append_char('"');
	return out.str_view();
}

<* `[ "a", "b" ]` *>
fn String tarray(String[] items)
{
	if (items.len == 0) return "[ ]";
	DString out = dstring::temp();
	out.append("[ ");
	foreach (i, s : items)
	{
		if (i > 0) out.append(", ");
		out.append(tquote(s));
	}
	out.append(" ]");
	return out.str_view();
}
