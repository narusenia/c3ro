<* Raw terminal input with termios (macOS, Linux). *>
module cubiq::sys @feat(!WIN32);
import std::io, std::net::os, libc, libc::termios;

<* The terminal settings of stdin, to put back with `restore`. *>
struct Saved
{
	Termios termios;
}

<* Escape sequences need nothing to be switched on here. *>
fn bool enable_vt(File* f) => true;

fn int console_width(File* f) @private => 0;

<* Switch stdin to raw mode: no echo, no line buffering, Ctrl-C read as a key; output processing kept. *>
fn bool raw_mode(Saved* saved)
{
	if (saved.termios.get_attr(0) != 0) return false;
	Termios raw = saved.termios;
	raw.c_lflag.echo = false;
	raw.c_lflag.icanon = false;
	raw.c_lflag.isig = false;
	raw.c_lflag.iexten = false;
	raw.c_iflag.ixon = false;
	raw.c_iflag.icrnl = false;
	$switch:
		$case env::DARWIN:
			raw.c_cc[16] = 1; // VMIN
			raw.c_cc[17] = 0; // VTIME
		$default:
			raw.c_cc[6] = 1;
			raw.c_cc[5] = 0;
	$endswitch
	return raw.set_attr(0, TCSANOW) == 0;
}

fn void restore(Saved* saved) => (void)saved.termios.set_attr(0, TCSANOW);

<* One byte from stdin, or -1 at the end. *>
fn int read_byte()
{
	char c;
	if (libc::read(0, &c, 1) != 1) return -1;
	return c;
}

<* True when stdin has a byte within `ms` milliseconds: Esc alone sends no more bytes, an arrow key does. *>
fn bool byte_ready(int ms)
{
	Posix_pollfd p = { .fd = 0, .events = os::POLLIN };
	return os::poll(&p, 1, ms) > 0;
}
