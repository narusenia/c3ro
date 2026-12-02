module broken;
import std::io;

fn int main(String[] args)
{
	int total = add(2, 3);
	io::println("total: %d", total);   // there is no io::println: c3ro shows the error with the source line
	return 0;
}

fn int add(int a, int b) => a + b;
