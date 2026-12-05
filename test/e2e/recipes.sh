#!/usr/bin/env bash
# End-to-end checks of Lua recipes (REQ-LUA): a C library built with cc, recipe locations, re-runs, failures.
# Usage: test/e2e/recipes.sh <path to c3ro>
set -eu
c3ro="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work="$(mktemp -d)"
# Windows: a C:/ path that native programs (c3ro, c3c, git) understand too
[ "${OS:-}" != Windows_NT ] || work="$(cygpath -m "$work")"
trap 'rm -rf "$work"' EXIT
export C3RO_CACHE="$work/cache"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export RUNLOG="$work/runs"
fail() { echo "FAIL: $*"; exit 1; }
runs() { [ -f "$RUNLOG" ] && wc -l < "$RUNLOG" | tr -d ' ' || echo 0; }
cd "$work"

# cmath: a C library that knows nothing about c3ro, plus C3 bindings
mkdir -p cmath/csrc cmath/c3
printf 'int triple(int x) { return x * 3; }\n' > cmath/csrc/triple.c
printf 'module cmath;\nextern fn CInt triple(CInt x) @cname("triple");\n' > cmath/c3/cmath.c3
(cd cmath && git init -q -b main && git add -A && git commit -qm init)

# owned: a library that brings its own c3ro.build.lua and ships C sources for c3c to compile
mkdir -p owned/c owned/c3
printf 'int plus_one(int x) { return x + 1; }\n' > owned/c/plus.c
printf 'module owned;\nextern fn CInt plus_one(CInt x) @cname("plus_one");\n' > owned/c3/owned.c3
cat > owned/c3ro.build.lua <<'EOF'
return { provides = "owned", sources = { "c3/*.c3" }, c_sources = { "c/plus.c" }, version = "1.0.0" }
EOF
(cd owned && git init -q -b main && git add -A && git commit -qm init)

cat > cmath.lua <<'EOF'
local out = c3ro.out_dir
local log = io.open(c3ro.env.RUNLOG, "a"); log:write("cmath\n"); log:close()
assert(c3ro.fs.exists("csrc/triple.c"), "relative paths start at the source directory")
assert(#c3ro.fs.glob(c3ro.source_dir .. "/c3/*.c3") == 1)
assert(c3ro.target.os == "macos" or c3ro.target.os == "linux" or c3ro.target.os == "windows")
c3ro.fs.mkdir(out .. "/obj")
local lib
if c3ro.target.os == "windows" then
  -- c3ro.cc is MSVC's cl there
  c3ro.run(c3ro.cc, { "/nologo", "/c", "csrc/triple.c", "/Fo" .. out .. "/obj/triple.obj" })
  lib = out .. "/cmath.lib"
  c3ro.run("lib", { "/nologo", "/OUT:" .. lib, out .. "/obj/triple.obj" })
else
  c3ro.run(c3ro.cc, { "-c", "csrc/triple.c", "-o", out .. "/obj/triple.o" })
  lib = out .. "/libcmath.a"
  c3ro.run("ar", { "rcs", lib, out .. "/obj/triple.o" })
end
return { provides = "cmath", sources = { "c3/**" }, linked_libs = { lib }, link = { "cmath" } }
EOF

"$c3ro" -q new app --vcs none
cd app
mkdir recipes
cp ../cmath.lua recipes/cmath.lua

"$c3ro" -q add "file:///${work#/}/cmath" --build ./recipes/cmath.lua || fail "add with a consumer recipe"
grep -q '"cmath": { "git": "file://.*cmath", "branch": "main" }' c3ro.json || fail "build at the default path written: $(cat c3ro.json)"
grep -q '"recipe": "[0-9a-f]\{64\}"' c3ro.lock || fail "lock recipe sha256: $(cat c3ro.lock)"
[ "$(runs)" = 1 ] || fail "recipe ran $(runs) times on add"

# REQ-LUA-005: a dependency's own recipe needs trust; without a terminal, add fails and names its sha256
cp c3ro.json c3ro.json.before
out=$("$c3ro" add "file:///${work#/}/owned" 2>&1) && fail "an untrusted recipe of a dependency ran"
echo "$out" | grep -q 'c3ro.build.lua of owned (sha256 [0-9a-f]\{64\}) is not trusted yet' || fail "untrusted message: $out"
cmp -s c3ro.json c3ro.json.before || fail "a failed add changed c3ro.json: $(cat c3ro.json)"
sha=$(echo "$out" | grep -o '"owned": "[0-9a-f]\{64\}"' | head -1)
[ -n "$sha" ] || fail "no trusted entry in the hint: $out"
sed -i.bak "s|^{|{\n  \"recipes\": { \"trusted\": { $sha } },|" c3ro.json && rm c3ro.json.bak c3ro.json.before
out=$("$c3ro" add "file:///${work#/}/owned" 2>&1) || fail "add with the dependency's own recipe: $out"
grep -q "\"trusted\": {" c3ro.json && grep -q "$sha" c3ro.json || fail "add dropped the trusted recipe: $(cat c3ro.json)"
echo "$out" | grep -q 'running .*/c3ro.build.lua from owned' || fail "the dependency's recipe was not announced: $out"

printf 'module app;\nimport std::io, cmath, owned;\nfn int main(String[] args)\n{\n\tio::printfn("%%d %%d", cmath::triple(5), owned::plus_one(1));\n\treturn 0;\n}\n' > src/main.c3
[ "$("$c3ro" -q run)" = "15 2" ] || fail "run with recipe-built libraries"
rm -rf .c3ro
"$c3ro" -q build || fail "build from the cache"
[ "$(runs)" = 1 ] || fail "build ran the recipe again"

# an edited recipe: build --locked fails, a plain build runs it again
echo "-- edited" >> recipes/cmath.lua
if "$c3ro" -q build --locked 2>/dev/null; then fail "build --locked with an edited recipe should fail"; fi
old=$(grep -o '"recipe": "[0-9a-f]*"' c3ro.lock)
"$c3ro" -q build || fail "build after editing the recipe"
[ "$(runs)" = 2 ] || fail "edited recipe did not run again"
[ "$(grep -o '"recipe": "[0-9a-f]*"' c3ro.lock)" != "$old" ] || fail "lock kept the old recipe sha256"
[ "$("$c3ro" -q run)" = "15 2" ] || fail "run after the recipe ran again"

# cross build (macOS hosts: the other architecture): recipes get c3ro.target and c3ro.cc, output goes to build/<target>
if [ "$(uname)" = Darwin ]; then
	[ "$(uname -m)" = arm64 ] && other=x64 || other=aarch64
	"$c3ro" -q build --target "macos-$other" || fail "cross build"
	[ "$other" = x64 ] && want=x86_64 || want=arm64
	file "build/macos-$other/app" | grep -q "$want" || fail "cross output: $(file "build/macos-$other/app")"
	ls -d "$C3RO_CACHE"/built/*-"macos-$other" >/dev/null || fail "no library built for macos-$other"
	[ "$("$c3ro" -q run)" = "15 2" ] || fail "native run after a cross build"
fi

# "build" wins over recipes/<name>.lua, and is kept when it is not the default
mkdir -p other
printf 'error("from other")\n' > other/broken.lua
"$c3ro" -q remove cmath
out=$("$c3ro" add "file:///${work#/}/cmath" --build other/broken.lua 2>&1) && fail "build path not used"
echo "$out" | grep -q 'other/broken.lua:1: from other' || fail "build path not used: $out"

# failures name the recipe and show the command's output
printf 'c3ro.run(c3ro.cc, { "-c", "missing.c" })\nreturn { provides = "cmath" }\n' > recipes/cmath.lua
out=$("$c3ro" add "file:///${work#/}/cmath" 2>&1) && fail "failing command accepted"
echo "$out" | grep -q 'recipes/cmath.lua:1:' || fail "error without the recipe path: $out"
echo "$out" | grep -q 'missing.c' || fail "error without the command output: $out"
printf 'return { sources = { "c3/**" } }\n' > recipes/cmath.lua
out=$("$c3ro" add "file:///${work#/}/cmath" 2>&1) && fail "missing provides accepted"
echo "$out" | grep -q 'no "provides"' || fail "missing provides: $out"
printf 'return { provides = "cmath", extra = 1 }\n' > recipes/cmath.lua
out=$("$c3ro" add "file:///${work#/}/cmath" 2>&1) && fail "unknown key accepted"
echo "$out" | grep -q "unknown key 'extra'" || fail "unknown key: $out"

# transitive: wrapper asks for cmath with its own "build" (relative to its c3ro.json) and for owned, which has c3ro.build.lua
cd "$work"
"$c3ro" -q new wrapper --kind source-lib --vcs none
mkdir wrapper/build-recipes
cp cmath.lua wrapper/build-recipes/cmath.lua
printf '{\n  "dependencies": {\n    "cmath": { "git": "file://%s/cmath", "branch": "main", "build": "build-recipes/cmath.lua" },\n    "owned": { "git": "file://%s/owned", "branch": "main" }\n  }\n}\n' "$work" "$work" > wrapper/c3ro.json
printf 'module wrapper;\nimport cmath, owned;\nfn int nine() => cmath::triple(3);\nfn int two() => owned::plus_one(1);\n' > wrapper/src/wrapper.c3
"$c3ro" -q new app2 --vcs none
cd app2
printf '{\n  "recipes": { "policy": "allow" },\n  "dependencies": {}\n}\n' > c3ro.json
"$c3ro" -q add ../wrapper || fail "add a dependency whose dependencies use recipes"
grep -q '"name": "cmath", .*"recipe": "[0-9a-f]\{64\}", "requested-by": \[ "wrapper" \]' c3ro.lock || fail "transitive cmath: $(cat c3ro.lock)"
grep -q '"name": "owned", .*"recipe": "[0-9a-f]\{64\}", "requested-by": \[ "wrapper" \]' c3ro.lock || fail "transitive owned: $(cat c3ro.lock)"
printf 'module app2;\nimport std::io, wrapper;\nfn void main() => io::printfn("%%d %%d", wrapper::nine(), wrapper::two());\n' > src/main.c3
[ "$("$c3ro" -q run)" = "9 2" ] || fail "run with transitive recipe-built libraries"
rm -rf .c3ro
"$c3ro" -q build || fail "build transitive recipes from the lock"

# transitive without "build": cmath comes from the recipes/ of kit, the package that asks for it
cd "$work"
"$c3ro" -q new kit --kind source-lib --vcs none
mkdir kit/recipes
{ cat cmath.lua; echo "-- kit"; } > kit/recipes/cmath.lua # not cached yet, so it runs
printf '{\n  "dependencies": {\n    "cmath": { "git": "file://%s/cmath", "branch": "main" }\n  }\n}\n' "$work" > kit/c3ro.json
printf 'module kit;\nimport cmath;\nfn int six() => cmath::triple(2);\n' > kit/src/kit.c3
"$c3ro" -q new app3 --vcs none
cd app3
printf '{\n  "recipes": { "policy": "deny" },\n  "dependencies": {}\n}\n' > c3ro.json
out=$("$c3ro" add ../kit 2>&1) && fail "deny ran a recipe of a dependency"
echo "$out" | grep -q 'recipes" denies those' || fail "deny message: $out"
printf '{\n  "recipes": { "policy": "allow" },\n  "dependencies": {}\n}\n' > c3ro.json
out=$("$c3ro" add ../kit 2>&1) || fail "add a dependency whose recipes/ builds its dependency: $out"
echo "$out" | grep -q 'running .*kit/recipes/cmath.lua' || fail "the asking package's recipe was not announced: $out"
printf 'module app3;\nimport std::io, kit;\nfn void main() => io::printfn("%%d", kit::six());\n' > src/main.c3
[ "$("$c3ro" -q run)" = "6" ] || fail "run with a recipe from the asking package"
# the same with kit inside the project (vendor/kit): it is another package, so its recipes/ is used too
cd "$work"
"$c3ro" -q new app4 --vcs none
printf '{\n  "recipes": { "policy": "allow" },\n  "dependencies": {}\n}\n' > app4/c3ro.json
mkdir app4/vendor && cp -R kit app4/vendor/kit
echo "-- nested" >> app4/vendor/kit/recipes/cmath.lua
cd app4
out=$("$c3ro" add ./vendor/kit 2>&1) || fail "add a nested package whose recipes/ builds its dependency: $out"
echo "$out" | grep -q 'running .*vendor/kit/recipes/cmath.lua' || fail "the nested package's recipe was not used: $out"

# a path dependency built by a recipe is rebuilt when its files change
cd "$work"
mkdir -p localc/c3
printf 'module localc;\nfn int value() => 10;\n' > localc/c3/localc.c3
printf 'return { provides = "localc", sources = { "c3/**" } }\n' > localc/c3ro.build.lua
cd app2
"$c3ro" -q add ../localc || fail "add a path dependency with a recipe"
printf 'module app2;\nimport std::io, localc;\nfn void main() => io::printfn("%%d", localc::value());\n' > src/main.c3
[ "$("$c3ro" -q run)" = "10" ] || fail "run with a recipe-built path dependency"
sed -i.bak 's/=> 10/=> 11/' ../localc/c3/localc.c3
[ "$("$c3ro" -q run)" = "11" ] || fail "path dependency change not rebuilt"
echo "recipes e2e ok"
