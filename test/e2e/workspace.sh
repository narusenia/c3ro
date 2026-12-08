#!/usr/bin/env bash
# End-to-end checks of workspaces (REQ-WS-001 to 005, REQ-DEP-010): members, one lock at the root, commands by place.
# Usage: test/e2e/workspace.sh <path to c3ro>
set -eu
c3ro="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
work="$(mktemp -d)"
# Windows: a C:/ path that native programs (c3ro, c3c, git) understand too
[ "${OS:-}" != Windows_NT ] || work="$(cygpath -m "$work")"
trap 'rm -rf "$work"' EXIT
export C3RO_CACHE="$work/cache"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
unset NO_COLOR FORCE_COLOR
fail() { echo "FAIL: $*"; exit 1; }
cd "$work"

# leaf: a git library; v1 returns 1, v2 returns 2
"$c3ro" -q new leaf --kind source-lib --vcs none
printf 'module leaf;\nfn int version() => 1;\n' > leaf/src/leaf.c3
printf '.c3ro/\nbuild/\n' > leaf/.gitignore
(cd leaf && git init -q -b main && git add -A && git commit -qm v1 && git tag v1)
(cd leaf && sed -i.bak 's/=> 1/=> 2/' src/leaf.c3 && rm src/leaf.c3.bak && git commit -qam v2 && git tag v2)

# REQ-WS-004: a virtual root, then members created inside it
"$c3ro" -q new repo --kind workspace --vcs none || fail "new --kind workspace"
grep -q '"workspace": { "members": \[ \] }' repo/c3ro.json || fail "root c3ro.json: $(cat repo/c3ro.json)"
grep -qx '/.c3ro/' repo/.gitignore || fail "root .gitignore"
cd repo
"$c3ro" -q new libs/core --kind source-lib || fail "new libs/core"
grep -q '"members": \[ "libs/core" \]' c3ro.json || fail "member not listed: $(cat c3ro.json)"
[ ! -d libs/core/.git ] || fail "git init inside a workspace"
printf 'module core;\nimport leaf;\nfn int version() => leaf::version() * 10;\nfn int add(int a, int b) => a + b;\n' > libs/core/src/core.c3
(cd libs/core && "$c3ro" -q add "file:///${work#/}/leaf@v1") || fail "add leaf to core"
[ -f c3ro.lock ] && [ -d .c3ro/deps ] || fail "lock and .c3ro/ not at the root"
[ ! -e libs/core/c3ro.lock ] && [ ! -e libs/core/.c3ro ] || fail "lock or .c3ro/ in the member"
grep -q '"dependency-search-paths": \[ "../../.c3ro/deps" \]' libs/core/project.json || fail "core search path: $(cat libs/core/project.json)"

# a glob covers new members
sed -i.bak 's|"libs/core"|"libs/*"|' c3ro.json && rm c3ro.json.bak
"$c3ro" -q new libs/util --kind source-lib || fail "new libs/util"
grep -q '"members": \[ "libs/\*" \]' c3ro.json || fail "a glob member was listed again: $(cat c3ro.json)"

# REQ-WS-002: a member uses another through a path dependency; one leaf for both
"$c3ro" -q new apps/cli || fail "new apps/cli"
printf 'module cli;\nimport std::io, core, leaf;\nfn int add(int a, int b) => a + b;\nfn int main(String[] args)\n{\n\tio::printfn("%%d", core::version() + leaf::version());\n\treturn 0;\n}\n' > apps/cli/src/main.c3
(cd apps/cli && "$c3ro" -q add ../../libs/core && "$c3ro" -q add "file:///${work#/}/leaf@v1") || fail "add to cli"
grep -q '"core": { "path": "../../libs/core" }' apps/cli/c3ro.json || fail "member path: $(cat apps/cli/c3ro.json)"
grep -q '"name": "leaf".*"requested-by": \[ "cli", "core" \]' c3ro.lock || fail "lock leaf: $(cat c3ro.lock)"
grep -q '"name": "core", "source": "path", "location": "libs/core"' c3ro.lock || fail "lock core: $(cat c3ro.lock)"
grep -q '"dependencies": \[ "core", "leaf" \]' apps/cli/project.json || fail "cli dependencies: $(cat apps/cli/project.json)"
grep -q '"dependencies": \[ "leaf" \]' libs/core/project.json || fail "core dependencies: $(cat libs/core/project.json)"

# REQ-WS-003: the root builds every member, dependencies first; a member builds itself
out=$("$c3ro" build 2>&1) || fail "build at the root: $out"
echo "$out" | grep -q '3 members' || fail "header: $out"
[ "$(echo "$out" | grep -n 'Compiling   core' | cut -d: -f1)" -lt "$(echo "$out" | grep -n 'Compiling   cli' | cut -d: -f1)" ] || fail "order: $out"
echo "$out" | grep -q 'apps/cli/build/cli' || fail "output path: $out"
[ "$("$c3ro" -q run)" = "11" ] || fail "run at the root"
# --exclude: every member but these, from anywhere in the workspace
out=$("$c3ro" build --exclude util 2>&1) || fail "build --exclude: $out"
echo "$out" | grep -q '2 members' && ! echo "$out" | grep -q 'Compiling   util' || fail "--exclude util: $out"
out=$(cd apps/cli && "$c3ro" build --exclude cli,util 2>&1) || fail "build --exclude a,b in a member: $out"
echo "$out" | grep -q 'Compiling   core' && ! echo "$out" | grep -q 'Compiling   cli' || fail "--exclude cli,util: $out"
out=$("$c3ro" build --exclude nope 2>&1) && fail "--exclude of an unknown member"
echo "$out" | grep -q "no member named 'nope'" || fail "--exclude nope: $out"
rc=0; "$c3ro" build -p cli --exclude util >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "-p with --exclude: exit $rc"
# why lists every chain, through members and libraries; tree shows each member
out=$("$c3ro" -q why leaf) || fail "why leaf"
[ "$(echo "$out" | wc -l | tr -d ' ')" = 3 ] && echo "$out" | grep -qx 'cli → leaf' && echo "$out" | grep -qx 'core → leaf' && echo "$out" | grep -qx 'cli → core → leaf' || fail "why leaf: $out"
out=$("$c3ro" -q tree) || fail "tree in a workspace"
echo "$out" | grep -qx 'cli' && echo "$out" | grep -qx 'core' && echo "$out" | grep -q '── leaf  git tag:v1 .* (\*)' || fail "workspace tree: $out"
# a cross build from the root: every member for the target, with the root's .c3ro/cc
cross=""
if [ "$(uname)" = Darwin ]; then
	[ "$(uname -m)" = arm64 ] && cross=macos-x64 want=x86_64 || cross=macos-aarch64 want=arm64
elif [ "$(uname -m)" = x86_64 ] && command -v aarch64-linux-gnu-gcc >/dev/null; then
	cross=linux-aarch64 want=aarch64
fi
if [ -n "$cross" ]; then
	"$c3ro" -q build --target "$cross" || fail "cross build of the workspace"
	file "apps/cli/build/$cross/cli" | grep -q "$want" || fail "cross output: $(file "apps/cli/build/$cross/cli")"
	[ -e ".c3ro/cc/$cross" ] || fail "no compiler wrapper at the root"
	[ "$("$c3ro" -q run)" = "11" ] || fail "native run after a cross build"
fi
out=$(cd apps/cli && "$c3ro" build 2>&1) || fail "build in a member: $out"
echo "$out" | grep -q 'Compiling   core' && fail "a member build built core: $out"
out=$(cd apps/cli && "$c3ro" build -p core 2>&1) || fail "-p core: $out"
echo "$out" | grep -q 'Compiling   cli' && fail "-p core built cli: $out"
out=$(cd apps/cli && "$c3ro" build --workspace 2>&1) || fail "--workspace: $out"
echo "$out" | grep -q 'Compiling   util' || fail "--workspace skipped util: $out"
# two c3ro processes in one workspace share .c3ro/deps; neither sees a link missing
for k in 1 2 3; do
	"$c3ro" -q build -p cli >"$work/bg.log" 2>&1 & first=$!
	out=$("$c3ro" -q build -p core 2>&1) || fail "build next to another build: $out"
	wait "$first" || fail "build next to another build: $(cat "$work/bg.log")"
done
ls .c3ro/deps | grep -q '\.tmp$' && fail "a temporary link was left in .c3ro/deps"
out=$("$c3ro" build -p nope 2>&1) && fail "-p of an unknown member"
echo "$out" | grep -q 'members: cli, core, util' || fail "unknown member hint: $out"

# a failure stops the members after it (-j 1: one at a time), unless --keep-going; paths start at the root
cp apps/cli/src/main.c3 "$work/main.c3"
printf 'module cli;\nfn int main(String[] args)\n{\n\tint x = "text";\n\treturn 0;\n}\n' > apps/cli/src/main.c3
out=$("$c3ro" build -j 1 2>&1) && fail "a broken member built"
echo "$out" | grep -q 'apps/cli/src/main.c3:4' || fail "diagnostic path not from the root: $out"
echo "$out" | grep -q 'Compiling   util' && fail "went on after a failure: $out"
echo "$out" | grep -q 'failed: cli' || fail "no list of failures: $out"
out=$("$c3ro" build -j 1 --keep-going 2>&1) && fail "a broken member built with --keep-going"
echo "$out" | grep -q 'Compiling   util' || fail "--keep-going stopped: $out"
out=$("$c3ro" build 2>&1) && fail "a broken member built in parallel"
echo "$out" | grep -q 'apps/cli/src/main.c3:4' || fail "parallel build lost the diagnostic: $out"
cp "$work/main.c3" apps/cli/src/main.c3
# with -j 1 too, --keep-going skips the members that depend on a failed one. A source library builds
# whatever its sources say, so a c3c that fails only the member build of core stands in for a failure
if [ "${OS:-}" != Windows_NT ]; then
	printf '#!/bin/sh\ncase "$1 $2 $3" in "build --path "*/libs/core) exit 1;; esac\nexec c3c "$@"\n' > "$work/c3c-core-fails"
	chmod +x "$work/c3c-core-fails"
	out=$(C3C="$work/c3c-core-fails" "$c3ro" build -j 1 --keep-going 2>&1) && fail "a failed library passed"
	echo "$out" | grep -q 'cli (skipped)' || fail "a member of a failed library was not skipped: $out"
	echo "$out" | grep -q 'Compiling   cli' && fail "built a member of a failed library: $out"
fi

# add needs a package; a different request across members is a conflict
out=$("$c3ro" add "file:///${work#/}/leaf@v2" 2>&1) && fail "add at a virtual root"
echo "$out" | grep -q 'choose a member with -p' || fail "virtual root hint: $out"
before=$(cat c3ro.lock libs/util/c3ro.json | cksum)
out=$(cd libs/util && "$c3ro" add "file:///${work#/}/leaf@v2" 2>&1) && fail "conflict between members accepted"
echo "$out" | grep -q 'different requests for leaf' || fail "no conflict tree: $out"
[ "$(cat c3ro.lock libs/util/c3ro.json | cksum)" = "$before" ] || fail "a conflict changed files"

# settings in a member are ignored with a warning
sed -i.bak "s|^}\$|,\"overrides\": { \"leaf\": { \"git\": \"file:///${work#/}/leaf\", \"tag\": \"v2\" } }, \"c3c\": \"0.0.1\" }|" libs/util/c3ro.json && rm libs/util/c3ro.json.bak
out=$("$c3ro" build -p util 2>&1) || fail "build with member settings: $out"
echo "$out" | grep -q 'libs/util/c3ro.json: overrides, c3c ignored' || fail "no warning for member settings: $out"

# test stops at the first failing member
printf 'module cli_test @test;\nfn void fails()\n{\n\tassert(false);\n}\n' > apps/cli/test/cli_test.c3
out=$("$c3ro" test 2>&1) && fail "a failing member test passed"
echo "$out" | grep -q 'Testing   util' && fail "test went on after a failure: $out"
rm apps/cli/test/cli_test.c3

# a member of source libraries only is skipped by test; alone, it fails with a hint
cp libs/core/project.json libs/core/project.json.bak
sed -i.tmp '/"core_test"/d; s/"type": "source-lib" },/"type": "source-lib" }/' libs/core/project.json && rm libs/core/project.json.tmp
out=$("$c3ro" test 2>&1) || fail "test with a member without tests: $out"
echo "$out" | grep -q 'Skipping    core' || fail "core not skipped: $out"
out=$("$c3ro" test -p core 2>&1) && fail "test of a member without tests passed"
echo "$out" | grep -q 'nothing to test' || fail "no hint for a member without tests: $out"
mv libs/core/project.json.bak libs/core/project.json

# REQ-WS-001: a package inside the root but not a member stays standalone
(cd "$work" && "$c3ro" -q new demo --vcs none) && mv "$work/demo" examples-demo
(cd examples-demo && "$c3ro" -q build) || fail "standalone package inside the root"
grep -q 'examples-demo' c3ro.json && fail "standalone package was listed"

# REQ-WS-004: workspace add of a standalone package with its own lock
(cd "$work" && "$c3ro" -q new old --vcs none && cd old && "$c3ro" -q add "file:///${work#/}/leaf@v1") || fail "setup old"
mv "$work/old" apps/old
out=$("$c3ro" workspace add apps/old 2>&1) || fail "workspace add: $out"
grep -q '"apps/old"' c3ro.json || fail "apps/old not listed: $(cat c3ro.json)"
grep -q '"dependency-search-paths": \[ "../../.c3ro/deps" \]' apps/old/project.json || fail "old search path: $(cat apps/old/project.json)"
echo "$out" | grep -q 'can be deleted' || fail "no warning for the old lock: $out"
out=$("$c3ro" run 2>&1) && fail "run with two executables"
echo "$out" | grep -q 'cli/cli, old/old' || fail "run candidates: $out"

# workspace init keeps the dependencies of an existing c3ro.json
cd "$work"
"$c3ro" -q new top --vcs none
(cd top && "$c3ro" -q add "file:///${work#/}/leaf@v1" && "$c3ro" -q workspace init) || fail "workspace init"
grep -q '"workspace"' top/c3ro.json && grep -q '"leaf"' top/c3ro.json || fail "init lost something: $(cat top/c3ro.json)"
(cd top && "$c3ro" -q build) || fail "root package build after init"
# the root package builds as one of the members; a listed path without project.json fails
(cd top && "$c3ro" -q new libs/x --kind source-lib) || fail "member of a root package"
out=$(cd top && "$c3ro" build 2>&1) || fail "build root package and member: $out"
echo "$out" | grep -q '2 members' && echo "$out" | grep -q 'Compiling   top' && echo "$out" | grep -q 'Compiling   x' || fail "root package not built with its member: $out"
sed -i.bak 's|"libs/x"|"libs/x", "nope"|' top/c3ro.json && rm top/c3ro.json.bak
out=$(cd top && "$c3ro" build 2>&1) && fail "a member without project.json was accepted"
echo "$out" | grep -q 'member "nope" has no project.json' || fail "missing member message: $out"

# REQ-WS-005: "output" of "workspace" puts every member's output in <root>/<output>/<member>
cd "$work"
"$c3ro" -q new outws --kind workspace --vcs none
cd outws
sed -i.bak 's|\] }|], "output": "out" }|' c3ro.json && rm c3ro.json.bak
"$c3ro" -q new libs/lib --kind source-lib --vcs none
"$c3ro" -q new apps/app --vcs none
grep -q '"output": "out"' c3ro.json || fail "output lost when new rewrote c3ro.json: $(cat c3ro.json)"
(cd apps/app && "$c3ro" -q add ../../libs/lib) || fail "add a member in outws"
out=$("$c3ro" build 2>&1) || fail "build with a workspace output: $out"
echo "$out" | grep -q 'output: out/app/app' || fail "output path shown: $out"
[ -f out/lib/lib.c3l ] && { [ -f out/app/app ] || [ -f out/app/app.exe ]; } || fail "outputs not in out/: $(find out)"
[ ! -d apps/app/build ] && [ ! -d libs/lib/build ] || fail "a member's own build directory was used"
[ "$(cd apps/app && "$c3ro" -q run)" = "Hello from app!" ] || fail "run inside a member"
"$c3ro" -q test >/dev/null || fail "test with a workspace output"
out=$("$c3ro" clean 2>&1) || fail "clean: $out"
echo "$out" | grep -q 'removed out/app' || fail "clean output: $out"
[ ! -d out/app ] || fail "out/app left"
# REQ-DEP-010: a git dependency on a workspace picks a member by name; its sibling members come from the same tag
cd "$work"
"$c3ro" -q new pub --kind workspace --vcs none
cd pub
"$c3ro" -q new libs/beta --kind source-lib --vcs none
"$c3ro" -q new libs/alpha --kind source-lib --vcs none
"$c3ro" -q new apps/tool --vcs none
(cd libs/alpha && "$c3ro" -q add ../beta) || fail "alpha uses beta"
printf 'module beta;\nfn int two() => 2;\n' > libs/beta/src/beta.c3
printf 'module alpha;\nimport beta;\nfn int four() => beta::two() * 2;\n' > libs/alpha/src/alpha.c3
printf '.c3ro/\nbuild/\n' > .gitignore
git init -q -b main && git add -A && git commit -qm v1 && git tag v1
cd "$work"
"$c3ro" -q new user --vcs none
cd user
out=$("$c3ro" add "file:///${work#/}/pub@v1" 2>&1) && fail "a workspace with two libraries was added without a name"
echo "$out" | grep -q 'several libraries (alpha, beta); choose one with --name' || fail "several libraries: $out"
"$c3ro" -q add "file:///${work#/}/pub@v1" --name alpha || fail "add a member of a git workspace"
grep -q '"alpha": { "git": "file://.*pub", "tag": "v1" }' c3ro.json || fail "alpha in c3ro.json: $(cat c3ro.json)"
grep -q '"name": "beta", "source": "git", "location": "file://.*pub", "request": "tag:v1"' c3ro.lock || fail "beta not from the same tag: $(cat c3ro.lock)"
grep -q 'cache' c3ro.lock && fail "c3ro.lock has a cache path: $(cat c3ro.lock)"
printf 'module user;\nimport std::io, alpha;\nfn void main() => io::printfn("%%d", alpha::four());\n' > src/main.c3
[ "$("$c3ro" -q run)" = "4" ] || fail "run with a member of a git workspace"
"$c3ro" -q add "file:///${work#/}/pub@v1" --name beta || fail "beta directly from the same tag"
out=$("$c3ro" add "file:///${work#/}/pub@v1" --name gamma 2>&1) && fail "a missing member was accepted"
echo "$out" | grep -q "no library 'gamma'; it has alpha, beta" || fail "missing member: $out"
rm -rf .c3ro && "$c3ro" -q build || fail "build from the lock"
# without --name, the member named like the repository is taken
cd "$work"
git clone -q pub alpha
"$c3ro" -q new user2 --vcs none
cd user2
"$c3ro" -q add "file:///${work#/}/alpha@v1" || fail "the member named like the repository was not taken"
grep -q '"alpha": { "git": "file://.*alpha", "tag": "v1" }' c3ro.json || fail "alpha by repository name: $(cat c3ro.json)"
printf 'module user2;\nimport std::io, alpha;\nfn void main() => io::printfn("%%d", alpha::four());\n' > src/main.c3
[ "$("$c3ro" -q run)" = "4" ] || fail "run with the member named like the repository"
# update of one member moves its sibling members from the same repository too, so they share a commit
cd "$work"
"$c3ro" -q new user3 --vcs none
cd user3
"$c3ro" -q add "file:///${work#/}/pub" --branch main --name alpha || fail "add a member on a branch"
printf 'module user3;\nimport std::io, alpha;\nfn void main() => io::printfn("%%d", alpha::four());\n' > src/main.c3
[ "$("$c3ro" -q run)" = "4" ] || fail "run with a member on a branch"
(cd "$work/pub" && printf 'module beta;\nfn int two() => 3;\n' > libs/beta/src/beta.c3 && git commit -qam v2)
"$c3ro" -q update alpha || fail "update alpha"
[ "$("$c3ro" -q run)" = "6" ] || fail "update alpha left beta on the old commit"
[ "$(grep -o '"commit": "[0-9a-f]*"' c3ro.lock | sort -u | wc -l | tr -d ' ')" = 1 ] || fail "alpha and beta on two commits: $(cat c3ro.lock)"
"$c3ro" -q update beta || fail "update of a dependency of a dependency"
# a member reached by git is packed with what its c3ro.json asks for on the target built,
# not with the dependencies of a project.json committed on another platform
cd "$work"
case "$(uname -s)" in Darwin) os=macos other_os=linux ;; Linux) os=linux other_os=macos ;; *) os=windows other_os=linux ;; esac
"$c3ro" -q new multi --kind workspace --vcs none
cd multi
for m in ui here there; do "$c3ro" -q new libs/$m --kind source-lib --vcs none || fail "new libs/$m"; done
printf '{\n  "dependencies": {\n    "here": { "path": "../here", "platforms": [ "%s" ] },\n    "there": { "path": "../there", "platforms": [ "%s" ] }\n  }\n}\n' "$os" "$other_os" > libs/ui/c3ro.json
printf '{ "langrev": "1", "version": "0.1.0", "sources": [ "src/**" ], "output": "build", "dependency-search-paths": [ "../../.c3ro/deps" ], "dependencies": [ "there" ], "targets": { "ui": { "type": "source-lib" } } }\n' > libs/ui/project.json
printf 'module here;\nfn int n() => 5;\n' > libs/here/src/here.c3
printf 'module there;\nfn int n() => 7;\n' > libs/there/src/there.c3
# ui does not import them, so it compiles for either target
printf 'module ui;\nfn int n() => 6;\n' > libs/ui/src/ui.c3
printf '.c3ro/\nbuild/\n' > .gitignore
git init -q -b main && git add -A && git commit -qm v1 && git tag v1
cd "$work"
"$c3ro" -q new mui --vcs none
cd mui
printf 'module mui;\nimport std::io, ui;\nfn void main() => io::printfn("%%d", ui::n());\n' > src/main.c3
out=$("$c3ro" add "file:///${work#/}/multi@v1" --name ui 2>&1) || fail "add a member whose project.json is for another platform: $out"
[ "$("$c3ro" -q run)" = "6" ] || fail "run with a member whose project.json is for another platform"
manifest=$(unzip -p .c3ro/deps/ui.c3l manifest.json)
echo "$manifest" | grep -q '"here"' && ! echo "$manifest" | grep -q '"there"' || fail "ui.c3l for this platform: $manifest"
# a cross build gets the other target's list; the one for this target stays as it was
"$c3ro" -q check --target "$other_os-x64" || fail "check --target $other_os-x64"
manifest=$(unzip -p .c3ro/deps/ui.c3l manifest.json)
echo "$manifest" | grep -q '"there"' && ! echo "$manifest" | grep -q '"here"' || fail "ui.c3l for $other_os: $manifest"
[ "$("$c3ro" -q run)" = "6" ] || fail "run after a cross check"

# REQ-CLI-007: package puts every library member into dist/ at the root, named by version
cd "$work/pub"
out=$("$c3ro" package 2>&1) || fail "package: $out"
echo "$out" | grep -q 'output: dist/alpha-0.1.0.c3l' && echo "$out" | grep -q 'output: dist/beta-0.1.0.c3l' || fail "package output: $out"
[ -f dist/alpha-0.1.0.c3l ] && [ -f dist/beta-0.1.0.c3l ] || fail "dist: $(ls dist)"
[ ! -f dist/tool-0.1.0.c3l ] || fail "a program was packaged"
rm -rf dist
(cd libs/beta && "$c3ro" -q package) || fail "package inside a member"
[ -f dist/beta-0.1.0.c3l ] && [ ! -f dist/alpha-0.1.0.c3l ] || fail "package in a member: $(ls dist)"
out=$(cd apps/tool && "$c3ro" package 2>&1) && fail "a program was packaged"
echo "$out" | grep -q 'no source-lib target to package' || fail "package of a program: $out"
sed -i.bak 's/"version": "0.1.0",//' libs/beta/project.json && rm libs/beta/project.json.bak
out=$("$c3ro" package 2>&1) && fail "a library without a version was packaged"
echo "$out" | grep -q 'libs/beta/project.json has no "version"' || fail "no version: $out"
# a library rewrites its .c3l in .c3ro/deps while it builds, and c3c opens every .c3l there:
# a member that does not use the library must not build at the same time
cd "$work"
"$c3ro" -q new par --kind workspace --vcs none
cd par
"$c3ro" -q new libs/shapes --kind source-lib --vcs none
"$c3ro" -q new apps/viewer --vcs none
"$c3ro" -q new apps/bench --vcs none
(cd apps/viewer && "$c3ro" -q add ../../libs/shapes)
for k in 1 2 3 4 5 6 7 8; do
	out=$("$c3ro" -q build 2>&1) || fail "build $k of a library and a member that does not use it: $out"
done

# a library whose name is known only after it is fetched still conflicts with another member's request
cd "$work"
"$c3ro" -q new adoptws --kind workspace --vcs none
cd adoptws
"$c3ro" -q new libs/mylib --kind source-lib --vcs none
"$c3ro" -q new apps/a --vcs none
"$c3ro" -q new apps/b --vcs none
(cd "$work" && "$c3ro" -q new mylib --kind source-lib --vcs none && mv mylib othermylib)
(cd apps/a && "$c3ro" -q add ../../libs/mylib) || fail "add mylib to a"
before=$(cat c3ro.lock apps/b/c3ro.json | cksum)
out=$(cd apps/b && "$c3ro" add ../../../othermylib 2>&1) && fail "another mylib was accepted next to a's"
echo "$out" | grep -q 'different requests for mylib' || fail "no conflict for an adopted name: $out"
[ "$(cat c3ro.lock apps/b/c3ro.json | cksum)" = "$before" ] || fail "a conflicting add changed files"
# workspace add of a package named like a member fails and leaves c3ro.json as it was
(cd "$work" && "$c3ro" -q new a --vcs none) && mkdir other && mv "$work/a" other/a
before=$(cksum < c3ro.json)
out=$("$c3ro" workspace add other/a 2>&1) && fail "a second member named a was added"
echo "$out" | grep -q "two members are named 'a'" || fail "duplicate member name: $out"
[ "$(cksum < c3ro.json)" = "$before" ] || fail "a failed workspace add changed c3ro.json"
# test <target> at the root tests only the members that have that target
out=$("$c3ro" test mylib_test 2>&1) || fail "test of one target in a workspace: $out"
echo "$out" | grep -q 'Testing *mylib' || fail "test target not run: $out"
echo "$out" | grep -q 'Testing *a$' && fail "a member without the target was tested: $out"

# REQ-WS-006: "platforms" of a member leave it out elsewhere; -p builds only the dependencies of what it picks
cd "$work"
"$c3ro" -q new plat --kind workspace --vcs none
cd plat
sed -i.tmp 's|^{|{ "recipes": { "policy": "allow" },|' c3ro.json && rm -f c3ro.json.tmp
for m in here elsewhere heavy; do "$c3ro" -q new $m --vcs none || fail "new $m"; done
sed -i.tmp 's|^{|{ "platforms": [ "plan9" ],|' elsewhere/c3ro.json && rm -f elsewhere/c3ro.json.tmp
mkdir boom && echo 'error("boom recipe ran")' > boom/c3ro.build.lua
printf '{\n  "dependencies": { "boom": { "path": "../boom" } }\n}\n' > heavy/c3ro.json
out=$("$c3ro" build -p here 2>&1) || fail "-p built the dependencies of another member: $out"
echo "$out" | grep -q 'boom recipe ran' && fail "-p ran the recipe of another member's dependency: $out"
grep -q '"name": "boom".*"recipe": "[0-9a-f]\{64\}"' c3ro.lock || fail "-p left another member's dependency or its recipe out of c3ro.lock: $(cat c3ro.lock)"
out=$("$c3ro" build 2>&1) && fail "the recipe that fails was not run by a build of every member"
echo "$out" | grep -q 'boom recipe ran' || fail "build of every member: $out"
out=$("$c3ro" build --exclude heavy 2>&1) || fail "build with a member for other platforms: $out"
echo "$out" | grep -q 'Skipping *elsewhere' || fail "the member for other platforms was not skipped: $out"
echo "$out" | grep -q 'Compiling *elsewhere' && fail "the member for other platforms was built: $out"
out=$("$c3ro" build -p elsewhere 2>&1) && fail "-p built a member for other platforms"
echo "$out" | grep -q "member 'elsewhere' is not for" || fail "-p of a member for other platforms: $out"
# a member built as a path dependency gets its project.json for this target, though -p did not pick it
for m in uses shared; do "$c3ro" -q new $m --kind source-lib --vcs none || fail "new $m"; done
printf '{\n  "dependencies": { "shared": { "path": "../shared" } }\n}\n' > uses/c3ro.json
printf '{\n  "dependencies": { "ghost": { "path": "../ghost", "platforms": [ "plan9" ] } }\n}\n' > shared/c3ro.json
out=$("$c3ro" build -p uses 2>&1) || fail "-p with a member that has a dependency for another platform: $out"
# shared/project.json as c3ro wrote it on plan9, with ghost (c3ro.lock has it on every platform)
printf '{ "langrev": "1", "version": "0.1.0", "sources": [ "src/**" ], "output": "build", "dependency-search-paths": [ "../.c3ro/deps" ], "dependencies": [ "ghost" ], "targets": { "shared": { "type": "source-lib" } } }\n' > shared/project.json
out=$("$c3ro" build -p uses 2>&1) || fail "-p with a member's project.json for another platform: $out"
grep -q ghost shared/project.json && fail "the used member's project.json kept another platform's dependency: $(cat shared/project.json)"
# the same in a test of every member (which skips library members): shared is packed again after its project.json is written, so consumer finds no ghost
"$c3ro" -q new consumer --vcs none || fail "new consumer"
printf '{\n  "dependencies": { "shared": { "path": "../shared" } }\n}\n' > consumer/c3ro.json
"$c3ro" -q build -p consumer || fail "build -p consumer"
printf '{ "langrev": "1", "version": "0.1.0", "sources": [ "src/**" ], "output": "build", "dependency-search-paths": [ "../.c3ro/deps" ], "dependencies": [ "ghost" ], "targets": { "shared": { "type": "source-lib" } } }\n' > shared/project.json
out=$("$c3ro" test --exclude heavy 2>&1) || fail "a test of every member with a project.json for another platform: $out"
unzip -p shared/build/shared.c3l manifest.json | grep -q ghost && fail "shared.c3l was packed from the old project.json"
# a library reached first through a request for another platform is still built and listed for a member that needs it here
for m in early late vk; do "$c3ro" -q new $m --kind source-lib --vcs none || fail "new $m"; done
printf '{\n  "dependencies": { "vk": { "path": "../vk", "platforms": [ "plan9" ] } }\n}\n' > early/c3ro.json
printf '{\n  "dependencies": { "vk": { "path": "../vk" } }\n}\n' > late/c3ro.json
out=$("$c3ro" build --exclude heavy 2>&1) || fail "build with a library asked for first for another platform: $out"
grep -q '"vk"' late/project.json || fail "a dependency asked for first for another platform was left out: $(cat late/project.json)"
grep -q '"vk"' early/project.json && fail "a dependency for another platform was listed: $(cat early/project.json)"
[ -e .c3ro/deps/vk.c3l ] || fail "a dependency asked for first for another platform was not linked"
echo "workspace e2e ok"
