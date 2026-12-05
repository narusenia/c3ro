#!/usr/bin/env bash
# End-to-end checks of `package --bundle` (REQ-CLI-007, ADR-0019): a library member, a sibling member and a
# recipe-built C library as one .c3l that plain c3c uses. Usage: test/e2e/bundle.sh <path to c3ro>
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

# cmath: a C library built by a recipe into a static library (linked-libs/<target>/)
mkdir -p cmath/csrc cmath/c3
printf 'int triple(int x) { return x * 3; }\n' > cmath/csrc/triple.c
printf 'module cmath;\nextern fn CInt triple(CInt x) @cname("triple");\n' > cmath/c3/cmath.c3
(cd cmath && git init -q -b main && git add -A && git commit -qm init)
cat > cmath.lua <<'EOF'
local out = c3ro.out_dir
c3ro.fs.mkdir(out .. "/obj")
local lib
if c3ro.target.os == "windows" then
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

# a workspace: ui uses its sibling core and cmath
"$c3ro" -q new ws --kind workspace --vcs none
cd ws
"$c3ro" -q new libs/core --kind source-lib
"$c3ro" -q new libs/ui --kind source-lib
printf 'module core;\nfn int base() => 2;\n' > libs/core/src/core.c3
printf 'module ui;\nimport core, cmath;\nfn int value() => cmath::triple(core::base());\n' > libs/ui/src/ui.c3
mkdir recipes && cp ../cmath.lua recipes/cmath.lua
(cd libs/ui && "$c3ro" -q add ../core && "$c3ro" -q add "file:///${work#/}/cmath" --build ../../recipes/cmath.lua) || fail "add the dependencies of ui"

# more than one library needs -p
out=$("$c3ro" package --bundle 2>&1) && fail "a bundle of two libraries"
echo "$out" | grep -q 'pick its member with -p' || fail "two libraries: $out"

out=$("$c3ro" package --bundle -p ui 2>&1) || fail "package --bundle: $out"
echo "$out" | grep -q 'dist/bundle/ui.c3l (3 libraries)' || fail "bundle output: $out"
[ -f dist/bundle/ui.c3l ] || fail "no dist/bundle/ui.c3l"
ls dist | grep -q -- '-0' && fail "a bundle wrote versioned files too: $(ls dist)"
unzip -l dist/bundle/ui.c3l | grep -q ' ui/src/ui.c3$' || fail "ui not below ui/: $(unzip -l dist/bundle/ui.c3l)"
unzip -l dist/bundle/ui.c3l | grep -q ' core/src/core.c3$' || fail "core not bundled"
unzip -l dist/bundle/ui.c3l | grep -q ' cmath/src/cmath.c3$' || fail "cmath not bundled"
unzip -l dist/bundle/ui.c3l | grep -Eq ' linked-libs/[^/]+/(libcmath\.a|cmath\.lib)$' || fail "linked library not in linked-libs/"
manifest=$(unzip -p dist/bundle/ui.c3l manifest.json)
echo "$manifest" | grep -q '"provides": "ui"' || fail "provides: $manifest"
echo "$manifest" | grep -q '"linklib-dir": "linked-libs"' || fail "linklib-dir: $manifest"
echo "$manifest" | grep -q '"linked-libraries": \[ "cmath" \]' || fail "linked-libraries: $manifest"
echo "$manifest" | grep -q '"dependencies"' && fail "bundled libraries left in dependencies: $manifest"

# plain c3c with only the bundle: no transitive dependencies to list
mkdir -p "$work/plain/libs" "$work/plain/src"
cp dist/bundle/ui.c3l "$work/plain/libs/"
printf 'import std::io, ui;\nfn void main() { io::printn(ui::value()); }\n' > "$work/plain/src/main.c3"
out=$(cd "$work/plain" && c3c compile-run --libdir libs --lib ui src/main.c3 -o plain 2>&1) || fail "c3c with the bundle: $out"
echo "$out" | grep -qx '6' || fail "the bundle's program printed: $out"

# --name names the library and the file
"$c3ro" -q package --bundle -p ui --name uikit || fail "--name"
unzip -p dist/bundle/uikit.c3l manifest.json | grep -q '"provides": "uikit"' || fail "--name provides"
out=$("$c3ro" package --bundle -p ui --name ../x 2>&1) && fail "a name with a path"
echo "$out" | grep -q 'cannot be the name of a library file' || fail "bad name: $out"

# a module may span libraries, as without a bundle
printf 'module core;\nfn int other() => 1;\n' > libs/ui/src/more.c3
"$c3ro" -q package --bundle -p ui || fail "a module in two libraries was not bundled"
cp dist/bundle/ui.c3l "$work/plain/libs/"
printf 'import std::io, ui, core;\nfn void main() { io::printn(ui::value() + core::other()); }\n' > "$work/plain/src/main.c3"
out=$(cd "$work/plain" && c3c compile-run --libdir libs --lib ui src/main.c3 -o plain 2>&1) || fail "c3c with a module across libraries: $out"
echo "$out" | grep -qx '7' || fail "a module across libraries printed: $out"
rm libs/ui/src/more.c3
echo "bundle e2e ok"
