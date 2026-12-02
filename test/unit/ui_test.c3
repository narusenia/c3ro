module c3ro::ui_test @test;
import c3ro::ui;

fn void strips_ansi_sequences()
{
	test::eq(ui::strip_ansi("a\e[0;32mPASS\e[0m b"), "aPASS b");
	test::eq(ui::strip_ansi("plain"), "plain");
}

fn void expands_tabs_like_c3c()
{
	test::eq(ui::expand_tabs("\tx"), "    x");
}
