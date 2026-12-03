module cubiq::term_test @test;
import cubiq;

fn void no_tty_means_no_color()
{
	test::eq(cubiq::detect_level(false, "", false, "", "xterm-256color", "truecolor"), ColorLevel.NONE);
}

fn void no_color_wins_over_force_color()
{
	test::eq(cubiq::detect_level(true, "1", true, "3", "xterm", ""), ColorLevel.NONE);
}

fn void empty_no_color_is_ignored()
{
	test::eq(cubiq::detect_level(true, "", false, "", "xterm", ""), ColorLevel.BASIC);
}

fn void force_color_without_tty()
{
	test::eq(cubiq::detect_level(false, "", true, "", "xterm-256color", ""), ColorLevel.ANSI256);
	test::eq(cubiq::detect_level(false, "", true, "1", "xterm-256color", "truecolor"), ColorLevel.BASIC);
	test::eq(cubiq::detect_level(false, "", true, "3", "", ""), ColorLevel.TRUECOLOR);
	test::eq(cubiq::detect_level(true, "", true, "0", "xterm", ""), ColorLevel.NONE);
}

fn void term_and_colorterm_pick_depth()
{
	test::eq(cubiq::detect_level(true, "", false, "", "dumb", "truecolor"), ColorLevel.NONE);
	test::eq(cubiq::detect_level(true, "", false, "", "xterm-256color", ""), ColorLevel.ANSI256);
	test::eq(cubiq::detect_level(true, "", false, "", "xterm", "24bit"), ColorLevel.TRUECOLOR);
}
