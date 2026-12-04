#!/usr/bin/env bash
# REQ-UI-005 end to end: `c3ro new` without a name asks in a pseudo terminal; Ctrl-C cancels and the
# terminal mode is restored; without a terminal it fails at once.
# Usage: test/e2e/prompts.sh <path to c3ro>
set -eu
c3ro="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work="$(mktemp -d)"
# Windows: a C:/ path that native programs (c3ro, c3c, git) understand too
[ "${OS:-}" != Windows_NT ] || work="$(cygpath -m "$work")"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$work"

# Run the shell command $2 in a pseudo terminal with the keys read from stdin; the screen goes to $1.
in_tty() {
	if script --version >/dev/null 2>&1; then
		script -q -e -c "$2" "$1" >/dev/null
	else
		script -q "$1" sh -c "$2" >/dev/null
	fi
}
# after c3ro exits, the same terminal must be back in line mode with echo
check_stty="; stty -a | tr ' ' '\\n' | grep -x -e icanon -e echo | sort | tr '\\n' ' '"

(sleep 1; printf 'not valid\r'; sleep 0.5; printf 'my_lib\r'; sleep 0.5; printf 'jj\r'; sleep 0.5; printf 'n') \
	| in_tty "$work/new.raw" "'$c3ro' new $check_stty" || fail "interactive new"
[ -f my_lib/project.json ] || fail "my_lib not created: $(cat -v "$work/new.raw" | tail -5)"
grep -q '"type": "dynamic-lib"' my_lib/project.json || fail "kind from select: $(cat my_lib/project.json)"
[ ! -d my_lib/.git ] || fail "git init despite 'n'"
grep -q 'not a valid\|lower case letters' "$work/new.raw" || fail "invalid name not explained"
grep -q 'echo icanon' "$work/new.raw" || fail "terminal mode not restored after new: $(tail -c 300 "$work/new.raw" | cat -v)"

(sleep 1; printf 'abc\003') | in_tty "$work/cancel.raw" "'$c3ro' new; echo exit=\$? $check_stty" || true
grep -q 'exit=130' "$work/cancel.raw" || fail "Ctrl-C exit code: $(tail -c 300 "$work/cancel.raw" | cat -v)"
grep -q 'echo icanon' "$work/cancel.raw" || fail "terminal mode not restored after Ctrl-C"
[ ! -d abc ] || fail "Ctrl-C still created a project"

# Esc alone cancels at once, without waiting for another key
start=$(date +%s)
(sleep 1; printf 'abc\033'; sleep 4) | in_tty "$work/esc.raw" "'$c3ro' new; echo exit=\$? at=\$(date +%s)" || true
grep -q 'exit=130' "$work/esc.raw" || fail "Esc exit code: $(tail -c 300 "$work/esc.raw" | cat -v)"
at=$(grep -o 'at=[0-9]*' "$work/esc.raw" | cut -d= -f2)
[ $((at - start)) -lt 4 ] || fail "Esc waited for another key"

if "$c3ro" new </dev/null 2>"$work/err.txt"; then fail "new without a terminal should fail"; fi
grep -q 'questions need a terminal' "$work/err.txt" || fail "no-terminal message: $(cat "$work/err.txt")"
echo "prompts e2e ok"
