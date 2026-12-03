module shout;
import std::io, greeting;

<* The name from the command line, or "world". *>
fn String name_of(String[] args) => args.len > 1 ? args[1] : "world";

fn int main(String[] args)
{
	io::printn(greeting::tshout(name_of(args)));
	return 0;
}
