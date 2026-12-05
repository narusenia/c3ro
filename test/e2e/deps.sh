#!/usr/bin/env bash
# End-to-end checks of dependencies (REQ-DEP): path and git (local file:// repositories, no network).
# Usage: test/e2e/deps.sh <path to c3ro>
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
sum() { cat "$@" | cksum; }
cd "$work"

# strutil: a project with a source-lib target; tag v1 returns 1, main returns 2
"$c3ro" -q new strutil --kind source-lib --vcs none
printf 'module strutil;\nfn int version() => 1;\nfn int add(int a, int b) => a + b;\n' > strutil/src/strutil.c3
(cd strutil && git init -q -b main && git add -A && git commit -qm v1 && git tag v1)
printf 'module strutil;\nfn int version() => 2;\nfn int add(int a, int b) => a + b;\n' > strutil/src/strutil.c3
(cd strutil && git commit -qam v2)

# twice-lib: an unpacked .c3l whose manifest provides "twice"
mkdir -p twice-lib/src
printf '{ "provides": "twice", "sources": [ "src/**" ] }\n' > twice-lib/manifest.json
printf 'module twice;\nfn int twice(int x) => x * 2;\n' > twice-lib/src/twice.c3
(cd twice-lib && git init -q -b main && git add -A && git commit -qm init)

# util: a local path dependency
"$c3ro" -q new util --kind source-lib --vcs none
printf 'module util;\nfn int ten() => 10;\nfn int add(int a, int b) => a + b;\n' > util/src/util.c3

"$c3ro" -q new app --vcs none
cd app
sed -i.bak 's/^{$/{\n  \/\/ keep this comment/' project.json && rm project.json.bak
grep -q 'keep this comment' project.json || fail "setup: comment"

"$c3ro" -q add "file:///${work#/}/strutil@v1" || fail "add git tag"
"$c3ro" -q add "file:///${work#/}/twice-lib" || fail "add unpacked c3l"
"$c3ro" -q add ../util || fail "add path"
grep -q '"strutil": { "git": "file://.*strutil", "tag": "v1" }' c3ro.json || fail "c3ro.json strutil: $(cat c3ro.json)"
grep -q '"twice": { "git": ".*twice-lib", "branch": "main" }' c3ro.json || fail "library name adopted: $(cat c3ro.json)"
grep -q '"util": { "path": "../util" }' c3ro.json || fail "c3ro.json util"
grep -q '"commit": "[0-9a-f]\{40\}"' c3ro.lock || fail "lock commit"
# a lock entry with a cut commit is refused, not used
cp c3ro.lock c3ro.lock.good
sed -i.bak 's/"commit": "\([0-9a-f]\{7\}\)[0-9a-f]*"/"commit": "\1"/' c3ro.lock && rm c3ro.lock.bak
out=$("$c3ro" build 2>&1) && fail "a cut commit in c3ro.lock was accepted"
echo "$out" | grep -q 'c3ro.lock is not valid' || fail "cut commit: $out"
mv c3ro.lock.good c3ro.lock
grep -q 'keep this comment' project.json || fail "project.json comment lost"
grep -q '"dependencies": \[ "strutil", "twice", "util" \]' project.json || fail "project.json dependencies: $(cat project.json)"
grep -q '"dependency-search-paths": \[ ".c3ro/deps" \]' project.json || fail "project.json search paths"

printf 'module app;\nimport std::io, strutil, twice, util;\nfn int main(String[] args)\n{\n\tio::printfn("%%d %%d %%d", strutil::version(), twice::twice(4), util::ten());\n\treturn 0;\n}\nfn int add(int a, int b) => a + b;\n' > src/main.c3
[ "$("$c3ro" -q run)" = "1 8 10" ] || fail "run with dependencies"
(cd "$work/app" && c3c build >/dev/null 2>&1) || fail "plain c3c build after fetch"

before=$(sum c3ro.json c3ro.lock project.json)
sed -i.bak 's/=> 10/=> 11/' ../util/src/util.c3
[ "$("$c3ro" -q run)" = "1 8 11" ] || fail "path dependency change not picked up"
[ "$(sum c3ro.json c3ro.lock project.json)" = "$before" ] || fail "build changed c3ro.json, c3ro.lock or project.json"

# offline from the cache
mv "$work/strutil" "$work/strutil.off"
rm -rf .c3ro
[ "$("$c3ro" -q run)" = "1 8 11" ] || fail "restore from cache without the remote"
mv "$work/strutil.off" "$work/strutil"

# a changed request: build --locked fails, a plain build updates the lock; update moves a branch
sed -i.bak 's/"tag": "v1"/"branch": "main"/' c3ro.json
out=$("$c3ro" build --locked 2>&1) && fail "build --locked with a stale lock passed"
echo "$out" | grep -q 'c3ro.lock does not match c3ro.json' || fail "stale lock message: $out"
out=$("$c3ro" build 2>&1) || fail "build with a stale lock: $out"
echo "$out" | grep -q 'Updated .*c3ro.lock' || fail "lock update not reported: $out"
grep -q '"branch:main"' c3ro.lock || fail "lock not updated: $(cat c3ro.lock)"
[ "$("$c3ro" -q run --locked)" = "2 8 11" ] || fail "branch main"
sed -i.bak 's/"c3c": "[^"]*"/"c3c": "0.0.1"/' c3ro.lock
"$c3ro" -q build || fail "build with another c3c in the lock"
grep -q '"c3c": "0.0.1"' c3ro.lock || fail "build rewrote the lock for the c3c version alone"
"$c3ro" -q fetch || fail "fetch"

# failures leave files unchanged
before=$(sum c3ro.json c3ro.lock project.json)
if "$c3ro" -q add "file:///${work#/}/strutil@nope" --name other 2>/dev/null; then fail "bad tag accepted"; fi
if "$c3ro" -q add "file:///${work#/}/twice-lib" 2>/dev/null; then fail "duplicate accepted"; fi
[ "$(sum c3ro.json c3ro.lock project.json)" = "$before" ] || fail "failed add changed files"

"$c3ro" -q remove twice || fail "remove"
grep -q twice c3ro.json c3ro.lock && fail "remove left entries"
grep -q '"dependencies": \[ "strutil", "util" \]' project.json || fail "remove: project.json"
[ ! -e .c3ro/deps/twice.c3l ] || fail "remove left the link"

"$c3ro" -q clean --deps || fail "clean --deps"
[ "$(ls -A .c3ro)" = lock ] || fail ".c3ro holds more than its lock: $(ls -A .c3ro)"
[ -f ../util/src/util.c3 ] && [ -d "$C3RO_CACHE/src" ] || fail "clean --deps removed a link target"

# two adds at once: the second waits for the first and reads c3ro.json after it, so neither is lost
(cd .. && "$c3ro" -q new para --kind source-lib --vcs none && "$c3ro" -q new parb --kind source-lib --vcs none)
"$c3ro" -q add ../para >"$work/add.log" 2>&1 & first=$!
"$c3ro" -q add ../parb || fail "add next to another add"
wait "$first" || fail "add next to another add: $(cat "$work/add.log")"
grep -q '"para"' c3ro.json && grep -q '"parb"' c3ro.json || fail "an add was lost: $(cat c3ro.json)"

# a dependency removed from c3ro.json by hand: --locked fails, a plain build drops it from the lock
cd "$work"
"$c3ro" -q new gone --vcs none
cd gone
"$c3ro" -q add ../para && "$c3ro" -q add ../parb
sed -i.bak '/"parb"/d' c3ro.json && rm c3ro.json.bak
out=$("$c3ro" build --locked 2>&1) && fail "build --locked with a removed dependency passed"
echo "$out" | grep -q 'c3ro.lock does not match c3ro.json' || fail "removed dependency: $out"
"$c3ro" -q build || fail "build after removing a dependency"
grep -q '"parb"' c3ro.lock && fail "the lock kept a removed dependency: $(cat c3ro.lock)"
# the last one too, with .c3ro/ gone
sed -i.bak '/"para"/d' c3ro.json && rm c3ro.json.bak && rm -rf .c3ro
"$c3ro" build --locked >/dev/null 2>&1 && fail "build --locked with no dependencies left passed"
"$c3ro" -q build || fail "build after removing the last dependency"
grep -q '"para"' c3ro.lock && fail "the lock kept the last dependency: $(cat c3ro.lock)"

# a c3ro.json that cannot be written stops add before c3ro.lock changes
if [ "${OS:-}" != Windows_NT ] && [ "$(id -u)" != 0 ]; then
	before=$(cat c3ro.lock)
	chmod a-w c3ro.json
	out=$("$c3ro" add ../parb 2>&1) && fail "add with a read-only c3ro.json passed"
	chmod u+w c3ro.json
	echo "$out" | grep -q 'cannot write c3ro.json' || fail "read-only c3ro.json: $out"
	[ "$(cat c3ro.lock)" = "$before" ] || fail "a failed add changed c3ro.lock"
fi

# a relative C3RO_CACHE is taken from the current directory, so the links in .c3ro/deps still resolve
cd "$work/app"
rm -rf .c3ro
out=$(C3RO_CACHE=relcache "$c3ro" -q fetch 2>&1) || fail "fetch with a relative C3RO_CACHE: $out"
[ -d relcache/git ] || fail "the relative cache is not in the current directory"
[ -e .c3ro/deps/strutil.c3l ] || fail "a link into a relative cache does not resolve"
rm -rf relcache .c3ro

# specs that cannot work are refused before anything changes
rc=0; "$c3ro" -q add "github:user/repo@" 2>/dev/null || rc=$?
[ $rc -eq 2 ] || fail "an empty tag was accepted"
rc=0; "$c3ro" -q add ns/lib@1.0 --build r.lua 2>/dev/null || rc=$?
[ $rc -eq 2 ] || fail "a recipe for a registry library was accepted"

# a lock checked out with CRLF line ends is not rewritten
cd "$work/gone"
"$c3ro" -q add ../para
sed -i.bak 's/$/\r/' c3ro.lock && rm c3ro.lock.bak
before=$(cksum < c3ro.lock)
out=$("$c3ro" build 2>&1) || fail "build with a CRLF lock: $out"
echo "$out" | grep -q 'Updated' && fail "a CRLF lock was taken as stale: $out"
[ "$(cksum < c3ro.lock)" = "$before" ] || fail "a CRLF lock was rewritten"

# a directory where a link belongs is replaced by the link
if [ "${OS:-}" != Windows_NT ]; then
	cd "$work/gone"
	"$c3ro" -q fetch
	rm .c3ro/deps/para.c3l && mkdir .c3ro/deps/para.c3l
	"$c3ro" -q fetch || fail "fetch over a directory in .c3ro/deps"
	[ -L .c3ro/deps/para.c3l ] || fail "the directory in .c3ro/deps was not replaced by a link"
fi

# --offline: git dependencies come from the cache's mirrors, never fetched
cd "$work/app"
rm -rf .c3ro
out=$("$c3ro" -v --offline fetch 2>&1) || fail "--offline fetch from the cache: $out"
echo "$out" | grep -q 'git .*fetch\|git clone --quiet --mirror' && fail "--offline ran a fetch: $out"
out=$(C3RO_CACHE="$work/empty" "$c3ro" --offline fetch 2>&1) && fail "--offline fetch with an empty cache passed"
echo "$out" | grep -q 'is not in the cache, and --offline does not fetch it' || fail "--offline git message: $out"

# REQ-DEP-011: tree, why and outdated read c3ro.lock
cd "$work"
"$c3ro" -q new insp --vcs none
cd insp
"$c3ro" -q add "file:///${work#/}/strutil@v1" && "$c3ro" -q add "file:///${work#/}/twice-lib" || fail "add for tree"
out=$("$c3ro" -q tree) || fail "tree"
echo "$out" | head -1 | grep -qx 'insp' || fail "tree root: $out"
echo "$out" | grep -q '── strutil  git tag:v1 ' || fail "tree strutil: $out"
echo "$out" | grep -q '── twice  git branch:main ' || fail "tree twice: $out"
[ "$("$c3ro" -q why strutil)" = "insp → strutil" ] || fail "why strutil: $("$c3ro" -q why strutil)"
"$c3ro" -q why nope 2>/dev/null && fail "why of an unknown library"
out=$("$c3ro" outdated 2>&1) || fail "outdated: $out"
echo "$out" | grep -q 'every dependency is up to date' || fail "outdated when up to date: $out"
(cd "$work/strutil" && git tag v1.5 && git tag not-a-version)
(cd "$work/twice-lib" && echo x >> src/twice.c3 && git commit -qam more)
out=$("$c3ro" -q outdated) || fail "outdated with newer ones"
echo "$out" | grep -Eq '^strutil +v1 +v1.5$' || fail "outdated tag: $out"
echo "$out" | grep -Eq '^twice +main [0-9a-f]{7} +main [0-9a-f]{7}$' || fail "outdated branch: $out"
(cd "$work/twice-lib" && git revert --no-edit HEAD >/dev/null)

# -v shows the git commands for dependencies too
cd "$work/app"
rm -rf .c3ro
"$c3ro" -v fetch 2>&1 | grep -q '\$ git ' || fail "-v did not show git commands"
# REQ-DEP-006: dependencies written by hand in project.json (a library in lib/) stay; c3ro manages its own names
cd "$work"
"$c3ro" -q new hand --vcs none
cd hand
mkdir -p lib/handlib.c3l/src
printf '{ "provides": "handlib", "sources": [ "src/**" ] }\n' > lib/handlib.c3l/manifest.json
printf 'module handlib;\nfn int five() => 5;\n' > lib/handlib.c3l/src/handlib.c3
sed -i.bak 's|"sources": \[|"dependency-search-paths": [ "lib" ],\n  "dependencies": [ "handlib" ],\n  "sources": [|' project.json && rm project.json.bak
printf 'module hand;\nimport std::io, handlib, util;\nfn void main() { io::printn(util::add(handlib::five(), 1)); }\n' > src/main.c3
"$c3ro" -q add ../util || fail "add next to a hand-written dependency"
grep -q '"dependencies": \[ "handlib", "util" \]' project.json || fail "hand-written dependency dropped: $(cat project.json)"
[ "$("$c3ro" -q run)" = "6" ] || fail "run with a hand-written and a c3ro dependency"
printf 'module hand;\nimport std::io, handlib;\nfn void main() { io::printn(handlib::five()); }\n' > src/main.c3
"$c3ro" -q remove util || fail "remove next to a hand-written dependency"
grep -q '"dependencies": \[ "handlib" \]' project.json || fail "remove changed the hand-written dependency: $(cat project.json)"
[ "$("$c3ro" -q run)" = "5" ] || fail "run with the hand-written dependency only"
# a packed .c3l file is a path dependency; its file name may carry the version
cd "$work"
"$c3ro" -q new seven --kind source-lib --vcs none
printf 'module seven;\nfn int seven() => 7;\n' > seven/src/seven.c3
(cd seven && "$c3ro" -q package) || fail "package seven"
"$c3ro" -q new packed --vcs none
cd packed
mkdir vendor && cp ../seven/dist/seven-0.1.0.c3l vendor/
"$c3ro" -q add ./vendor/seven-0.1.0.c3l || fail "add a .c3l file"
grep -q '"seven": { "path": "vendor/seven-0.1.0.c3l" }' c3ro.json || fail "c3l file in c3ro.json: $(cat c3ro.json)"
printf 'module packed;\nimport std::io, seven;\nfn void main() { io::printn(seven::seven()); }\n' > src/main.c3
[ "$("$c3ro" -q run)" = "7" ] || fail "run with a .c3l file dependency"
grep -q '"name": "seven", .*"requested-by": \[ "(root)" \]' c3ro.lock || fail "a .c3l file read its directory's c3ro.json: $(cat c3ro.lock)"
printf 'not a zip' > vendor/bad.c3l
out=$("$c3ro" add ./vendor/bad.c3l 2>&1) && fail "a broken .c3l was added"
echo "$out" | grep -q 'is not a .c3l (zip) file' || fail "broken .c3l: $out"
# REQ-DEP-013: "platforms": a dependency for another OS is locked but not built, linked or listed in project.json
cd "$work"
case "$(uname -s)" in Darwin) os=macos;; Linux) os=linux;; *) os=windows;; esac
"$c3ro" -q new plat --vcs none
cd plat
"$c3ro" -q add "file:///${work#/}/strutil@v1" && "$c3ro" -q add "file:///${work#/}/twice-lib" || fail "add for platforms"
sed -i.bak -e 's|"tag": "v1" }|"tag": "v1", "platforms": [ "beos" ] }|' -e "s|\"branch\": \"main\" }|\"branch\": \"main\", \"platforms\": [ \"$os\" ] }|" c3ro.json && rm c3ro.json.bak
# a path for another platform need not exist here
sed -i.bak 's|"dependencies": {|"dependencies": {\n    "ghost": { "path": "../no-such-dir", "platforms": [ "beos-x64" ] },|' c3ro.json && rm c3ro.json.bak
out=$("$c3ro" build 2>&1) || fail "build with a dependency for another platform: $out"
echo "$out" | grep -q 'strutil .*(not for this target)' || fail "skipped dependency not reported: $out"
grep -q '"name": "strutil"' c3ro.lock || fail "the other platform's dependency was not locked: $(cat c3ro.lock)"
grep -q '"dependencies": \[ "twice" \]' project.json || fail "project.json for this platform: $(cat project.json)"
[ ! -e .c3ro/deps/strutil.c3l ] && [ -e .c3ro/deps/twice.c3l ] || fail "links: $(ls .c3ro/deps)"
grep -q "\"platforms\": \[ \"$os\" \]" c3ro.json || fail "platforms not kept in c3ro.json: $(cat c3ro.json)"
"$c3ro" -q build --locked || fail "build --locked with a dependency for another platform"
sed -i.bak 's|"platforms": \[ "beos" \]|"platforms": "beos"|' c3ro.json && rm c3ro.json.bak
out=$("$c3ro" build 2>&1) && fail "platforms as a string was accepted"
echo "$out" | grep -q '"platforms" of dependency "strutil" must be a list' || fail "platforms string: $out"

# REQ-DEP-012: cache list, prune by last use, clean
cd "$work/insp"
out=$("$c3ro" cache list) || fail "cache list"
echo "$out" | head -1 | grep -qx "$C3RO_CACHE" || fail "cache list path: $out"
echo "$out" | grep -Eq '^  git +[1-9]' && echo "$out" | grep -Eq '^  src +[1-9]' || fail "cache list counts: $out"
out=$("$c3ro" cache prune 2>&1) || fail "cache prune: $out"
echo "$out" | grep -q 'removed 0 entries' || fail "prune removed entries in use: $out"
touch -t 200001010000 "$C3RO_CACHE"/used/src/*
out=$("$c3ro" cache prune --days 7 2>&1) || fail "cache prune --days: $out"
echo "$out" | grep -Eq 'removed [1-9][0-9]* entr' || fail "prune kept old entries: $out"
[ -z "$(ls "$C3RO_CACHE/src")" ] || fail "old checkouts stayed: $(ls "$C3RO_CACHE/src")"
[ -n "$(ls "$C3RO_CACHE/git")" ] || fail "prune removed mirrors in use"
"$c3ro" -q build || fail "build after prune"
"$c3ro" -q cache clean || fail "cache clean"
[ -z "$(ls "$C3RO_CACHE/git")" ] && [ -f "$C3RO_CACHE/lock" ] || fail "cache clean: $(ls -R "$C3RO_CACHE" | head)"
"$c3ro" -q build || fail "build after cache clean"
rc=0; "$c3ro" cache frob >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "cache frob: exit $rc"
echo "deps e2e ok"
