module c3ro::lock_test @test;
import c3ro::lock, c3ro::manifest;

fn void satisfies_only_matching_requests()
{
	Manifest m;
	defer m.free();
	m.parse(`{ "dependencies": { "a": { "git": "u", "tag": "v1" }, "b": { "path": "../b" } } }`)!!;
	Lock l;
	l.entries.init(mem);
	defer l.free();
	assert(!l.satisfies(&m));
	l.set(&m.deps[0], "abc");
	l.set(&m.deps[1], "");
	assert(l.satisfies(&m));
	l.set(&m.deps[0], l.entries[0].commit); // replacing with its own commit must not read freed memory
	test::eq(l.entries[0].commit, "abc");
	Manifest changed;
	defer changed.free();
	changed.parse(`{ "dependencies": { "a": { "git": "u", "tag": "v2" }, "b": { "path": "../b" } } }`)!!;
	assert(!l.satisfies(&changed));
	Manifest pinned;
	defer pinned.free();
	pinned.parse(
		`{ "dependencies": { "a": { "git": "u", "tag": "v2" } }, "overrides": { "a": { "git": "u", "tag": "v1" } } }`
	)!!;
	assert(l.satisfies(&pinned), "an override replaces the request");
	test::eq(l.tformat().contains(`"requested-by": [ "(root)" ]`), true);
	l.set(&m.deps[1], "", "(root)", "f00d");
	test::eq(l.tformat().contains(`"location": "../b", "recipe": "f00d"`), true);
}

fn void retain_drops_removed_names()
{
	Manifest m;
	defer m.free();
	m.parse(`{ "dependencies": { "a": { "path": "a" }, "b": { "path": "b" } } }`)!!;
	Lock l;
	l.entries.init(mem);
	defer l.free();
	l.set(&m.deps[0], "");
	l.set(&m.deps[1], "");
	l.retain({ "b" });
	test::eq(l.entries.len(), 1);
	test::eq(l.entries[0].name, "b");
}
