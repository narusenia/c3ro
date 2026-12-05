<* `x <task>` (REQ-CLI-010): commands named in c3ro.json's "tasks". *>
module c3ro;
import std::io, std::os::env, std::collections::list;
import c3ro::ui, c3ro::manifest, c3ro::recipe, c3ro::toolchain, c3ro::sys;

<* `word` quoted for the shell that runs string tasks. Temp memory. *>
fn String tshell_quote(String word) @local
{
	if (env::WIN32) return !word.len || word.contains(" ") || word.contains("\t") ? string::tformat("\"%s\"", word) : word;
	return string::tformat("'%s'", word.treplace("'", "'\\''"));
}

<* cmd cannot be given these safely inside an argument (it expands or acts on them even in quotes). *>
fn bool cmd_special(String word) @local
{
	foreach (c : word)
	{
		switch (c)
		{
			case '"':
			case '&':
			case '|':
			case '<':
			case '>':
			case '^':
			case '%':
			case '!':
			case '(':
			case ')': return true;
		}
	}
	return false;
}

fn int cmd_task(App* app, String name, String[] args)
{
	Scope s;
	defer s.free();
	if (!open_scope(app, &s)) return 1;
	// the package the command runs in (or -p), then the root
	sz pkg = app.member.len ? s.chosen[0] : s.current >= 0 ? s.current : 0;
	TaskDef* found;
	sz at = pkg;
	foreach (sz i : (sz[]) { pkg, 0 })
	{
		foreach (&t : s.manifests[i].tasks) if (!found && t.name == name) found = t;
		if (found)
		{
			at = i;
			break;
		}
	}
	if (!name.len || !found)
	{
		if (name.len) app.ui.error(string::tformat("no task named '%s'", name));
		List{String} all;
		all.tinit();
		foreach (i : (sz[]) { pkg, 0 })
		{
			foreach (t : s.manifests[i].tasks)
			{
				if (!all.contains(t.name)) io::printfn("%-16s %s", t.name, t.list ? string::tjoin(t.value.tsplit("\n"), " ") : t.value);
				all.push(t.name);
			}
			if (pkg == 0) break;
		}
		if (!all.len()) app.ui.hint("name commands in c3ro.json: \"tasks\": { \"gen\": [ \"c3c\", \"compile-run\", \"tools/gen.c3\" ] }");
		return name.len ? 1 : 0;
	}
	Project* p = &s.projects[at];
	// a task may run c3ro itself, which needs the project lock
	s.unlock();
	if (!found.list && found.value.starts_with("lua:"))
	{
		String file = found.value[4..];
		String abs = sys::is_abs(file) ? file : string::tformat("%s/%s", p.root, file);
		app.ui.command({ "lua", file });
		// .c3ro/ is the root's only, also in a workspace member (REQ-WS-002)
		String out = s.root().root.tconcat("/.c3ro/task");
		if (catch recipe::run_task(abs, sys::is_abs(file) ? file : p.tshown(file), p.root, out, args, recipe::ttarget(), ""))
		{
			app.ui.error(string::tformat("task %s failed:\n%s", name, recipe::last_error));
			return 1;
		}
		return 0;
	}
	List{String} argv;
	argv.tinit();
	if (found.list)
	{
		argv.push_all(found.value.tsplit("\n"));
		argv.push_all(args);
	}
	else
	{
		if (env::WIN32)
		{
			foreach (a : args)
			{
				if (!cmd_special(a)) continue;
				app.ui.error(string::tformat("'%s' cannot be passed to cmd safely", a));
				app.ui.hint("write the task as a list of words, which runs without a shell");
				return 2;
			}
		}
		DString line = dstring::temp();
		line.append(found.value);
		foreach (a : args) line.appendf(" %s", tshell_quote(a));
		argv.push_all(env::WIN32 ? { "cmd", "/c", line.str_view() } : { "sh", "-c", line.str_view() });
	}
	app.ui.command(argv.array_view());
	String cwd = sys::tcwd() ?? ".";
	if (catch path::chdir(path::tnew(p.root)!!))
	{
		app.ui.error(string::tformat("cannot enter %s", p.root));
		return 1;
	}
	defer (void)path::chdir(path::tnew(cwd)!!);
	int? rc = toolchain::run_inherit(argv.array_view());
	if (catch rc)
	{
		app.ui.error(string::tformat("cannot run task %s ('%s')", name, argv[0]));
		return 1;
	}
	return rc;
}
