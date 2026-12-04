module c3ro::projedit_test @test;
import c3ro::projedit;

const String SAMPLE = `{
  // a comment with "quotes" and { braces }
  "langrev": "1",
  "dependency-search-paths": [ "lib" ], /* trailing */
  "dependencies": [ ],
  "targets": {
    "p": { "type": "executable", },
  },
  "opt": "O0",
}
`;

fn void replaces_only_the_value()
{
	String out = projedit::tset(SAMPLE, "dependencies", `[ "a", "b" ]`)!!;
	test::eq(out, SAMPLE.treplace(`"dependencies": [ ],`, `"dependencies": [ "a", "b" ],`));
}

fn void finds_values_after_nested_objects()
{
	String out = projedit::tset(SAMPLE, "opt", `"O1"`)!!;
	test::eq(out, SAMPLE.treplace(`"opt": "O0"`, `"opt": "O1"`));
}

fn void unchanged_value_keeps_text()
{
	test::eq(projedit::tset(SAMPLE, "dependency-search-paths", `[ "lib" ]`)!!, SAMPLE);
}

fn void inserts_a_missing_key_first()
{
	String out = projedit::tset("{\n  \"opt\": \"O0\"\n}\n", "dependencies", `[ "a" ]`)!!;
	test::eq(out, "{\n  \"dependencies\": [ \"a\" ],\n  \"opt\": \"O0\"\n}\n");
	test::eq(projedit::tset("{}", "dependencies", "[ ]")!!, "{\n  \"dependencies\": [ ]\n}");
}

fn void refuses_a_cut_object()
{
	test::eq(@ok(projedit::tset("{", "dependencies", "[ ]")), false);
	test::eq(@ok(projedit::tset("  ", "dependencies", "[ ]")), false);
}

fn void ignores_keys_inside_comments_and_nested_objects()
{
	String t = "{ /* \"opt\": 1 */ \"a\": { \"opt\": 2 }, \"opt\": 3 }";
	test::eq(projedit::tset(t, "opt", "4")!!, "{ /* \"opt\": 1 */ \"a\": { \"opt\": 2 }, \"opt\": 4 }");
}
