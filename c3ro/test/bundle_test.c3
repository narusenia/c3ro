module c3ro::bundle_test;
import std::encoding::json, std::collections::list, c3ro::bundle;

fn Lib lib(String name, String manifest, String[] paths = { })
{
	Lib l = { .name = name, .manifest = json::tparse(manifest)!! };
	l.files.tinit();
	foreach (p : paths) l.files.push({ p, "module x;" });
	return l;
}

fn String merge(Lib[] libs, List{BundleFile}* out)
{
	out.tinit();
	return bundle::tmerge(libs, "top", "1.0", out);
}

fn String manifest_of(List{BundleFile}* out) => (String)(*out)[^1].data;

fn void targets_are_what_every_library_supports() @test => @pool()
{
	List{BundleFile} out;
	Lib[] libs = {
		lib("a", `{ "provides": "a", "targets": { "linux-x64": { "linked-libraries": [ "m" ] }, "macos-aarch64": { } } }`),
		lib("b", `{ "provides": "b", "targets": { "linux-x64": { "linked-libraries": [ "m", "z" ] } } }`),
		lib("c", `{ "provides": "c" }`)
	};
	test::eq(merge(libs, &out), "");
	String m = manifest_of(&out);
	test::eq(m.contains(`"linux-x64": { "linked-libraries": [ "m", "z" ] }`), true);
	test::eq(m.contains("macos-aarch64"), false);
}

fn void no_common_target_fails() @test => @pool()
{
	List{BundleFile} out;
	Lib[] libs = { lib("a", `{ "targets": { "linux-x64": { } } }`), lib("b", `{ "targets": { "macos-aarch64": { } } }`) };
	test::eq(merge(libs, &out), "the libraries have no target in common");
}

fn void linked_libraries_meet_in_one_directory() @test => @pool()
{
	List{BundleFile} out;
	Lib[] libs = {
		lib("a", `{ "linklib-dir": "libs" }`, { "libs/linux-x64/liba.a" }),
		lib("b", `{ "linklib-dir": "out" }`, { "out/linux-x64/libb.a" })
	};
	test::eq(merge(libs, &out), "");
	test::eq(out[0].path, "linked-libs/linux-x64/liba.a");
	test::eq(out[1].path, "linked-libs/linux-x64/libb.a");
	libs[1] = lib("b", `{ "linklib-dir": "out" }`, { "out/linux-x64/liba.a" });
	test::eq(merge(libs, &out), "linked library linux-x64/liba.a is in both a and b");
}

fn void paths_get_the_library_directory() @test => @pool()
{
	List{BundleFile} out;
	Lib[] libs = {
		lib("a", `{ "sources": [ "src/**" ], "c-sources": [ "c/x.c" ], "dependencies": [ "b", "ext" ] }`, { "src/a.c3" }),
		lib("b", `{ "sources": [ "src/**" ] }`, { "src/b.c3" })
	};
	libs[1].files[0].data = "module b;";
	test::eq(merge(libs, &out), "");
	test::eq(out[0].path, "a/src/a.c3");
	String m = manifest_of(&out);
	test::eq(m.contains(`"sources": [ "a/src/**", "b/src/**" ]`), true);
	test::eq(m.contains(`"c-sources": [ "a/c/x.c" ]`), true);
	test::eq(m.contains(`"dependencies": [ "ext" ]`), true);
}

fn void a_module_in_two_libraries_merges() @test => @pool()
{
	List{BundleFile} out;
	Lib[] libs = { lib("a", `{ }`, { "src/a.c3" }), lib("b", `{ }`, { "src/b.c3" }) };
	test::eq(merge(libs, &out), "");
	test::eq(out[0].path, "a/src/a.c3");
	test::eq(out[1].path, "b/src/b.c3");
}

fn void what_cannot_be_merged_fails() @test => @pool()
{
	List{BundleFile} out;
	test::eq(merge({ lib("a", `{ "exec": [ "gen.c3" ] }`) }, &out), `a: "exec" cannot be bundled`);
	test::eq(merge({ lib("a", `{ "targets": { "linux-x64": { "cflags": "-O2" } } }`) }, &out), `a: "cflags" of target linux-x64 cannot be bundled`);
	Lib[] libs = { lib("a", `{ "c-sources": [ "a.c" ], "cflags": "-DA" }`), lib("b", `{ "c-sources": [ "b.c" ] }`) };
	test::eq(merge(libs, &out), `a and b have C sources with different "cflags"`);
}

fn void bundle_cflags_go_to_the_targets_they_name() @test => @pool()
{
	List{BundleFile} out;
	out.tinit();
	Lib[] libs = { lib("a", `{ "targets": { "macos-aarch64": { }, "linux-x64": { } } }`) };
	String[2][] flags = { { "macos", "-mmacosx-version-min=11.0" } };
	test::eq(bundle::tmerge(libs, "top", "1.0", &out, flags), "");
	String m = manifest_of(&out);
	test::eq(m.contains(`"macos-aarch64": { "cflags": "-mmacosx-version-min=11.0" }`), true);
	test::eq(m.contains(`"linux-x64": { }`), true);
	String[2][] typo = { { "macoss", "-x" } };
	test::eq(bundle::tmerge(libs, "top", "1.0", &out, typo), `"cflags" of "bundle" for "macoss" match no target of the bundle`);
	test::eq(bundle::tmerge({ lib("a", `{ }`) }, "top", "1.0", &out, flags), `"cflags" of "bundle" need libraries that name their targets`);
}
