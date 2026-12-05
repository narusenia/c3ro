#!/usr/bin/env bash
# REQ-UI-003 end to end: in a pseudo terminal, the progress lines (two dependencies at once, a recipe's
# output, a notice printed while they run) end as the same text as without a terminal.
# Usage: test/e2e/tty.sh <path to c3ro>
set -eu
c3ro="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work="$(mktemp -d)"
# Windows: a C:/ path that native programs (c3ro, c3c, git) understand too
[ "${OS:-}" != Windows_NT ] || work="$(cygpath -m "$work")"
trap 'rm -rf "$work"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
fail() { echo "FAIL: $*"; exit 1; }
cd "$work"

# slow: a recipe that prints for a while; owned: brings its own recipe, which c3ro announces
mkdir -p slow/c3 owned/c3
printf 'module slow;\nfn int one() => 1;\n' > slow/c3/slow.c3
printf 'module owned;\nfn int two() => 2;\n' > owned/c3/owned.c3
printf 'return { provides = "owned", sources = { "c3/**" } }\n' > owned/c3ro.build.lua
for d in slow owned; do (cd $d && git init -q -b main && git add -A && git commit -qm init); done
"$c3ro" -q new app --vcs none
mkdir app/recipes
cat > app/recipes/slow.lua <<'EOF'
c3ro.run("sh", { "-c", "for i in 1 2 3 4; do echo step $i; sleep 0.2; done" })
return { provides = "slow", sources = { "c3/**" } }
EOF
printf '{\n  "recipes": { "policy": "allow" },\n  "dependencies": {\n    "slow": { "git": "file://%s/slow", "branch": "main" },\n    "owned": { "git": "file://%s/owned", "branch": "main" }\n  }\n}\n' "$work" "$work" > app/c3ro.json

# the final screen of a terminal that received the bytes in $1
render() {
	python3 -I - "$1" <<'EOF'
import re, sys
# BSD script echoes the end of its stdin as "^D" and two backspaces
data = open(sys.argv[1], "rb").read().decode("utf-8", "replace").replace("^D\b\b", "")
lines, row, col, i = [[]], 0, 0, 0
while i < len(data):
    m = re.match(r"\x1b\[([0-9;]*)([A-Za-z])", data[i:])
    if m:
        arg, cmd = m.groups()
        if cmd == "K":
            lines[row] = [] if arg == "2" else lines[row][:col]
        elif cmd == "A":
            row = max(0, row - int(arg or 1))
        i += m.end()
        continue
    c = data[i]
    i += 1
    if c == "\r":
        col = 0
    elif c == "\n":
        row, col = row + 1, 0
        while len(lines) <= row:
            lines.append([])
    elif c >= " ":
        line = lines[row]
        line.extend(" " * (col - len(line)))
        line[col:col + 1] = [c]
        col += 1
# util-linux script writes these into the file even with -q
text = ["".join(l).rstrip() for l in lines]
text = [t for t in text if not t.startswith(("Script started on", "Script done on"))]
print("\n".join(text).strip("\n"))
EOF
}
normalize() { sed 's/[[:space:]]*$//' | sed '/./,$!d'; }

cd app
cp project.json "$work/project.json"
if script --version >/dev/null 2>&1; then
	C3RO_CACHE="$work/cache-tty" script -q -e -c "'$c3ro' fetch" "$work/tty.raw" </dev/null >/dev/null || fail "fetch in a terminal"
else
	C3RO_CACHE="$work/cache-tty" script -q "$work/tty.raw" "$c3ro" fetch </dev/null >/dev/null || fail "fetch in a terminal"
fi
grep -q $'\e\\[1A' "$work/tty.raw" || fail "no multi-line redraw in the terminal"
grep -q 'step [1-4]' "$work/tty.raw" || fail "the recipe's output was not shown while it ran"
render "$work/tty.raw" | normalize > "$work/tty.txt"
rm -rf .c3ro c3ro.lock
cp "$work/project.json" project.json
C3RO_CACHE="$work/cache-pipe" "$c3ro" fetch 2>&1 | normalize > "$work/pipe.txt" || fail "fetch without a terminal"
grep -q 'running .*/c3ro.build.lua from owned' "$work/pipe.txt" || fail "no notice: $(cat "$work/pipe.txt")"
grep -q 'slow .*recipe' "$work/pipe.txt" && grep -q 'owned .*recipe' "$work/pipe.txt" || fail "task lines: $(cat "$work/pipe.txt")"
# cache paths differ between the two runs
sed -i.bak 's/cache-tty/cache-X/' "$work/tty.txt"
sed -i.bak 's/cache-pipe/cache-X/' "$work/pipe.txt"
diff "$work/pipe.txt" "$work/tty.txt" || fail "the terminal ended with different text than the pipe"
echo "tty e2e ok"
