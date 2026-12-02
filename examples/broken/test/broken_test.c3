module broken_test @test;
import broken;

fn void add_works()
{
	test::eq(broken::add(2, 3), 5);
}
