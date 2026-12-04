module cubiq;
import std::math;

<* How many colors a stream can show. Ordered: a higher level can show everything a lower one can. *>
enum ColorLevel
{
	NONE,
	BASIC, // 16 colors
	ANSI256,
	TRUECOLOR,
}

enum ColorKind
{
	DEFAULT, // the terminal's own color
	BASIC, // index 0..15
	INDEXED, // index 0..255
	RGB,
}

struct Color
{
	ColorKind kind;
	char index;
	char r;
	char g;
	char b;
}

const Color DEFAULT = { };
const Color BLACK = { .kind = BASIC, .index = 0 };
const Color RED = { .kind = BASIC, .index = 1 };
const Color GREEN = { .kind = BASIC, .index = 2 };
const Color YELLOW = { .kind = BASIC, .index = 3 };
const Color BLUE = { .kind = BASIC, .index = 4 };
const Color MAGENTA = { .kind = BASIC, .index = 5 };
const Color CYAN = { .kind = BASIC, .index = 6 };
const Color WHITE = { .kind = BASIC, .index = 7 };
const Color GRAY = { .kind = BASIC, .index = 8 };

<* @require n < 16 *>
fn Color basic(char n) => { .kind = BASIC, .index = n };
fn Color indexed(char n) => { .kind = INDEXED, .index = n };
fn Color rgb(char r, char g, char b) => { .kind = RGB, .r = r, .g = g, .b = b };

<* The color as the given level can show it. DEFAULT stays DEFAULT; NONE gives DEFAULT. *>
fn Color Color.reduce(self, ColorLevel level)
{
	if (self.kind == DEFAULT) return self;
	switch (level)
	{
		case NONE:
			return DEFAULT;
		case TRUECOLOR:
			return self;
		case ANSI256:
			if (self.kind != RGB) return self;
			return indexed(rgb_to_256(self.r, self.g, self.b));
		case BASIC:
			if (self.kind == BASIC) return self;
			if (self.kind == INDEXED && self.index < 16) return basic(self.index);
			char[3] c = self.to_rgb();
			return basic(rgb_to_16(c[0], c[1], c[2]));
	}
}

<* Approximate RGB of any color, using the xterm default palette for indexed colors. *>
fn char[3] Color.to_rgb(self)
{
	if (self.kind == RGB) return { self.r, self.g, self.b };
	char n = self.index;
	if (n < 16) return PALETTE_16[n];
	if (n < 232)
	{
		int i = n - 16;
		return { CUBE_LEVELS[i / 36], CUBE_LEVELS[(i / 6) % 6], CUBE_LEVELS[i % 6] };
	}
	char v = (char)(8 + (n - 232) * 10);
	return { v, v, v };
}

const char[6] CUBE_LEVELS @private = { 0, 95, 135, 175, 215, 255 };

const char[3][16] PALETTE_16 @private = {
	{ 0, 0, 0 },
	{ 205, 0, 0 },
	{ 0, 205, 0 },
	{ 205, 205, 0 },
	{ 0, 0, 238 },
	{ 205, 0, 205 },
	{ 0, 205, 205 },
	{ 229, 229, 229 },
	{ 127, 127, 127 },
	{ 255, 0, 0 },
	{ 0, 255, 0 },
	{ 255, 255, 0 },
	{ 92, 92, 255 },
	{ 255, 0, 255 },
	{ 0, 255, 255 },
	{ 255, 255, 255 },
};

fn char rgb_to_256(char r, char g, char b) @private
{
	if (r == g && g == b)
	{
		if (r < 8) return 16;
		if (r > 248) return 231;
		return (char)(232 + ((int)r - 8) * 24 / 247);
	}
	return (char)(16 + 36 * cube_step(r) + 6 * cube_step(g) + cube_step(b));
}

fn int cube_step(char v) @private
{
	int best;
	int best_dist = int::max;
	foreach (i, level : CUBE_LEVELS)
	{
		int d = math::abs((int)v - level);
		if (d < best_dist)
		{
			best = (int)i;
			best_dist = d;
		}
	}
	return best;
}

fn char rgb_to_16(char r, char g, char b) @private
{
	char best;
	int best_dist = int::max;
	foreach (i, c : PALETTE_16)
	{
		int dr = (int)r - c[0];
		int dg = (int)g - c[1];
		int db = (int)b - c[2];
		int d = dr * dr + dg * dg + db * db;
		if (d < best_dist)
		{
			best = (char)i;
			best_dist = d;
		}
	}
	return best;
}
