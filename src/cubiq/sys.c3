<* OS-dependent terminal queries (ADR-0010). macOS and Linux only for now. *>
module cubiq::sys;
import std::io, libc, libc::termios;

struct Winsize @private
{
	ushort row;
	ushort col;
	ushort xpixel;
	ushort ypixel;
}

fn bool is_tty(File* f) => f.isatty();

<* Columns of the terminal behind `f`, or 0 when unknown. *>
fn int width(File* f)
{
	ulong request;
	$switch:
	$case env::DARWIN:
		request = 0x40087468;
	$case env::LINUX:
		request = 0x5413;
	$default:
		return 0;
	$endswitch
	Winsize ws;
	if (libc::ioctl(f.fd(), request, &ws) != 0) return 0;
	return ws.col;
}

<* The terminal settings of stdin, to put back with `restore`. *>
struct Saved
{
	Termios termios;
}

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
