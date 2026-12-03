module cubiq::width_test @test;
import cubiq;

fn void widths()
{
	test::eq(cubiq::display_width("abc"), 3);
	test::eq(cubiq::display_width("日本語"), 6);
	test::eq(cubiq::display_width("é"), 1);
	test::eq(cubiq::display_width("➜ ✓"), 3);
	test::eq(cubiq::truncate("日本語", 5), "日本");
	test::eq(cubiq::truncate("abc", 9), "abc");
}

fn void wraps_at_spaces() => @pool()
{
	String[] l = cubiq::twrap("one two three four", 9);
	test::eq(l.len, 3);
	test::eq(l[0], "one two");
	test::eq(l[1], "three");
	test::eq(l[2], "four");
	test::eq(cubiq::twrap("日本語のテキスト", 6).len, 3);
	test::eq(cubiq::twrap("日本語のテキスト", 6)[0], "日本語");
	test::eq(cubiq::twrap("abcdefghij", 4)[2], "ij");
	test::eq(cubiq::twrap("", 4).len, 1);
}
