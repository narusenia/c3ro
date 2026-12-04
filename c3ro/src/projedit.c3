<*
 Text edits of project.json that keep everything else byte-identical (REQ-DEP-006, ADR-0007).
 project.json is JSON with comments and trailing commas, so this scans it instead of re-serializing.
*>
module c3ro::projedit;

excuse NOT_AN_OBJECT;

struct Span
{
	sz start;
	sz end; // exclusive
}

<* The text of top-level `key`'s value. *>
fn Span? find_value(String text, String key)
{
	sz i = skip_space(text, 0);
	if (i >= text.len || text[i] != '{') return NOT_AN_OBJECT~;
	i++;
	while (true)
	{
		i = skip_space(text, i);
		if (i >= text.len || text[i] == '}') return NOT_FOUND~;
		if (text[i] == ',')
		{
			i++;
			continue;
		}
		if (text[i] != '"') return NOT_AN_OBJECT~;
		sz key_end = skip_string(text, i);
		String k = text[i + 1..key_end - 2];
		i = skip_space(text, key_end);
		if (i >= text.len || text[i] != ':') return NOT_AN_OBJECT~;
		i = skip_space(text, i + 1);
		sz value_end = skip_value(text, i);
		if (k == key) return { i, value_end };
		i = value_end;
	}
}

<* Replace top-level `key`'s value with `value`, or insert `"key": value,` as the first member. Temp memory. *>
fn String? tset(String text, String key, String value)
{
	Span? found = find_value(text, key);
	if (try s = found)
	{
		if (text[s.start:s.end - s.start] == value) return text;
		return text[:s.start].tconcat(value).tconcat(text[s.end..]);
	}
	if (catch err = found) if (err != NOT_FOUND) return err~;
	sz open = skip_space(text, 0);
	if (open >= text.len || text[open] != '{') return NOT_AN_OBJECT~;
	sz first = skip_space(text, open + 1);
	if (first >= text.len) return NOT_AN_OBJECT~; // "{" without its end
	bool empty = text[first] == '}';
	String member = string::tformat("\n  \"%s\": %s%s", key, value, empty ? "\n" : ",");
	return text[:open + 1].tconcat(member).tconcat(text[open + 1..]);
}

<* Skip whitespace and comments. *>
fn sz skip_space(String t, sz i) @local
{
	while (i < t.len)
	{
		char c = t[i];
		if (c == ' ' || c == '\t' || c == '\n' || c == '\r')
		{
			i++;
		}
		else if (c == '/' && i + 1 < t.len && t[i + 1] == '/')
		{
			while (i < t.len && t[i] != '\n') i++;
		}
		else if (c == '/' && i + 1 < t.len && t[i + 1] == '*')
		{
			i += 2;
			while (i + 1 < t.len && !(t[i] == '*' && t[i + 1] == '/')) i++;
			i += 2;
		}
		else
		{
			break;
		}
	}
	return i;
}

<* `i` is at an opening quote; returns the index after the closing one. *>
fn sz skip_string(String t, sz i) @local
{
	i++;
	while (i < t.len && t[i] != '"')
	{
		if (t[i] == '\\') i++;
		i++;
	}
	return i + 1;
}

<* The end of the value starting at `i`: a string, an object or array (nested), or a bare word. *>
fn sz skip_value(String t, sz i) @local
{
	if (i >= t.len) return i;
	if (t[i] == '"') return skip_string(t, i);
	if (t[i] == '{' || t[i] == '[')
	{
		int depth = 0;
		while (i < t.len)
		{
			sz next = skip_space(t, i);
			if (next != i)
			{
				i = next;
				continue;
			}
			char c = t[i];
			if (c == '"')
			{
				i = skip_string(t, i);
				continue;
			}
			if (c == '{' || c == '[') depth++;
			if (c == '}' || c == ']') depth--;
			i++;
			if (depth == 0) return i;
		}
		return i;
	}
	while (i < t.len && t[i] != ',' && t[i] != '}' && t[i] != ' ' && t[i] != '\n' && t[i] != '\t' && t[i] != '\r' && t[i] != '/') i++;
	return i;
}
