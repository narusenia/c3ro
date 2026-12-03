#!/usr/bin/env bash
# End-to-end checks of transitive dependencies, conflicts and overrides (REQ-DEP-007), with local git repositories.
# Usage: test/e2e/transitive.sh <path to c3ro>
set -eu
c3ro="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work="$(mktemp -d)"
# Windows: a C:/ path that native programs (c3ro, c3c, git) understand too
[ "${OS:-}" != Windows_NT ] || work="$(cygpath -m "$work")"
trap 'rm -rf "$work"' EXIT
export C3RO_CACHE="$work/cache"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
fail() { echo "FAIL: $*"; exit 1; }
cd "$work"

# lib <name> <body> [dependency spec]: a source-lib git repository tagged v1
lib() {
	"$c3ro" -q new "$1" --kind source-lib --vcs none
	printf 'module %s;\n%s\n' "$1" "$2" > "$1/src/$1.c3"
	printf '.c3ro/\nbuild/\n' > "$1/.gitignore"
	if [ $# -gt 2 ]; then (cd "$1" && "$c3ro" -q add "$3") || fail "setup: $1 add $3"; fi
	(cd "$1" && git init -q -b main && git add -A && git commit -qm v1 && git tag v1)
}

# leaf v1 returns 1, v2 returns 2; mid -> leaf@v1; top -> mid@v1: a three-level chain
lib leaf 'fn int version() => 1;'
(cd leaf && sed -i.bak 's/=> 1/=> 2/' src/leaf.c3 && rm src/leaf.c3.bak && git commit -qam v2 && git tag v2)
lib mid 'import leaf; fn int version() => leaf::version();' "file:///${work#/}/leaf@v1"
lib top 'import mid; fn int version() => mid::version();' "file:///${work#/}/mid@v1"

"$c3ro" -q new app --vcs none
cd app
printf 'module app;\nimport std::io, top;\nfn int main(String[] args)\n{\n\tio::printfn("%%d", top::version());\n\treturn 0;\n}\n' > src/main.c3

"$c3ro" -q add "file:///${work#/}/top@v1" || fail "add top"
grep -q '"name": "leaf".*"requested-by": \[ "mid" \]' c3ro.lock || fail "lock leaf: $(cat c3ro.lock)"
grep -q '"name": "mid".*"requested-by": \[ "top" \]' c3ro.lock || fail "lock mid: $(cat c3ro.lock)"
grep -q '"name": "top".*"requested-by": \[ "(root)" \]' c3ro.lock || fail "lock top: $(cat c3ro.lock)"
grep -q '"dependencies": \[ "leaf", "mid", "top" \]' project.json || fail "project.json: $(cat project.json)"
[ "$("$c3ro" -q run)" = "1" ] || fail "run through the chain"

rm -rf .c3ro
[ "$("$c3ro" -q run)" = "1" ] || fail "restore the chain from the lock"

# leaf@v2 asked for directly differs from mid's leaf@v1
before=$(cat c3ro.json c3ro.lock project.json | cksum)
out=$("$c3ro" add "file:///${work#/}/leaf@v2" 2>&1) && fail "conflict accepted"
echo "$out" | grep -q "different requests for leaf" || fail "no conflict message: $out"
[ "$(echo "$out" | grep -c 'leaf  *git')" = "2" ] || fail "tree does not show both requests: $out"
[ "$(cat c3ro.json c3ro.lock project.json | cksum)" = "$before" ] || fail "a conflict changed files"

# an override settles it
sed -i.bak "s|^}\$|,\"overrides\": { \"leaf\": { \"git\": \"file:///${work#/}/leaf\", \"tag\": \"v2\" } } }|" c3ro.json && rm c3ro.json.bak
"$c3ro" -q add "file:///${work#/}/leaf@v2" || fail "add with an override"
grep -q '"name": "leaf".*"request": "tag:v2".*"requested-by": \[ "(root)", "mid" \]' c3ro.lock || fail "lock after override: $(cat c3ro.lock)"
grep -q '"overrides"' c3ro.json || fail "overrides lost: $(cat c3ro.json)"
[ "$("$c3ro" -q run)" = "2" ] || fail "override not used"
echo "transitive e2e ok"
