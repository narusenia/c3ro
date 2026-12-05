module c3ro::completions_test;
import c3ro;

fn void help_lists_commands_once() @test
{
	String[2][] cmds = c3ro::thelp_commands();
	int caches;
	bool check;
	foreach (c : cmds)
	{
		if (c[0] == "cache") caches++;
		if (c[0] == "check") check = c[1].starts_with("Check the sources");
	}
	test::eq(caches, 1);
	test::eq(check, true);
}

fn void help_lists_options() @test
{
	String[] opts = c3ro::thelp_options();
	foreach (want : (String[]) {
		"-q",
		"--quiet",
		"--offline",
		"--exclude",
		"--bundle",
		"--days",
		"-Os",
		"-O2",
		"--package",
		"--jobs",
		"--deps",
		"--check"
	})
	{
		bool found;
		foreach (o : opts) if (o == want) found = true;
		assert(found, "missing %s", want);
	}
}

fn void every_shell_has_a_script() @test
{
	foreach (sh : (String[]) { "bash", "zsh", "fish", "powershell" }) test::eq(c3ro::tcompletion_script(sh).contains("outdated"), true);
	test::eq(c3ro::tcompletion_script("tcsh"), "");
}
