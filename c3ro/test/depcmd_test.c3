module c3ro::depcmd_test;
import c3ro, c3ro::manifest;

fn Dep spec(String s, AddOptions o = { }) => c3ro::parse_spec(s, &o)!!;

fn void github_short_forms() @test
{
	Dep d = spec("github:user/my-lib@v1.2");
	defer d.free();
	assert(d.source == GIT && d.ref_kind == TAG);
	test::eq(d.location, "https://github.com/user/my-lib.git");
	test::eq(d.ref, "v1.2");
	test::eq(d.name, "my_lib");
	Dep r = spec("github:user/repo#51b7f2a");
	defer r.free();
	assert(r.ref_kind == REV);
	test::eq(r.ref, "51b7f2a");
}

fn void urls_paths_and_registry() @test
{
	Dep a = spec("git@github.com:user/Thing.git");
	defer a.free();
	assert(a.source == GIT && a.ref_kind == NONE);
	test::eq(a.name, "thing");
	Dep b = spec("https://example.com/x/zlib.git", { .branch = "dev", .name = "z" });
	defer b.free();
	assert(b.ref_kind == BRANCH);
	test::eq(b.name, "z");
	Dep c = spec("../libs/util/");
	defer c.free();
	assert(c.source == PATH);
	test::eq(c.name, "util");
	Dep r = spec("c3lang/raylib6@6.0");
	defer r.free();
	assert(r.source == REGISTRY);
	test::eq(r.name, "raylib6");
}

fn void rejects_conflicting_refs() @test
{
	AddOptions two = { .tag = "a", .rev = "b" };
	assert(!@ok(c3ro::parse_spec("https://x/y", &two)));
	AddOptions tag = { .tag = "a" };
	assert(!@ok(c3ro::parse_spec("./path", &tag)));
	AddOptions none;
	assert(!@ok(c3ro::parse_spec("word", &none)));
	assert(!@ok(c3ro::parse_spec("c3lang/raylib6", &none)));
}

fn void packed_library_names_drop_the_version() @test
{
	foreach (s : (String[]) { "./vendor/foo-0.1.0.c3l", "./foo-v2.c3l", "./foo.c3l" })
	{
		Dep d = spec(s);
		defer d.free();
		assert(d.source == PATH);
		test::eq(d.name, "foo");
	}
	Dep k = spec("./my-kit.c3l");
	defer k.free();
	test::eq(k.name, "my_kit");
}

fn void versions_compare_by_number() @test
{
	test::eq(c3ro::compare_versions("v1.10", "v1.9"), 1);
	test::eq(c3ro::compare_versions("1.2", "1.2.0"), 0);
	test::eq(c3ro::compare_versions("v1", "v1.5"), -1);
	test::eq(c3ro::compare_versions("2.0.0-rc1", "1.9"), 1);
	test::eq(c3ro::compare_versions("main", "v1"), -2);
	test::eq(c3ro::compare_versions("v1.0.0-rc1", "v1.0.0"), -1);
	test::eq(c3ro::compare_versions("v1.0.0-rc2", "v1.0.0-rc1"), 1);
}
