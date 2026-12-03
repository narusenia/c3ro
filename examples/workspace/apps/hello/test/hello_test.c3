module hello_test @test;
import hello;

fn void takes_the_first_argument()
{
	test::eq(hello::name_of((String[]){ "hello" }), "world");
	test::eq(hello::name_of((String[]){ "hello", "Ada" }), "Ada");
}
