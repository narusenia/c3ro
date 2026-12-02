module {{name}};
import std::io;

fn int main(String[] args)
{
	io::printfn("Hello from %s!", "{{name}}");
	return 0;
}

fn int add(int a, int b) => a + b;
