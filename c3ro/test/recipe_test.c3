module c3ro::recipe_test @test;
import std::io::file, std::io::path, c3ro::recipe;

fn void glob_names()
{
	assert(recipe::match_name("*.c3", "a.c3"));
	assert(recipe::match_name("a?c", "abc"));
	assert(recipe::match_name("*", ""));
	assert(recipe::match_name("lib*.a", "libray.a"));
	assert(!recipe::match_name("*.c3", "a.c"));
	assert(!recipe::match_name("a?c", "ac"));
}

fn void glob_segments()
{
	assert(recipe::match_segments({ "**" }, { "a", "b.c3" }));
	assert(recipe::match_segments({ "**", "*.c3" }, { "b.c3" }));
	assert(recipe::match_segments({ "a", "**", "*.h" }, { "a", "x", "y", "z.h" }));
	assert(!recipe::match_segments({ "*.c3" }, { "a", "b.c3" }), "* stays within a segment");
	assert(!recipe::match_segments({ "a", "*" }, { "a" }));
}

fn void glob_files() => @pool()
{
	// tglob gives paths with '/', also on Windows
	String dir = string::tformat("%s/c3ro-glob-test", path::temp_directory(tmem)!!).treplace("\\", "/");
	(void)path::rmtree(path::tnew(dir)!!);
	path::mkdir(path::tnew(dir.tconcat("/c3/sub"))!!, true)!!;
	file::save(dir.tconcat("/c3/a.c3"), "")!!;
	file::save(dir.tconcat("/c3/sub/b.c3"), "")!!;
	file::save(dir.tconcat("/c3/sub/c.h"), "")!!;
	defer (void)path::rmtree(path::tnew(dir)!!);
	recipe::Match[] all = recipe::tglob(dir.tconcat("/c3/**"))!!;
	test::eq(all.len, 3);
	test::eq(all[0].rel, "a.c3");
	test::eq(all[1].rel, "sub/b.c3");
	test::eq(all[1].path, dir.tconcat("/c3/sub/b.c3"));
	test::eq(recipe::tglob(dir.tconcat("/c3/**/*.c3"))!!.len, 2);
	assert(recipe::tglob(dir.tconcat("/c3"))!!.len == 3, "a directory means everything in it");
	recipe::Match[] one = recipe::tglob(dir.tconcat("/c3/a.c3"))!!;
	test::eq(one[0].rel, "a.c3");
	test::eq(recipe::tglob(dir.tconcat("/none/*"))!!.len, 0);
}
