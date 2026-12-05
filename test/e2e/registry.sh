#!/usr/bin/env bash
# End-to-end checks of registry dependencies (REQ-DEP-004) against a file:// registry (no network).
# Usage: test/e2e/registry.sh <path to c3ro>
set -eu
c3ro="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work="$(mktemp -d)"
# Windows: a C:/ path that native programs (c3ro, c3c, git) understand too
[ "${OS:-}" != Windows_NT ] || work="$(cygpath -m "$work")"
trap 'rm -rf "$work"' EXIT
export C3RO_CACHE="$work/cache"
fail() { echo "FAIL: $*"; exit 1; }
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
cd "$work"

# publish <version body>: build twice.c3l and serve it as t/twice@1.0.0 from $work/reg
publish() {
	rm -rf twice reg
	"$c3ro" -q new twice --kind source-lib --vcs none
	printf 'module twice;\nfn int twice(int x) => %s;\n' "$1" > twice/src/twice.c3
	(cd twice && c3c build twice >/dev/null)
	mkdir -p reg/info/t reg/download/t
	cp twice/build/twice.c3l reg/download/t/twice@1.0.0
	printf '{ "library": "t/twice", "description": "doubles", "latest": "1.0.0", "updated": "x", "versions": { "1.0.0": { "checksum": "sha256:%s" } } }' \
		"$(sha reg/download/t/twice@1.0.0)" > reg/info/t/twice
	printf '{ "libraries": [ { "library": "t/twice", "description": "doubles", "latest": "1.0.0", "updated": "x", "versions": [ "1.0.0" ] } ] }' > reg/index.json
}
publish 'x * 2'
regurl="file:///${work#/}/reg"
if [ "${OS:-}" = Windows_NT ]; then
	# c3c on Windows takes no file:// registry: serve the directory over HTTP instead
	port=$((20000 + RANDOM % 20000))
	python -m http.server "$port" --bind 127.0.0.1 --directory "$work" >/dev/null 2>&1 &
	server=$!
	# the server may still hold the directory while it stops; a leftover temp directory is harmless
	trap 'kill $server 2>/dev/null; rm -rf "$work" 2>/dev/null || true' EXIT
	sleep 3
	regurl="http://127.0.0.1:$port/reg"
fi
first=$(sha reg/download/t/twice@1.0.0)

"$c3ro" -q new app --vcs none
cd app
sed -i.bak "s|^{\$|{\n  \"fetch-url\": \"$regurl\",|" c3ro.json && rm c3ro.json.bak

"$c3ro" -q search twi | grep -q '^t/twice' || fail "search"
"$c3ro" -q info t/twice | grep -q "sha256:$first" || fail "info"

if "$c3ro" -q add t/twice 2>/dev/null; then fail "registry spec without a version accepted"; fi
"$c3ro" -q add t/twice@1.0.0 || fail "add registry"
grep -q '"twice": { "registry": "t/twice@1.0.0" }' c3ro.json || fail "c3ro.json: $(cat c3ro.json)"
grep -q '"fetch-url": "' c3ro.json || fail "fetch-url lost: $(cat c3ro.json)"
grep -q "\"sha256\": \"$first\"" c3ro.lock || fail "lock sha256: $(cat c3ro.lock)"

printf 'module app;\nimport std::io, twice;\nfn int main(String[] args)\n{\n\tio::printfn("%%d", twice::twice(4));\n\treturn 0;\n}\n' > src/main.c3
[ "$("$c3ro" -q run)" = "8" ] || fail "run with a registry dependency"

# offline from the cache
mv "$work/reg" "$work/reg.off"
rm -rf .c3ro
[ "$("$c3ro" -q run)" = "8" ] || fail "restore from cache without the registry"
mv "$work/reg.off" "$work/reg"
# a damaged file in the cache is fetched again, not used
printf 'damaged' > "$C3RO_CACHE/registry/$first/twice.c3l"
rm -rf .c3ro
[ "$("$c3ro" -q run)" = "8" ] || fail "run with a damaged cache file"
[ "$(sha "$C3RO_CACHE/registry/$first/twice.c3l")" = "$first" ] || fail "the damaged cache file was kept"

# the registry changes the published file: a fresh fetch must refuse it
(cd "$work" && publish 'x * 3')
rm -rf .c3ro "$C3RO_CACHE"
out=$("$c3ro" fetch 2>&1) && fail "changed checksum accepted"
echo "$out" | grep -q "checksum" || fail "no checksum message: $out"
grep -q "\"sha256\": \"$first\"" c3ro.lock || fail "failed fetch changed the lock"

"$c3ro" -q update || fail "update takes the new checksum"
[ "$("$c3ro" -q run)" = "12" ] || fail "run after update"

# a changed request: publish 1.0.1 as well, ask for it; build --locked fails, a plain build updates the lock
cp "$work/reg/download/t/twice@1.0.0" "$work/reg/download/t/twice@1.0.1"
s=$(sha "$work/reg/download/t/twice@1.0.1")
printf '{ "library": "t/twice", "description": "doubles", "latest": "1.0.1", "updated": "x", "versions": { "1.0.0": { "checksum": "sha256:%s" }, "1.0.1": { "checksum": "sha256:%s" } } }' "$s" "$s" > "$work/reg/info/t/twice"
sed -i.bak 's/t\/twice@1.0.0/t\/twice@1.0.1/' c3ro.json && rm c3ro.json.bak
out=$("$c3ro" build --locked 2>&1) && fail "build --locked with a stale lock passed: $out"
echo "$out" | grep -q 'c3ro.lock does not match c3ro.json' || fail "stale lock message: $out"
out=$("$c3ro" build 2>&1) || fail "build with a stale lock: $out"
grep -q '1.0.1' c3ro.lock || fail "lock not updated: $(cat c3ro.lock)"
[ "$("$c3ro" -q run --locked)" = "12" ] || fail "run --locked after update"
# --offline: the cached file serves; without it, nothing is fetched
rm -rf .c3ro
"$c3ro" -q --offline fetch || fail "--offline fetch from the cache"
out=$(C3RO_CACHE="$work/empty" "$c3ro" --offline fetch 2>&1) && fail "--offline fetched a registry library"
echo "$out" | grep -q 'not in the cache, and --offline does not fetch it' || fail "--offline registry message: $out"
rc=0; "$c3ro" --offline search twice >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "search --offline: exit $rc"
echo "registry e2e ok"
