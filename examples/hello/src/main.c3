module hello;
import std::io;

fn int main(String[] args)
{
	String who = args.len > 1 ? args[1] : "world";
	io::printn(greeting(tmem, who));
	return 0;
}

fn String greeting(Allocator a, String who) => string::format(a, "Hello, %s!", who);
