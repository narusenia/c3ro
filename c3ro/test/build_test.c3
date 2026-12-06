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

fn void llvm_triples_name_c3c_targets() @test => @pool()
{
	test::eq(toolchain::ttriple_target("x86_64-unknown-linux-gnu"), "linux-x64");
	test::eq(toolchain::ttriple_target("aarch64-unknown-linux-gnu"), "linux-aarch64");
	test::eq(toolchain::ttriple_target("arm64-apple-darwin25.6.0"), "macos-aarch64");
	test::eq(toolchain::ttriple_target("x86_64-pc-windows-msvc"), "windows-x64");
	test::eq(toolchain::ttriple_target("wasm32-unknown-unknown"), "");
}
