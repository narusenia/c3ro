module cubiq::style_test @test;
import cubiq;

fn void plain_style_adds_nothing()
{
	test::eq(cubiq::style().tpaint("hi", TRUECOLOR), "hi");
}

fn void none_level_adds_nothing()
{
	test::eq(cubiq::style().bold().fg(cubiq::GREEN).tpaint("hi", NONE), "hi");
}

fn void attributes_and_basic_colors()
{
	test::eq(cubiq::style().bold().fg(cubiq::GREEN).tpaint("ok", BASIC), "\e[1;32mok\e[0m");
	test::eq(cubiq::style().dim().tpaint("x", BASIC), "\e[2mx\e[0m");
	test::eq(cubiq::style().fg(cubiq::GRAY).bg(cubiq::RED).tpaint("x", BASIC), "\e[90;41mx\e[0m");
}

fn void rgb_follows_level()
{
	Style s = cubiq::style().fg(cubiq::rgb(255, 0, 0));
	test::eq(s.tpaint("x", TRUECOLOR), "\e[38;2;255;0;0mx\e[0m");
	test::eq(s.tpaint("x", ANSI256), "\e[38;5;196mx\e[0m");
	test::eq(s.tpaint("x", BASIC), "\e[91mx\e[0m");
}

fn void background_rgb()
{
	test::eq(cubiq::style().bg(cubiq::rgb(1, 2, 3)).tpaint("x", TRUECOLOR), "\e[48;2;1;2;3mx\e[0m");
}
