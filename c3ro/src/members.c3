<* Building and testing several workspace members: in parallel, then their output in order (REQ-WS-003). *>
module c3ro;
import std::io, std::os, std::math, std::thread, std::time::clock, std::collections::list;
import cubiq, c3ro::ui, c3ro::project, c3ro::toolchain;

enum MemberStep
{
	BUILD,
	TEST,
}

<* One member's c3c run on its own thread; its lines are shown when every run has ended. *>
struct MemberRun
{
	Project* p;
	String[] args; // the main thread's temp memory, alive until the runs are shown
	List{String} lines; // heap
	int code; // -1: c3c could not start
	double secs;
	bool ran;
	bool skipped; // a member it depends on failed
	bool threaded; // `thread` was started
	int level; // 0, or 1 + the highest level of the chosen members it depends on
	Thread thread;
}

fn void collect_line(void* ctx, String line) @local
{
	List{String}* lines = ctx;
	lines.push(line.copy(mem));
}

fn void MemberRun.execute(&self)
{
	Clock c = clock::now();
	int? code = toolchain::run_lines(tc3c_argv(self.p, self.args), &collect_line, &self.lines);
	self.code = code ?? -1;
	self.secs = c.mark().to_sec();
	self.ran = true;
}

fn int member_thread(void* arg) @local
{
	MemberRun* r = arg;
	// only the main thread gets a temp allocator by itself
	@pool_init(mem, 64 * 1024)
	{
		r.execute();
	};
	return 0;
}

fn String step_verb(MemberStep step) @local => step == BUILD ? (check_only ? "Checking" : "Compiling") : "Testing";

<*
 Build or test the chosen packages of `s`. One at a time when there is one (output as it comes) or with
 `-j 1`; else up to `-j` at once, each line showing its progress, then each one's output in order. A member
 starts after the members it depends on (building a library repacks the .c3l its users read). The first
 failure stops further members unless `--keep-going`; the result is the first failure's code.
*>
fn int run_members(App* app, Scope* s, MemberStep step, String target, String[] extra)
{
	int jobs = app.jobs > 0 ? app.jobs : math::min(os::num_cpu(), 8);
	List{String} failed;
	failed.tinit();
	int first;
	if (s.chosen.len() == 1 || jobs <= 1)
	{
		List{sz} bad; // failed or skipped: the members that depend on them are skipped, as in parallel
		bad.tinit();
		foreach (i : s.chosen)
		{
			Project* p = &s.projects[i];
			bool skip;
			foreach (d : bad) if (s.depends_on(i, d)) skip = true;
			if (skip)
			{
				bad.push(i);
				failed.push(string::tformat("%s (skipped)", tdisplay_name(p, target)));
				continue;
			}
			int code;
			if (step == BUILD)
			{
				code = build_target(app, p, target, true);
			}
			else
			{
				Clock c = clock::now();
				app.ui.step("Testing", tdisplay_name(p, ""));
				code = test_done(app, run_c3c(app, p, ttest_args(p, extra)), c.mark().to_sec());
			}
			if (code == 0) continue;
			if (!first) first = code;
			bad.push(i);
			failed.push(tdisplay_name(p, target));
			if (!app.keep_going) break;
		}
		report_failed(app, s, failed.array_view());
		return first;
	}
	List{MemberRun} runs;
	runs.init(mem);
	defer
	{
		foreach (&r : runs)
		{
			foreach (l : r.lines) l.free(mem);
			r.lines.free();
		}
		runs.free();
	}
	List{String} labels;
	labels.tinit();
	foreach (i : s.chosen)
	{
		Project* p = &s.projects[i];
		MemberRun r = { .p = p, .args = step == BUILD ? tbuild_args(p, target) : ttest_args(p, extra) };
		r.lines.init(mem);
		runs.push(r);
		labels.push(string::tformat("%-9s  %s", step_verb(step), tdisplay_name(p, target)));
	}
	// levels: chosen is in dependency order, so a member's dependencies have their level already.
	// c3c opens every .c3l in .c3ro/deps, used or not, so a library member rewriting its .c3l must build
	// alone: library members get one level each, first, and the other members come after them
	int top;
	int libs;
	if (step == BUILD)
	{
		foreach (&r : runs) if (r.p.libraries.len()) r.level = libs++;
	}
	foreach (k, &r : runs)
	{
		if (step == BUILD && r.p.libraries.len())
		{
			top = math::max(top, r.level);
			continue;
		}
		r.level = libs;
		for (sz d = 0; d < k; d++)
		{
			if (s.depends_on(s.chosen[k], s.chosen[d])) r.level = math::max(r.level, runs[d].level + 1);
		}
		top = math::max(top, r.level);
	}
	Tasks tasks;
	bool live = app.ui.normal() && app.ui.verbosity != VERBOSE;
	if (live) tasks.start(&app.ui.term, labels.array_view(), "  ", ui::green());
	bool stop;
	for (int level = 0; level <= top && !stop; level++)
	{
		List{sz} ready;
		ready.tinit();
		foreach (k, &r : runs)
		{
			if (r.level != level) continue;
			for (sz d = 0; d < k; d++)
			{
				if (s.depends_on(s.chosen[k], s.chosen[d]) && (runs[d].skipped || runs[d].code != 0)) r.skipped = true;
			}
			if (r.skipped)
			{
				if (live) tasks.done(k, "-", ui::dim());
				continue;
			}
			ready.push(k);
		}
		for (sz start = 0; start < ready.len() && !stop; start += jobs)
		{
			sz end = math::min(start + jobs, ready.len());
			for (sz n = start; n < end; n++)
			{
				MemberRun* r = &runs[ready[n]];
				if (catch r.thread.create(&member_thread, r))
				{
					r.execute();
					continue;
				}
				r.threaded = true;
			}
			for (sz n = start; n < end; n++)
			{
				sz k = ready[n];
				if (runs[k].threaded) (void)runs[k].thread.join();
				if (live) tasks.done(k, runs[k].code == 0 ? "✓" : "✗", runs[k].code == 0 ? ui::green() : ui::red());
				if (runs[k].code != 0 && !app.keep_going) stop = true;
			}
		}
	}
	if (live) tasks.finish();
	foreach (&r : runs)
	{
		if (r.skipped) failed.push(string::tformat("%s (skipped)", tdisplay_name(r.p, target)));
		if (!r.ran) continue;
		Project* p = r.p;
		app.ui.step(step_verb(step), tdisplay_name(p, target), step == BUILD ? string::tformat("(%s)", p.opt) : "");
		int code = replay_c3c(app, p, r.args, r.lines.array_view(), r.code);
		code = step == BUILD ? build_done(app, p, target, code, r.secs, true) : test_done(app, code, r.secs);
		if (code == 0) continue;
		if (!first) first = code;
		failed.push(tdisplay_name(p, target));
	}
	report_failed(app, s, failed.array_view());
	return first;
}

<* After several members: which failed, when it was more than one or others still ran. *>
fn void report_failed(App* app, Scope* s, String[] failed) @local
{
	if (s.chosen.len() < 2 || !failed.len) return;
	app.ui.error(string::tformat("failed: %s", string::tjoin(failed, ", ")));
	if (!app.keep_going) app.ui.hint("--keep-going builds the other members too");
}
