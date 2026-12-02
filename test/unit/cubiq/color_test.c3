module cubiq::color_test @test;
import cubiq;

fn void none_drops_every_color()
{
	assert(cubiq::RED.reduce(NONE).kind == DEFAULT);
	assert(cubiq::rgb(1, 2, 3).reduce(NONE).kind == DEFAULT);
}

fn void truecolor_keeps_rgb()
{
	Color c = cubiq::rgb(10, 20, 30).reduce(TRUECOLOR);
	assert(c.kind == RGB && c.r == 10 && c.g == 20 && c.b == 30);
}

fn void rgb_reduces_to_256_cube_and_grays()
{
	test::eq(cubiq::rgb(255, 0, 0).reduce(ANSI256).index, 196);
	test::eq(cubiq::rgb(0, 0, 0).reduce(ANSI256).index, 16);
	test::eq(cubiq::rgb(255, 255, 255).reduce(ANSI256).index, 231);
	test::eq(cubiq::rgb(128, 128, 128).reduce(ANSI256).index, 243);
	test::eq(cubiq::basic(3).reduce(ANSI256).index, 3);
}

fn void rgb_and_indexed_reduce_to_nearest_16()
{
	Color c = cubiq::rgb(250, 10, 10).reduce(BASIC);
	assert(c.kind == BASIC);
	test::eq(c.index, 9);
	test::eq(cubiq::rgb(0, 200, 0).reduce(BASIC).index, 2);
	test::eq(cubiq::indexed(12).reduce(BASIC).index, 12);
	test::eq(cubiq::indexed(196).reduce(BASIC).index, 9);
	test::eq(cubiq::indexed(232).reduce(BASIC).index, 0);
}
