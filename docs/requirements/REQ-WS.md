# Workspace requirements

A workspace is several packages in one repository that share one dependency resolution (ADR-0012).

## REQ-WS-001: Workspace root and members

| Item | Value |
|------|-------|
| ID | REQ-WS-001 |
| Priority | Should |
| Status | Draft |

### Description

A `c3ro.json` with a `workspace` key makes its directory a workspace root:

```json
{
  "workspace": { "members": ["libs/*", "apps/cli"] },
  "dependencies": {}
}
```

- `members` holds paths and globs relative to the root (`*` and `?` within a path segment, `**` for any depth). A glob matches directories that contain a `project.json`; a plain path without a `project.json` is an error. There is no `exclude`
- The root may also be a package itself (a `project.json` next to the workspace `c3ro.json`), or only hold the workspace (a virtual root)
- A member's name is its directory's name; two members with the same name are an error
- c3ro finds the workspace by walking up from the current directory to the first `c3ro.json` with a `workspace` key. A package below it that `members` does not list is a standalone package, as before; `-v` says so
- Workspaces do not nest: `workspace` in a member's `c3ro.json` is an error

### Acceptance criteria

- [x] Globs and plain paths find the members; a plain path without `project.json` fails with its path
- [x] A package inside the root but outside `members` builds on its own, with its own lock
- [x] A root that is also a package builds as one of the members

### Dependencies

- REQ-DEP-001

## REQ-WS-002: Shared dependencies

| Item | Value |
|------|-------|
| ID | REQ-WS-002 |
| Priority | Should |
| Status | Draft |

### Description

- The dependencies of all members (and of the root package) are resolved as one tree, wherever the command runs. A library has one version in the whole workspace; different requests are a conflict (REQ-DEP-007)
- `c3ro.lock` and `.c3ro/` exist only at the root. `requested-by` names the member that asked
- Each member's `project.json` gets the root's `.c3ro/deps` as a relative path (for example `../../.c3ro/deps`) in `dependency-search-paths`, replacing its own `.c3ro/deps`, and only its own dependencies (direct and transitive) in `dependencies`
- Members depend on each other with ordinary path dependencies (`c3ro add ../../libs/core`); there is no special syntax. Path dependencies inside the root are recorded in the lock relative to the root
- `overrides`, `c3c`, `fetch-url`, `cc`, `fmt`, `recipes` and `bundle` are read from the root's `c3ro.json` only. In a member they are ignored with a warning (for `c3c`, only when it differs from the root's). Members created by `new` get no `c3c`
- Recipes in `recipes/<name>.lua` are looked up at the root only; a `recipes/` directory in a member gets a warning. The `build` key and a dependency's own `c3ro.build.lua` work as before
- A member's own `c3ro.lock` and `.c3ro/` are left alone and unused, with a warning that they can be deleted

### Acceptance criteria

- [x] Two members that need the same git library get it once, in the root's lock, with both names in `requested-by`
- [x] Two members that ask for different tags of one library fail with the dependency tree
- [x] A member that was a standalone package has its `project.json` pointed at the root's `.c3ro/deps`
- [x] `overrides` in a member is ignored with a warning

### Dependencies

- REQ-WS-001, REQ-DEP-005, REQ-DEP-006, REQ-DEP-007, REQ-LUA-002

## REQ-WS-003: Commands in a workspace

| Item | Value |
|------|-------|
| ID | REQ-WS-003 |
| Priority | Should |
| Status | Draft |

### Description

`build`, `run`, `test` and `clean` choose their members by where they run:

- At the root: every member (and the root package)
- Inside a member: that member only
- `-p <name>` picks one member anywhere in the workspace; `--workspace` picks all of them; `--exclude <name>` (repeated, or `a,b`) picks all but those, from anywhere, and does not go with `-p`

Several members are built and tested in parallel, up to `-j <n>` at once (default: the number of CPUs, at most 8; `-j 1` runs them one at a time with output as it comes). A member starts only after the members it has path dependencies on, since building a library member repacks the `.c3l` its users read. `build` also builds members with a source-lib target one at a time before every other member, because c3c opens every `.c3l` in `.c3ro/deps`, used or not; each member's output is shown after the runs, in dependency order, then by name. The first failure stops members that have not started (and the members that depend on the failed one); `--keep-going` builds the rest. Afterwards c3ro lists the failed members, and the exit code is the first failure's. Diagnostics show paths relative to the workspace root. `run` needs one executable target: if the chosen members have several, c3ro lists them as `<member>/<target>` and asks for `-p` (or the target name when it is unique). `test` skips members with only source-lib targets (c3c has nothing to run there) and says so; when no chosen member is left, it fails with a hint to add a `test` target. `clean --deps` removes the root's `.c3ro/`. `--target` (REQ-CLI-005) applies to every chosen member, with the root's `cc`.

`add` and `remove` edit the `c3ro.json` of the package the command runs in (a member, or the root package), or of `-p <name>`. At a virtual root they need `-p`. `fetch` and `update` always resolve the whole workspace and write the root's lock.

### Acceptance criteria

- [x] `c3ro build` at the root builds every member, libraries before the programs that use them
- [x] `c3ro build` in a member builds only it; `-p` and `--workspace` override that
- [x] `--exclude util` and `--exclude cli,util` leave those members out; an unknown name fails, and `-p` with `--exclude` exits 2
- [x] `c3ro add` at a virtual root without `-p` fails with a hint
- [x] `c3ro test` stops at the first member whose tests fail, with its exit code
- [x] `c3ro test` skips a member with only source-lib targets; `-p` on that member fails with a hint
- [x] Members build in parallel, a library before its users; `-j 1` and `--keep-going` change that as described
- [x] A program that does not use a library member does not build while the library does (repeated builds pass)
- [x] A cross build at the root builds every member for the target (checked in CI on macOS and Linux)

### Dependencies

- REQ-WS-002, REQ-CLI-002, REQ-DEP-009

## REQ-WS-004: Creating workspaces and members

| Item | Value |
|------|-------|
| ID | REQ-WS-004 |
| Priority | Should |
| Status | Draft |

### Description

- `c3ro new <dir> --kind workspace` creates a virtual root: `c3ro.json` with an empty `members` list, `.gitignore` and `README.md`, and runs `git init` (`--vcs none` skips it). The interactive `new` offers the kind too
- `c3ro new <path>` and `c3ro init` inside a workspace create a member: the name is the last part of the path, the path is added to `members` unless a member glob already matches it, and no git repository is created
- `c3ro workspace init` turns the current directory into a workspace root: it adds `workspace` to an existing `c3ro.json` (the root package keeps its dependencies) or writes a new one
- `c3ro workspace add <dir>` adds an existing package to `members` (unless a glob matches it) and resolves the workspace

### Acceptance criteria

- [x] `c3ro new repo --kind workspace`, then `c3ro new libs/core --kind source-lib` and `c3ro new apps/cli` in it, gives a workspace that builds from the root
- [x] `c3ro workspace add` of a standalone package makes it a member and points its `project.json` at the root's `.c3ro/deps`
- [x] `c3ro workspace init` keeps the dependencies of an existing `c3ro.json`

### Dependencies

- REQ-WS-001, REQ-CLI-001

## REQ-WS-005: Output at the workspace root

| Item | Value |
|------|-------|
| ID | REQ-WS-005 |
| Priority | Could |
| Status | Draft |

### Description

`"output"` in the root's `"workspace"` (`{ "members": [...], "output": "build" }`) puts the output of every member in `<root>/<output>/<member name>/` instead of the member's own `output` of `project.json` (ADR-0016). Without it, nothing changes.

- c3ro passes `--build-dir` and `--output-dir` to c3c for each member, and for a member built as a path dependency of another member; `project.json` is not changed. A cross build goes to `<root>/<output>/<member>/<os-arch>/`
- The root package, when the root is one, keeps its own `output`
- `"output"` is a relative directory inside the root without `.` or `..` parts
- `run` finds the program there, `clean` removes `<root>/<output>/<member>/`, and messages show paths from the root

### Acceptance criteria

- [x] With `"output": "out"`, `build` puts a library's `.c3l` and a program in `out/<member>/`, and no member gets its own build directory
- [x] `run` inside a member, `test` and `clean` work with it, and c3ro keeps `"output"` when it rewrites `c3ro.json`
- [x] An absolute path or one with `..` is rejected

### Dependencies

- REQ-WS-001, REQ-WS-003

## REQ-WS-006: Building only what the command builds

| Item | Value |
|------|-------|
| ID | REQ-WS-006 |
| Priority | Should |
| Status | Draft |

### Description

A workspace can hold members for one platform (a macOS backend) and members that need costly dependencies (an SDL3 recipe). `build`, `check`, `run`, `test` and `package` build only the dependencies of what they chose, and leave out members for other platforms.

- `"platforms": [ "macos" ]` in a member's `c3ro.json` names the OSes or targets (`linux-x64`) it is for, as `"platforms"` of a dependency does (REQ-DEP-013). On another target those commands leave it out with a `Skipping` line, and `-p` naming it fails. Other commands (`add`, `fetch`, `tree`, ...) still work on it. In the root's own `c3ro.json` the key is ignored with a warning
- The dependencies of packages a command does not build (not chosen with `-p` or `--exclude`, or for other platforms) are resolved and locked as before, so `c3ro.lock` stays the same, but not fetched beyond what locking needs, not built by recipes and not asked about for trust. Their `project.json` and links in `.c3ro/deps` are left as they are. A member that a chosen one uses through a path dependency (for this target) is built with it, so its `project.json` is written for this target too
- A library that a built package and an idle one both need is built: the packages that build are resolved first

### Acceptance criteria

- [x] `build -p here` does not run the recipe of a dependency of another member, and that dependency is in `c3ro.lock`
- [x] A member with `"platforms": [ "plan9" ]` is skipped by `build` with a `Skipping` line, and `build -p` of it fails
- [x] `build -p uses`, where uses has a path dependency on the member shared, rewrites a `project.json` of shared that lists a dependency for another platform
- [x] `test` of every member, which skips the library member shared, packs `shared.c3l` from the `project.json` it has just written, so a member that uses shared builds

### Dependencies

- REQ-WS-002, REQ-WS-003, REQ-DEP-013
