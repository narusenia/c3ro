<* OS-dependent terminal queries (ADR-0010, ADR-0014). Raw input is in sys_posix.c3 and sys_win32.c3. *>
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
	$switch:
		$case env::WIN32:
			return console_width(f);
		$case env::DARWIN:
			return ioctl_width(f, 0x40087468);
		$case env::LINUX:
			return ioctl_width(f, 0x5413);
		$default:
			return 0;
	$endswitch
}

fn int ioctl_width(File* f, ulong request) @private @feat(!WIN32)
{
	Winsize ws;
	if (libc::ioctl(f.fd(), request, &ws) != 0) return 0;
	return ws.col;
}
