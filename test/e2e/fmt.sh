#!/usr/bin/env bash
# End-to-end checks of `c3ro fmt` (REQ-CLI-006): c3fmt from PATH, sources only, "fmt" settings, --check, workspaces.
# Usage: test/e2e/fmt.sh <path to c3ro>
set -eu
c3ro="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work="$(mktemp -d)"
# Windows: a C:/ path that native programs (c3ro, c3c, git) understand too
[ "${OS:-}" != Windows_NT ] || work="$(cygpath -m "$work")"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$work"

"$c3ro" -q new demo --vcs none
cd demo
printf 'module demo;\nfn int two(){return 2;}\n' > src/two.c3
printf 'not C3 at all {{{\n' > src/notes.txt
mkdir -p other && printf 'module other;\nfn int three(){return 3;}\n' > other/three.c3

out=$("$c3ro" fmt --check 2>&1) && fail "--check passed with an unformatted file"
echo "$out" | grep -q 'src/two.c3' || fail "--check did not name the file: $out"
echo "$out" | grep -q '1 of 3 files are not formatted' || fail "--check count (new's files are formatted): $out"

out=$("$c3ro" fmt 2>&1) || fail "fmt: $out"
echo "$out" | grep -q 'Formatted *src/two.c3' || fail "fmt did not list the file: $out"
echo "$out" | grep -q 'formatted 1 of 3 files' || fail "fmt count: $out"
grep -q '^fn int two()$' src/two.c3 || fail "not formatted: $(cat src/two.c3)"
grep -q '{{{' src/notes.txt || fail "a file that is not C3 was touched"
grep -q '{return 3;}' other/three.c3 || fail "a file outside the sources was touched"
"$c3ro" fmt --check >/dev/null 2>&1 || fail "--check after fmt"
"$c3ro" fmt 2>&1 | grep -q '3 files already formatted' || fail "second fmt"

# "fmt" in c3ro.json becomes c3fmt's settings and survives c3ro rewriting c3ro.json
printf '{\n  "fmt": { "use_tabs": false, "indent_width": 2 },\n  "dependencies": {}\n}\n' > c3ro.json
"$c3ro" -q fmt || fail "fmt with settings"
grep -q '^  return 2;$' src/two.c3 || fail "settings not used: $(cat src/two.c3)"
(cd .. && "$c3ro" -q new lib2 --kind source-lib --vcs none)
"$c3ro" -q add ../lib2
grep -q '"fmt": { "indent_width": 2, "use_tabs": false }' c3ro.json || fail "fmt not kept: $(cat c3ro.json)"
printf '{\n  "fmt": { "use_tabs": [] }\n}\n' > c3ro.json
out=$("$c3ro" fmt 2>&1) && fail "a list as a setting accepted"
echo "$out" | grep -q '"use_tabs" must be a string, an integer or a boolean' || fail "bad setting: $out"
printf '{ "dependencies": {} }\n' > c3ro.json

out=$(C3FMT="$work/missing-c3fmt" "$c3ro" fmt 2>&1) && fail "fmt without c3fmt"
echo "$out" | grep -q "could not run" || fail "missing c3fmt: $out"

# .c3fmt files are not read
printf 'use_tabs: false\n' > .c3fmt
out=$("$c3ro" fmt 2>&1) || fail "fmt with .c3fmt: $out"
echo "$out" | grep -q '.c3fmt is not read' || fail ".c3fmt not warned: $out"
grep -q '^	return 2;$' src/two.c3 || fail ".c3fmt used: $(cat src/two.c3)"
rm .c3fmt

# a workspace: every member from the root, one with -p; settings of a member are ignored with a warning
cd "$work"
"$c3ro" -q new ws --kind workspace --vcs none
cd ws
"$c3ro" -q new apps/one --vcs none
"$c3ro" -q new libs/two --kind source-lib --vcs none
printf 'module one;\nfn int f(){return 1;}\n' > apps/one/src/f.c3
printf 'module two;\nfn int g(){return 2;}\n' > libs/two/src/g.c3
printf '{\n  "fmt": { "use_tabs": false },\n  "dependencies": {}\n}\n' > libs/two/c3ro.json
out=$("$c3ro" fmt -p one 2>&1) || fail "fmt -p: $out"
echo "$out" | grep -q 'apps/one/src/f.c3' || fail "fmt -p did not show the path from the root: $out"
grep -q '{return 2;}' libs/two/src/g.c3 || fail "fmt -p touched another member"
out=$("$c3ro" fmt 2>&1) || fail "fmt in a workspace: $out"
echo "$out" | grep -q 'libs/two/c3ro.json: fmt ignored' || fail "member settings not warned: $out"
grep -q '^	return 2;$' libs/two/src/g.c3 || fail "member settings used: $(cat libs/two/src/g.c3)"
echo "fmt e2e ok"
