<* OS-dependent terminal queries (ADR-0010). macOS and Linux only for now. *>
module cubiq::sys;
import std::io, libc;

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
