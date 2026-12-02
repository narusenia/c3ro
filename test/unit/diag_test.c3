module c3ro::diag_test @test;
import c3ro::diag;

fn void parses_error_line()
{
	Diag d = diag::parse_diag_line("/a/b:c/main.c3:5:2: error: 'io::println' could not be found, x: y")!!;
	test::eq(d.path, "/a/b:c/main.c3");
	test::eq(d.line, 5);
	test::eq(d.col, 2);
	assert(d.severity == ERROR);
	test::eq(d.message, "'io::println' could not be found, x: y");
}

fn void rejects_other_lines()
{
	assert(!@ok(diag::parse_diag_line("clang: error: linker command failed with exit code 1")));
	assert(!@ok(diag::parse_diag_line("Program linked to executable 'build/p'.")));
}

fn void recognizes_context_and_caret()
{
	assert(diag::is_context_line(" 5:     io::println(\"hi\");"));
	assert(diag::is_context_line("12: x"));
	assert(!diag::is_context_line("Undefined symbols for architecture arm64:"));
	test::eq(diag::caret_width("        ^^^^^^^^^^^"), 11);
	test::eq(diag::caret_width("  ^ x"), 0);
}

fn void drops_context_of_a_diagnostic()
{
	Filter f;
	f.init();
	defer f.free();
	f.feed(" 4: {");
	f.feed(" 5:     io::println(\"hi\");");
	f.feed("        ^^^^^^^^^^^");
	f.feed("/p/src/main.c3:5:2: error: 'io::println' could not be found");
	f.flush();
	test::eq(f.items.len(), 1);
	assert(f.items[0].kind == DIAG);
	test::eq(f.items[0].diag.width, 11);
	test::eq(f.items[0].diag.path, "/p/src/main.c3");
}

fn void keeps_unrelated_lines_in_order()
{
	Filter f;
	f.init();
	defer f.free();
	f.feed("Undefined symbols for architecture arm64:");
	f.feed(" 12: not a context really");
	f.feed("ld: symbol(s) not found");
	f.feed(" 7: trailing");
	f.flush();
	test::eq(f.items.len(), 4);
	test::eq(f.items[1].raw, " 12: not a context really");
	test::eq(f.items[3].raw, " 7: trailing");
	foreach (i : f.items) assert(i.kind == RAW);
}
