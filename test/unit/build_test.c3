module c3ro::build_test @test;
import c3ro;

fn void output_dir_must_stay_inside_project()
{
	assert(c3ro::safe_output_dir("build"));
	assert(c3ro::safe_output_dir("out/debug"));
	assert(!c3ro::safe_output_dir(""));
	assert(!c3ro::safe_output_dir("."));
	assert(!c3ro::safe_output_dir("/tmp/x"));
	assert(!c3ro::safe_output_dir("../x"));
	assert(!c3ro::safe_output_dir("a/../.."));
	assert(!c3ro::safe_output_dir("build/"));
	assert(!c3ro::safe_output_dir("~/x"));
}

fn void validates_module_names()
{
	assert(c3ro::valid_name("hello"));
	assert(c3ro::valid_name("my_lib2"));
	assert(!c3ro::valid_name("Hello"));
	assert(!c3ro::valid_name("my-lib"));
	assert(!c3ro::valid_name("2lib"));
	assert(!c3ro::valid_name("abcdefghijabcdefghijabcdefghijab"));
}
