module shout_test @test;
import shout;

fn void takes_the_first_argument()
{
	test::eq(shout::name_of((String[]){ "shout" }), "world");
	test::eq(shout::name_of((String[]){ "shout", "Ada" }), "Ada");
}
