module c3ro;
import std::io, cubiq;

const String VERSION = "0.1.0";

fn int main(String[] args)
{
	Term out = cubiq::out();
	if (args.len > 1 && (args[1] == "--version" || args[1] == "-V"))
	{
		out.print(string::tformat("c3ro %s\n", VERSION));
		return 0;
	}
	if (args.len > 1 && args[1] != "--help" && args[1] != "-h")
	{
		cubiq::err().print(string::tformat("\n  unknown command '%s'\n", args[1]), cubiq::style().fg(cubiq::RED));
		return 2;
	}
	print_header(&out);
	out.print("  Usage: ", cubiq::style().dim());
	out.print("c3ro <command>\n\n");
	out.print("  ➜  ", cubiq::style().fg(cubiq::GREEN));
	out.print("No commands yet. ", cubiq::style().dim());
	out.print("See docs/implementation/roadmap.md\n", cubiq::style().fg(cubiq::CYAN));
	return 0;
}

fn void print_header(Term* out)
{
	out.print("\n  ");
	out.print("C3RO", cubiq::style().bold().fg(cubiq::GREEN));
	out.print(string::tformat(" v%s\n\n", VERSION));
}
