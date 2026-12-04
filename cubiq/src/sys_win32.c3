<* Raw console input and virtual terminal output with the Windows console API (ADR-0014). *>
module cubiq::sys @feat(WIN32);
import std::io, libc, std::os::win32;

const Win32_DWORD VT_PROCESSING @private = 0x0004; // ENABLE_VIRTUAL_TERMINAL_PROCESSING (output)

struct Coord @private
{
	short x;
	short y;
}

struct ScreenInfo @private
{
	Coord size;
	Coord cursor;
	ushort attributes;
	short left;
	short top;
	short right;
	short bottom;
	Coord max_size;
}

extern fn Win32_UINT get_console_cp() @cname("GetConsoleCP") @private;
extern fn Win32_BOOL get_screen_info(Win32_HANDLE h, ScreenInfo* info) @cname("GetConsoleScreenBufferInfo") @private;

<* The console mode of stdin, to put back with `restore`. *>
struct Saved
{
	Win32DwMode input;
	Win32_UINT input_cp;
}

fn Win32_HANDLE handle_of(File* f) @private
{
	return win32::getStdHandle(f == io::stdout() ? win32::STD_OUTPUT_HANDLE : f == io::stderr() ? win32::STD_ERROR_HANDLE : win32::STD_INPUT_HANDLE);
}

<* Let the console interpret escape sequences (colors, cursor moves) and UTF-8. False on an old console. *>
fn bool enable_vt(File* f)
{
	Win32_HANDLE h = handle_of(f);
	Win32DwMode mode;
	if (!win32::getConsoleMode(h, &mode)) return false;
	(void)win32::setConsoleOutputCP(UTF8);
	return (bool)win32::setConsoleMode(h, (Win32DwMode)((Win32_DWORD)mode | VT_PROCESSING));
}

fn int console_width(File* f) @private
{
	ScreenInfo info;
	if (!get_screen_info(handle_of(f), &info)) return 0;
	return info.right - info.left + 1;
}

<*
 Switch stdin to raw mode: no echo, no line input, Ctrl-C read as a key, and keys as virtual terminal
 sequences, so arrows arrive as on Unix. Input is read as UTF-8.
*>
fn bool raw_mode(Saved* saved)
{
	Win32_HANDLE h = win32::getStdHandle(win32::STD_INPUT_HANDLE);
	if (!win32::getConsoleMode(h, &saved.input)) return false;
	saved.input_cp = get_console_cp();
	(void)win32::setConsoleCP(UTF8);
	return (bool)win32::setConsoleMode(h, Win32DwMode.ENABLE_VIRTUAL_TERMINAL_INPUT);
}

fn void restore(Saved* saved)
{
	(void)win32::setConsoleMode(win32::getStdHandle(win32::STD_INPUT_HANDLE), saved.input);
	(void)win32::setConsoleCP((Win32_CODEPAGE)saved.input_cp);
}

<*
 One byte from stdin, or -1 at the end. Read with ReadFile, not the C runtime: its text mode holds a
 lone `\r` (Enter) back while it looks for a `\n`, so Enter seemed to need two presses.
*>
fn int read_byte()
{
	char c;
	Win32_DWORD n;
	if (!win32::readFile(win32::getStdHandle(win32::STD_INPUT_HANDLE), &c, 1, &n, null) || n != 1) return -1;
	return c;
}

<* Whether more input follows Esc is not known here, so the next byte is always waited for. *>
fn bool byte_ready(int ms) => true;
