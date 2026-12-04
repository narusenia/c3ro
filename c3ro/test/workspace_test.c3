module c3ro::workspace_test @test;
import std::io, c3ro::workspace;

fn void relative_paths()
{
	test::eq(workspace::trelative("/r/apps/cli", "/r/libs/core"), "../../libs/core");
	test::eq(workspace::trelative("/r/apps/cli", "/r/apps/cli/x"), "x");
	test::eq(workspace::trelative("/r", "/r"), ".");
	test::eq(workspace::trelative("/r/a", "/r"), "..");
	test::eq(workspace::trelative("C:/w/app", "D:/libs/foo"), "D:/libs/foo");
	test::eq(workspace::trelative("C:/w/app", "c:/w/lib"), "../lib");
	test::eq(workspace::tclean("./libs//core/"), "libs/core");
}

fn void inside_a_directory()
{
	assert(workspace::inside("/r/a", "/r"));
	assert(workspace::inside("/r", "/r"));
	assert(!workspace::inside("/rx", "/r"));
}

fn void covers_paths_and_globs()
{
	Workspace ws;
	defer ws.free();
	ws.m.parse(`{ "workspace": { "members": [ "libs/*", "./apps/cli/" ] } }`)!!;
	assert(ws.covers("libs/core"));
	assert(ws.covers("apps/cli"));
	assert(!ws.covers("apps/gui"));
	assert(!ws.covers("libs/core/sub"));
}
