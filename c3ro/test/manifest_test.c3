module c3ro::manifest_test @test;
import std::io, c3ro::manifest;

fn void parses_a_new_project_manifest()
{
	Manifest m;
	defer m.free();
	if (catch err = m.parse("{\n  \"c3c\": \"0.8.6\",\n  \"dependencies\": {}\n}\n"))
	{
		io::printfn("err=%s msg=%s", err, m.error);
		assert(false);
	}
	test::eq(m.c3c, "0.8.6");
	test::eq(m.deps.len(), 0);
}

fn void parses_every_source_and_sorts_by_name()
{
	Manifest m;
	defer m.free();
	m.parse(
		`{ "dependencies": {
		"zlib": { "git": "https://x/zlib", "rev": "51b7f2a", "build": "recipes/zlib.lua" },
		"util": { "path": "../util" },
		"raylib": { "registry": "c3lang/raylib6@6.0" },
		"mylib": { "git": "https://x/mylib", "tag": "v0.3.0" },
	} }`
	)!!;
	test::eq(m.deps.len(), 4);
	test::eq(m.deps[0].name, "mylib");
	assert(m.deps[0].source == GIT && m.deps[0].ref_kind == TAG);
	test::eq(m.deps[0].tref(), "tag:v0.3.0");
	assert(m.deps[1].source == REGISTRY);
	assert(m.deps[2].source == PATH);
	test::eq(m.deps[3].build, "recipes/zlib.lua");
}

fn void rejects_invalid_entries()
{
	String[*] bad = {
		`{ "dependencies": { "a": { "path": "x", "git": "y" } } }`,
		`{ "dependencies": { "a": { "git": "y" } } }`,
		`{ "dependencies": { "a": { "git": "y", "tag": "1", "rev": "2" } } }`,
		`{ "dependencies": { "a": { "path": "x", "tag": "1" } } }`,
		`{ "dependencies": { "a": { "path": "x", "extra": "1" } } }`,
		`{ "dependencies": { "a": "x" } }`,
		`{ "colour": 1 }`,
		`{ "overrides": { "a": "x" } }`,
		`{ "dependencies": { "a": { "registry": "c3lang/a" } } }`,
		`{ "fetch-url": 1 }`,
		`[ ]`,
	};
	foreach (text : bad)
	{
		Manifest m;
		defer m.free();
		assert(@catch(m.parse(text)) == manifest::INVALID_MANIFEST, "accepted: %s", text);
		assert(m.error.len > 0, "no message for: %s", text);
	}
}

fn void writes_what_it_reads()
{
	String text = "{\n  \"c3c\": \"0.8.6\",\n  \"fetch-url\": \"https://r\",\n  \"dependencies\": {\n    \"a\": { \"git\": \"https://x/a\", \"branch\": \"main\" },\n    \"b\": { \"path\": \"../b\", \"build\": \"r.lua\" }\n  },\n  \"overrides\": {\n    \"c\": { \"registry\": \"x/c@1\" }\n  }\n}\n";
	Manifest m;
	defer m.free();
	m.parse(text)!!;
	test::eq(m.tformat(), text);
}

fn void cc_per_target() => @pool()
{
	Manifest m;
	defer m.free();
	m.parse(`{ "cc": { "linux-x64": "zig cc -target x86_64-linux-gnu" }, "dependencies": {} }`)!!;
	test::eq(m.cc_for("linux-x64")!!, "zig cc -target x86_64-linux-gnu");
	assert(!@ok(m.cc_for("macos-x64")));
	test::eq(m.tformat().contains(`"cc": { "linux-x64": "zig cc -target x86_64-linux-gnu" },`), true);
	Manifest bad;
	defer bad.free();
	assert(!@ok(bad.parse(`{ "cc": { "linux-x64": 1 } }`)));
}

fn void workspace_members() => @pool()
{
	String text = "{\n  \"workspace\": { \"members\": [ \"libs/*\", \"apps/cli\" ] },\n  \"dependencies\": {}\n}\n";
	Manifest m;
	defer m.free();
	m.parse(text)!!;
	assert(m.workspace);
	test::eq(m.members.len(), 2);
	test::eq(m.members[0], "libs/*");
	test::eq(m.tformat(), text);
	foreach (bad : (String[]) {
		`{ "workspace": [] }`,
		`{ "workspace": { "members": "x" } }`,
		`{ "workspace": { "exclude": [] } }`,
		`{ "workspace": { "members": [1] } }`,
		`{ "workspace": { "members": [], "output": "../out" } }`,
		`{ "workspace": { "members": [], "output": "/tmp/out" } }`,
		`{ "workspace": { "members": [], "output": "" } }`,
		`{ "workspace": { "members": [], "output": 1 } }`
	})
	{
		Manifest b;
		defer b.free();
		assert(!@ok(b.parse(bad)), "accepted: %s", bad);
	}
}

fn void workspace_output() => @pool()
{
	String text = "{\n  \"workspace\": { \"members\": [ \"apps/*\" ], \"output\": \"build/ws\" },\n  \"dependencies\": {}\n}\n";
	Manifest m;
	defer m.free();
	m.parse(text)!!;
	test::eq(m.ws_output, "build/ws");
	test::eq(m.tformat(), text);
}

fn void fmt_settings() => @pool()
{
	String text = "{\n  \"fmt\": { \"brace_style\": \"K&R\", \"max_line_length\": 100, \"use_tabs\": false },\n  \"dependencies\": {}\n}\n";
	Manifest m;
	defer m.free();
	m.parse(text)!!;
	test::eq(m.fmt.len(), 3);
	test::eq(m.fmt[1].value, "100");
	test::eq(m.tformat(), text);
}

fn void parses_member_platforms_and_bundle_cflags()
{
	Manifest m;
	defer m.free();
	String text = `{ "platforms": [ "macos" ], "bundle": { "cflags": { "macos": "-mmacosx-version-min=11.0" } }, "dependencies": {} }`;
	if (catch m.parse(text)) assert(false, "%s", m.error);
	test::eq(m.platforms, "macos");
	test::eq(m.for_target("macos-aarch64"), true);
	test::eq(m.for_target("linux-x64"), false);
	test::eq(m.bundle_cflags[0][1], "-mmacosx-version-min=11.0");
	// written back as read
	Manifest again;
	defer again.free();
	if (catch again.parse(m.tformat())) assert(false, "%s", again.error);
	test::eq(again.platforms, "macos");
	test::eq(again.bundle_cflags[0][0], "macos");
	Manifest bad;
	defer bad.free();
	test::eq(@ok(bad.parse(`{ "platforms": "macos" }`)), false);
	Manifest empty_key;
	defer empty_key.free();
	test::eq(@ok(empty_key.parse(`{ "bundle": { "cflags": { "": "-DX" } } }`)), false);
	Manifest other_key;
	defer other_key.free();
	test::eq(@ok(other_key.parse(`{ "bundle": { "extra": { "macos": "-DX" } } }`)), false);
	test::eq(manifest::platforms_admit("windows", "mingw-x64"), true);
}
