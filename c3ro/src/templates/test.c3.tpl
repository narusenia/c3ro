module {{name}}_test @test;
import {{name}};

fn void add_works()
{
	test::eq({{name}}::add(2, 3), 5);
}
