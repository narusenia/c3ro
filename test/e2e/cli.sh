#!/usr/bin/env bash
# End-to-end checks of the c3ro binary (REQ-CLI, REQ-OPS-003). Usage: test/e2e/cli.sh <path to c3ro>
set -eu
c3ro="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work="$(mktemp -d)"
# Windows: a C:/ path that native programs (c3ro, c3c, git) understand too
[ "${OS:-}" != Windows_NT ] || work="$(cygpath -m "$work")"
trap 'rm -rf "$work"' EXIT
esc=$(printf '\033')
fail() { echo "FAIL: $*"; exit 1; }
has_esc() { case "$1" in *"$esc"*) return 0;; esac; return 1; }

cd "$work"
"$c3ro" --version | grep -q '^c3ro .*(Lua 5\.4\.' || fail "--version"
"$c3ro" --help | grep -q 'Commands' || fail "--help"
if "$c3ro" frob 2>/dev/null; then fail "unknown command should fail"; fi

"$c3ro" -q new demo --vcs none || fail "new"
"$c3ro" -q new demo --vcs none 2>/dev/null && fail "new over a non-empty directory"
"$c3ro" -q new Bad 2>/dev/null && fail "invalid name accepted"
cd demo
[ -f project.json ] && [ -f c3ro.json ] && [ -f src/main.c3 ] && [ -f test/demo_test.c3 ] || fail "new layout"

out=$("$c3ro" -q run) || fail "run"
[ "$out" = "Hello from demo!" ] || fail "run output: $out"
mkdir -p sub && (cd sub && "$c3ro" -q build) || fail "build from a subdirectory"
out=$("$c3ro" -q test 2>&1) || fail "test"
echo "$out" | grep -q "^Test Result: PASSED" || fail "-q test hid the result: $out"
[ "$(echo "$out" | wc -l | tr -d " ")" = 1 ] || fail "-q test printed more than the result: $out"
out=$("$c3ro" -v build -O2 2>&1) || fail "build -O2"
echo "$out" | grep -q 'build.* -O2' || fail "-O2 not passed to c3c: $out"
out=$("$c3ro" -q run -Os) || fail "run -Os"
[ "$out" = "Hello from demo!" ] || fail "run -Os output: $out"
"$c3ro" -v test -O1 2>&1 | grep -q 'test.* -O1' || fail "-O1 not passed to c3c test"
"$c3ro" -v test -- --test-show-output 2>&1 | grep -q 'c3c test --test-show-output' || fail "runner options not passed to c3c test"
"$c3ro" fmt -O2 2>/dev/null && fail "-O2 accepted by fmt"

# the host's target: passed to c3c when its default target is another one, and accepted by run and test
case "$(uname -s)" in Darwin) host_os=macos ;; Linux) host_os=linux ;; *) host_os=windows ;; esac
case "$(uname -m)" in arm64 | aarch64) host=$host_os-aarch64 ;; *) host=$host_os-x64 ;; esac
"$c3ro" -v build 2>&1 | grep -q -- '--target' && fail "--target passed to a c3c that defaults to the host"
[ "$("$c3ro" -q run --target "$host")" = "Hello from demo!" ] || fail "run --target $host"
"$c3ro" -q test --target "$host" >/dev/null 2>&1 || fail "test --target $host"
if [ "$host_os" != windows ]; then
	"$c3ro" -q build --target "$host" || fail "build --target $host"
	[ -x "build/$host/demo" ] || fail "build --target $host did not write build/$host/demo"
fi
out=$("$c3ro" fmt --target "$host" 2>&1) && fail "fmt accepted --target"
echo "$out" | grep -q -- '--target works with build, check, run and test only' || fail "fmt --target: $out"
other_target=linux-x64; [ "$host" = linux-x64 ] && other_target=linux-aarch64
out=$("$c3ro" run --target "$other_target" 2>&1) && fail "run accepted a cross target"
echo "$out" | grep -q 'is a cross build' || fail "run --target $other_target: $out"
if [ "$host_os" != windows ]; then
	other=x86_64-unknown-linux-gnu
	[ "$host" = linux-x64 ] && other=aarch64-unknown-linux-gnu
	real_c3c=$(command -v c3c)
	printf '#!/bin/sh\nif [ "$1" = --version ]; then "%s" --version | sed "s/^LLVM default target:.*/LLVM default target: %s/"; else exec "%s" "$@"; fi\n' "$real_c3c" "$other" "$real_c3c" > "$work/c3c-other"
	chmod +x "$work/c3c-other"
	out=$(C3C="$work/c3c-other" "$c3ro" -v build 2>&1) || fail "build with a c3c for another default target: $out"
	echo "$out" | grep -q -- "--target $host" || fail "--target $host not passed: $out"
fi
[ -z "$("$c3ro" -q build 2>&1)" ] || fail "-q build printed something"
cp c3ro.json c3ro.json.bak
sed -i.tmp 's|^{|{ "frob": 1,|' c3ro.json
out=$("$c3ro" build 2>&1) && fail "unknown c3ro.json key accepted"
echo "$out" | grep -q 'unknown key "frob"; c3ro .* does not know it, so the file may need a newer c3ro' || fail "unknown key message: $out"
mv c3ro.json.bak c3ro.json && rm -f c3ro.json.tmp
if [ "$(uname)" = Darwin ]; then
	# the C file is built for a newer macOS than c3c links for, so ld warns; -q still shows it
	mkdir csrc && printf 'int one(void) { return 1; }\n' > csrc/one.c
	cp project.json project.json.bak
	sed -i '' 's|"sources": \[|"c-sources": [ "csrc/one.c" ], "cflags": "-mmacosx-version-min=26.0",\n  "sources": [|' project.json
	"$c3ro" -q build 2>&1 | grep -q 'ld: warning' || fail "-q hid the linker warning"
	mv project.json.bak project.json && rm -r csrc
fi
if [ "${OS:-}" != Windows_NT ]; then
	# a warning that also looks like a line c3ro hides (`library '`) is still shown
	printf '#!/bin/sh\necho "ld: warning: library '"'"'foo'"'"' was built for a newer platform"\nexec c3c "$@"\n' > "$work/c3c-warns"
	chmod +x "$work/c3c-warns"
	C3C="$work/c3c-warns" "$c3ro" -q build 2>&1 | grep -q "library 'foo' was built" || fail "-q hid a warning about a library"
	# and a linker error about a library is not taken for c3c's "library '...' created."
	printf '#!/bin/sh\n[ "$1" = --version ] && exec c3c "$@"\necho "ld: library '"'"'nope'"'"' not found"\nexit 1\n' > "$work/c3c-ld-fails"
	chmod +x "$work/c3c-ld-fails"
	C3C="$work/c3c-ld-fails" "$c3ro" build 2>&1 | grep -q "library 'nope' not found" || fail "the linker error was hidden"
fi

err=$("$c3ro" build 2>&1 >/dev/null) || fail "build"
has_esc "$err" && fail "piped status has escape sequences"
err=$(FORCE_COLOR=1 "$c3ro" build 2>&1 >/dev/null) || fail "build with FORCE_COLOR"
has_esc "$err" || fail "FORCE_COLOR status has no escape sequences"

sed -i.bak 's/io::printfn/io::println/' src/main.c3
if err=$(NO_COLOR=1 FORCE_COLOR=1 "$c3ro" build 2>&1); then fail "broken build succeeded"; fi
has_esc "$err" && fail "NO_COLOR error output has escape sequences"
echo "$err" | grep -q '\[ERROR\] src/main.c3:6:2' || fail "error location: $err"
echo "$err" | grep -q '│     io::println' || fail "error excerpt: $err"
mv src/main.c3.bak src/main.c3

sed -i.bak 's/, 5);/, 6);/' test/demo_test.c3
if "$c3ro" -q test >/dev/null 2>&1; then fail "failing test passed"; fi
mv test/demo_test.c3.bak test/demo_test.c3

mkdir gone && (cd gone && rmdir ../gone && { "$c3ro" build >/dev/null 2>&1; [ $? -eq 1 ]; }) || fail "build in a deleted directory must fail cleanly"
(mkdir gone && cd gone && rmdir ../gone && { "$c3ro" init >/dev/null 2>&1; [ $? -eq 1 ]; }) || fail "init in a deleted directory must fail cleanly"

"$c3ro" -q clean || fail "clean"
[ ! -d build ] || fail "clean left build/"
# an output that is a link: clean must not follow it out of the project
if [ "${OS:-}" != Windows_NT ]; then
	mkdir -p "$work/elsewhere" && touch "$work/elsewhere/keep"
	ln -s "$work/elsewhere" build
	out=$("$c3ro" clean 2>&1) && fail "clean of a linked output passed"
	echo "$out" | grep -q 'goes through a link' || fail "linked output: $out"
	[ -f "$work/elsewhere/keep" ] || fail "clean deleted through a link"
	rm build
fi

# run gives the project lock up once the program runs: another c3ro next to it does not wait for the program
# (fetch takes the lock too; a build would rewrite the running program, which Windows refuses)
cd "$work"
"$c3ro" -q new waits --vcs none
cd waits
printf 'module waits;\nimport std::io;\nfn int main(String[] args)\n{\n\t(void)io::treadline();\n\treturn 0;\n}\n' > src/main.c3
"$c3ro" -q build || fail "build of a program that waits"
(sleep 10; echo done) | "$c3ro" -q run >/dev/null 2>&1 & running=$!
sleep 3
start=$(date +%s)
"$c3ro" -q fetch || fail "fetch next to a running program"
[ $(( $(date +%s) - start )) -lt 6 ] || fail "fetch waited for a running program"
wait "$running" || fail "run of a program that waits"

# new with an absolute path creates it there, not below the current directory
mkdir -p "$work/elsewhere2" && cd "$work/elsewhere2"
"$c3ro" -q new "$work/absproj" --vcs none || fail "new with an absolute path"
[ -f "$work/absproj/project.json" ] || fail "new with an absolute path did not create it there"
# a workspace needs no module name, and --mise works for it
"$c3ro" -q new my-ws --kind workspace --vcs none --mise || fail "new workspace with a dash and --mise"
[ -f my-ws/mise.toml ] || fail "new workspace ignored --mise"
mkdir init-ws && (cd init-ws && "$c3ro" -q init --kind workspace) || fail "init --kind workspace in a dir with a dash"
# init in a project that c3c made: only c3ro's files are added, and it builds as c3c built it
cd "$work"
c3c init plainc3c >/dev/null || fail "c3c init"
cd plainc3c
before=$(cksum < project.json)
out=$("$c3ro" init --vcs none 2>&1) || fail "init in a c3c project: $out"
[ -f c3ro.json ] || fail "init in a c3c project wrote no c3ro.json"
[ "$(cksum < project.json)" = "$before" ] || fail "init changed c3c's project.json"
grep -qx '/.c3ro/' .gitignore || fail "init did not ignore .c3ro/"
"$c3ro" -q build || fail "build of the c3c project"
out=$("$c3ro" init 2>&1) && fail "a second init passed"
echo "$out" | grep -q 'c3ro.json already exists' || fail "second init: $out"
# check: c3c checks without writing output (REQ-CLI-008)
cd "$work"
"$c3ro" -q new checked --vcs none
cd checked
out=$("$c3ro" check 2>&1) || fail "check: $out"
echo "$out" | grep -q 'Checking' || fail "check status: $out"
[ ! -e build/checked ] && [ ! -e build/checked.exe ] || fail "check wrote a program"
sed -i.bak 's/io::printfn/io::println/' src/main.c3 && rm src/main.c3.bak
out=$("$c3ro" check 2>&1) && fail "check of a broken source passed"
echo "$out" | grep -q '\[ERROR\] src/main.c3' || fail "check error: $out"
# completions (REQ-CLI-009): bash finds commands, options and subcommands
out=$(bash -c 'eval "$("$0" completions bash)"; COMP_WORDS=(c3ro out); COMP_CWORD=1; _c3ro; echo "${COMPREPLY[*]}"; COMP_WORDS=(c3ro build --off); COMP_CWORD=2; _c3ro; echo "${COMPREPLY[*]}"' "$c3ro") || fail "bash completions"
[ "$out" = "$(printf 'outdated\n--offline')" ] || fail "bash completions: $out"
rc=0; "$c3ro" completions tcsh >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "completions tcsh: exit $rc"
# x: tasks of c3ro.json (REQ-CLI-010): a command list, a shell line, a Lua script; args after --
cd "$work"
"$c3ro" -q new tasked --vcs none
cd tasked
mkdir tools
cat > tools/stamp.lua <<'EOF'
local f = io.open("stamp.txt", "w"); f:write(table.concat(c3ro.args, ","), " ", c3ro.target.os); f:close()
c3ro.run("git", { "--version" })
EOF
printf 'error("boom")\n' > tools/fail.lua
printf '{\n  "tasks": {\n    "ver": [ "git", "--version" ],\n    "greet": "echo hi",\n    "stamp": "lua:tools/stamp.lua",\n    "boom": "lua:tools/fail.lua",\n    "inner": [ "%s", "-q", "build" ]\n  },\n  "dependencies": {}\n}\n' "$c3ro" > c3ro.json
"$c3ro" -q x ver | grep -q '^git version' || fail "task with a command list"
[ "$("$c3ro" -q x greet -- there two)" = "hi there two" ] || fail "shell task with args: $("$c3ro" -q x greet -- there two)"
# sh gets a quoted word as one; cmd's echo shows the quotes, so this is checked off Windows
if [ "${OS:-}" != Windows_NT ]; then
	[ "$("$c3ro" -q x greet -- "two  words")" = "hi two  words" ] || fail "shell task with a quoted arg: $("$c3ro" -q x greet -- "two  words")"
fi
out=$("$c3ro" -q x stamp -- a b) || fail "lua task: $out"
echo "$out" | grep -q '^git version' || fail "lua task output: $out"
grep -Eq '^a,b (macos|linux|windows)$' stamp.txt || fail "lua task args: $(cat stamp.txt)"
out=$("$c3ro" x boom 2>&1) && fail "a failing lua task passed"
echo "$out" | grep -q 'boom' || fail "lua task error: $out"
mkdir -p sub && (cd sub && "$c3ro" -q x inner) || fail "a task that runs c3ro (the lock is given up)"
[ -e build/tasked ] || [ -e build/tasked.exe ] || fail "inner build did not run in the project"
[ "$("$c3ro" -q x greet there -- two)" = "hi there two" ] || fail "task args before and after --: $("$c3ro" -q x greet there -- two)"
"$c3ro" -q x | grep -q '^greet  *echo hi$' || fail "task list: $("$c3ro" -q x)"
out=$("$c3ro" build --exclude x 2>&1) && fail "--exclude outside a workspace passed"
echo "$out" | grep -q -- '--exclude works inside a workspace only' || fail "--exclude outside: $out"
out=$("$c3ro" x nope 2>&1) && fail "an unknown task passed"
echo "$out" | grep -q "no task named 'nope'" || fail "unknown task: $out"
(cd .. && "$c3ro" -q new tlib --kind source-lib --vcs none)
"$c3ro" -q add ../tlib || fail "add next to tasks"
grep -q '"greet": "echo hi"' c3ro.json && grep -q '"ver": \[ "git", "--version" \]' c3ro.json || fail "add dropped the tasks: $(cat c3ro.json)"
echo "e2e ok"
