module greeting_test @test;
import greeting;

fn void greets() => @pool()
{
	test::eq(greeting::tgreet("Ada"), "Hello, Ada!");
	test::eq(greeting::tshout("Ada"), "HELLO, ADA!");
}
