#!/usr/bin/env bash
# REQ-UI-006 snapshots: the output of `new`, `build`, `add` and a compile error, with colors and with
# NO_COLOR, compared with test/snapshots/. Timings are replaced by 0.00s and Windows' .exe is dropped.
# Usage: test/e2e/snapshots.sh <path to c3ro>; UPDATE_SNAPSHOTS=1 rewrites the expected files.
set -eu
c3ro="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
snapshots="$(cd "$(dirname "$0")/../snapshots" && pwd)"
work="$(mktemp -d)"
# Windows: a C:/ path that native programs (c3ro, c3c, git) understand too
[ "${OS:-}" != Windows_NT ] || work="$(cygpath -m "$work")"
trap 'rm -rf "$work"' EXIT
export COLUMNS=80 C3RO_CACHE="$work/cache"
unset FORCE_COLOR NO_COLOR
failed=0

# check <name> <mode> <command...>: run in the current directory, compare with <name>.<mode>.txt
check() {
	name=$1 mode=$2
	shift 2
	if [ "$mode" = color ]; then
		out=$(FORCE_COLOR=1 "$@" 2>&1 || true)
	else
		out=$(NO_COLOR=1 "$@" 2>&1 || true)
	fi
	out=$(printf '%s\n' "$out" | sed -E 's/[0-9]+\.[0-9]{2}s/0.00s/g; s/\.exe$//')
	file="$snapshots/$name.$mode.txt"
	if [ "${UPDATE_SNAPSHOTS:-}" = 1 ]; then
		printf '%s\n' "$out" > "$file"
	elif ! printf '%s\n' "$out" | diff -u "$file" - >&2; then
		echo "FAIL: snapshot $name.$mode differs" >&2
		failed=1
	fi
}

for mode in color plain; do
	rm -rf "$work/$mode"
	mkdir -p "$work/$mode"
	cd "$work/$mode"
	"$c3ro" -q new util --kind source-lib --vcs none
	check new "$mode" "$c3ro" new demo --vcs none
	cd demo
	check build "$mode" "$c3ro" build
	check add "$mode" "$c3ro" add ../util
	printf 'module demo;\nfn void main()\n{\n\tint x = "text";\n}\n' > src/main.c3
	check error "$mode" "$c3ro" build
done
[ "$failed" = 0 ] || exit 1
echo "snapshots e2e ok"
