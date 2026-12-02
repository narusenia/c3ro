module hello_test @test;
import hello;

fn void greets_by_name()
{
	test::eq(hello::greeting(tmem, "c3"), "Hello, c3!");
}
