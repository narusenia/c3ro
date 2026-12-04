<* Parser for c3c's human-readable output (REQ-CLI-003). *>
module c3ro::diag;
import std::collections::list;

enum Severity
{
	ERROR,
	WARNING,
	NOTE,
}

<* One c3c diagnostic: `path:line:col: severity: message`, with the caret width c3c drew. *>
struct Diag
{
	String path;
	int line;
	int col;
	Severity severity;
	String message;
	int width;
}

<* Parse `path:line:col: severity: message`. Paths may contain ':', so the fields are taken from the right. *>
fn Diag? parse_diag_line(String s)
{
	foreach (sev : Severity::values)
	{
		String marker = string::tformat(": %s: ", sev_name(sev));
		sz at = s.index_of(marker) ?? -1;
		if (at < 0) continue;
		String head = s[:at];
		sz c2 = head.rindex_of(":") ?? -1;
		if (c2 <= 0) continue;
		sz c1 = head[:c2].rindex_of(":") ?? -1;
		if (c1 <= 0) continue;
		int? line = head[c1 + 1..c2 - 1].to_int();
		int? col = head[c2 + 1..].to_int();
		if (catch line) continue;
		if (catch col) continue;
		return {
			.path = head[:c1],
			.line = line,
			.col = col,
			.severity = sev,
			.message = s[at + marker.len..],
			.width = 1
		};
	}
	return NOT_FOUND~;
}

fn String sev_name(Severity s)
{
	switch (s)
	{
		case ERROR: return "error";
		case WARNING: return "warning";
		case NOTE: return "note";
	}
}

<* A source line c3c prints above a diagnostic: ` 12: code`. *>
fn bool is_context_line(String s)
{
	String t = s.trim_left(" ");
	sz colon = t.index_of(": ") ?? -1;
	if (colon <= 0) return false;
	foreach (c : t[:colon]) if (!c.is_digit()) return false;
	return true;
}

<* c3c's caret line: spaces then '^'. Returns the number of carets, 0 when it is not one. *>
fn int caret_width(String s)
{
	String t = s.trim_left(" ");
	if (t.len == 0) return 0;
	foreach (c : t) if (c != '^') return 0;
	return (int)t.len;
}

enum ItemKind
{
	RAW,
	DIAG,
}

struct Item
{
	ItemKind kind;
	String raw; // RAW: the line
	Diag diag; // DIAG: strings point into `raw`
}

<*
 Streaming filter: feed lines, take items. Context and caret lines are held back until the
 next line shows whether they belong to a diagnostic (then dropped, c3ro draws its own) or
 not (then emitted unchanged, so nothing is lost).
*>
struct Filter
{
	List{String} held;
	List{Item} items;
	int pending_width;
}

fn void Filter.init(&self)
{
	self.held.init(mem);
	self.items.init(mem);
}

fn void Filter.feed(&self, String line)
{
	if (is_context_line(line))
	{
		self.held.push(line.copy(mem));
		return;
	}
	int w = caret_width(line);
	if (w > 0 && self.held.len() > 0)
	{
		self.held.push(line.copy(mem));
		self.pending_width = w;
		return;
	}
	if (try d = parse_diag_line(line))
	{
		self.drop_held();
		String raw = line.copy(mem);
		Diag copy = parse_diag_line(raw)!!;
		copy.width = self.pending_width > 0 ? self.pending_width : 1;
		self.pending_width = 0;
		self.items.push({ .kind = DIAG, .raw = raw, .diag = copy });
		return;
	}
	self.flush();
	self.items.push({ .kind = RAW, .raw = line.copy(mem) });
}

<* Emit held lines unchanged (end of output, or they were not followed by a diagnostic). *>
fn void Filter.flush(&self)
{
	foreach (h : self.held) self.items.push({ .kind = RAW, .raw = h });
	self.held.clear();
	self.pending_width = 0;
}

fn void Filter.drop_held(&self)
{
	foreach (h : self.held) h.free(mem);
	self.held.clear();
}

<* Items ready so far; the caller frees each with `item.free()` and calls `clear_items()`. *>
fn void Filter.clear_items(&self) => self.items.clear();

fn void Item.free(&self) => self.raw.free(mem);

fn void Filter.free(&self)
{
	self.drop_held();
	foreach (&i : self.items) i.free();
	self.held.free();
	self.items.free();
}
