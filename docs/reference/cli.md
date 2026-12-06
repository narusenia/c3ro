# Command-line reference

```text
c3ro <command> [options]
```

c3ro finds the project from the current directory: the nearest `project.json` upwards, or the workspace root above it (see [Workspaces](#workspaces)). Options can come before or after the command. Everything after `--` goes to the program (`run`) or to c3c's test runner (`test`).

Exit codes: `0` on success; for `build`, `test` and `run`, c3c's or the program's exit code; `1` for other failures; `2` for a wrong command line.

The files c3ro reads and writes are described in [configuration.md](configuration.md), Lua build recipes in [recipes.md](recipes.md).

## Commands

| Command | What it does |
|---------|--------------|
| [`new [name]`](#new-and-init) | Create a project in a new directory |
| [`init`](#new-and-init) | Create a project in the current directory |
| [`build [target]`](#build) | Build the project |
| [`check [target]`](#check) | Check the sources as `build` would, without writing output |
| [`run [target] [-- args]`](#run) | Build and run an executable target |
| [`test [target] [-- options]`](#test) | Build and run the tests |
| [`clean`](#clean) | Remove build output |
| [`fmt`](#fmt) | Format the sources with c3fmt |
| [`package`](#package) | Build the source-lib targets into `dist/<name>-<version>.c3l`, or one library with everything it needs into `dist/bundle/<name>.c3l` (`--bundle`) |
| [`add <spec>`](#add) | Add a dependency |
| [`remove <name>`](#remove) | Remove a dependency |
| [`fetch`](#fetch) | Get every dependency as `c3ro.lock` says |
| [`update [name]`](#update) | Resolve dependencies again and rewrite `c3ro.lock` |
| [`tree`](#tree-why-and-outdated) | Show the resolved dependency tree |
| [`why <name>`](#tree-why-and-outdated) | Show which packages and libraries ask for a library |
| [`outdated`](#tree-why-and-outdated) | List dependencies with newer tags, versions or branch commits |
| [`cache [list\|clean\|prune]`](#cache) | Show or empty the shared cache |
| [`search [query]`](#search-and-info) | List registry libraries |
| [`info <ns/name>`](#search-and-info) | Show a registry library's versions and checksums |
| [`x [task] [-- args]`](#x) | Run a task of `c3ro.json`'s `"tasks"`, or list them |
| [`completions <shell>`](#completions) | Print a completion script for bash, zsh, fish or PowerShell |
| [`workspace init`](#workspace-init) | Make the current directory a workspace root |
| [`workspace add <dir>`](#workspace-add) | Add a package to the workspace's members |

## Global options

| Option | Meaning |
|--------|---------|
| `-q`, `--quiet` | Print only errors and warnings (c3c's diagnostics, and lines of other tools such as the linker that contain `warning:`), and the `Test Result:` line of `test`. Other c3c output is shown only when the command fails |
| `-v`, `--verbose` | Also print every command c3ro runs (`c3c`, `git`, recipe commands) and c3c's raw output |
| `--strict` | Fail, instead of warning, when `c3c --version` differs from `"c3c"` in `c3ro.json` |
| `--locked` | `build`, `check`, `run`, `test`, `package`, `tree`, `why`, `outdated`: fail when `c3ro.lock` does not match `c3ro.json` (or a recipe changed) instead of updating it |
| `--offline` | Use only what the cache holds: no `git fetch` or clone, no registry download (also for `update`, which then resolves from the mirrors). A dependency not in the cache fails. Not with `search` or `info`; commands that a recipe runs are not checked |
| `-p`, `--package <member>` | In a workspace: work on this member |
| `--workspace` | In a workspace: work on every member |
| `--exclude <member>` | In a workspace: work on every member but this one; repeat it or give `a,b`. Not with `-p` |
| `-j`, `--jobs <n>` | In a workspace: build or test `n` members at once (default: the number of CPUs, at most 8) |
| `--keep-going` | In a workspace: go on with the other members after one fails |
| `-V`, `--version` | Print the version of c3ro and its Lua |
| `-h`, `--help` | Print the help |

c3ro's status lines go to stderr, so `c3ro run | other` gets only the program's output.

## new and init

```text
c3ro new [name] [--kind <kind>] [--vcs git|none] [--mise]
c3ro init [--kind <kind>] [--vcs git|none] [--mise]
```

`new <name>` creates the directory `<name>` with `project.json`, `c3ro.json`, `.gitignore`, `README.md`, a source file and a test. `new` without a name asks for the name, the kind and git, and needs a terminal. `init` creates the project in the current directory, takes the name from the directory and keeps files that already exist. A directory that is not empty is never overwritten.

The name must be a C3 module name: a lower case letter, then `a`–`z`, `0`–`9` or `_`, at most 31 characters.

`init` in a project that already has `project.json`, such as one made with `c3c init`, adds only `c3ro.json` and `/.c3ro/` in `.gitignore`. `project.json` stays as it is, and the libraries it lists (such as those in `lib/`) keep working next to the ones you `add`. Inside a workspace it also adds the project as a member and leaves `"c3c"` to the root's `c3ro.json`.

| Option | Meaning |
|--------|---------|
| `--kind <kind>` | `exe` (default), `static-lib`, `dynamic-lib`, `source-lib`, or `workspace` (a workspace root, see [Workspaces](#workspaces)) |
| `--vcs git\|none` | Run `git init` (default `git`) |
| `--mise` | Also write `mise.toml` pinning the c3c you have |

Library kinds get `src/<name>.c3` instead of `src/main.c3`; a `source-lib` also gets a `<name>_test` target, because c3c cannot test a source-lib target. Inside a workspace, `new <path>` and `init` create a member and add it to `"members"`.

## build

```text
c3ro build [target] [-O<level>] [--target <os-arch>] [--locked]
```

Brings the dependencies up to date (no network when `c3ro.lock` is satisfied, see [Lock file](#the-lock-file)), then runs `c3c build` for every target of `project.json`, or for `target`. c3c's errors are shown with the source lines around them.

| Option | Meaning |
|--------|---------|
| `-O0` … `-O5`, `-Os`, `-Oz` | Optimization level for this build instead of `"opt"` in `project.json` |
| `--target <os-arch>` | Cross-build for c3c's target name, such as `linux-x64` or `macos-aarch64`. The output goes to `<output>/<os-arch>/`. The host's own target is not a cross build and builds into `<output>/` |

For a cross build, the C compiler (for C sources, linking and recipes) is `"cc"` of `c3ro.json` for that target, else `cc -arch <arch>` between macOS targets, else `<arch>-linux-gnu-gcc` between Linux targets.

## check

```text
c3ro check [target] [--target <os-arch>] [--locked]
```

Does what `build` does, dependencies and workspace members included, but c3c only checks the sources (`c3c build -C`): errors and warnings show as for `build`, and nothing is written.

## run

```text
c3ro run [target] [-O<level>] [--locked] [-- args]
```

Builds, then runs the executable target. Arguments after `--` go to the program, and its stdin, stdout, stderr and exit code are passed through. When the project (or the chosen workspace members) has several executable targets, name one, or use `-p` in a workspace. `--target` is refused unless it names the host.

Without `--target`, c3ro builds for the host. When c3c's default target is another one (the c3c release for Linux aarch64 defaults to `linux-x64`), c3ro passes `--target <host>` to c3c itself; `-v` shows it.

## test

```text
c3ro test [target] [-O<level>] [--target <host>] [--locked] [-- runner options]
```

Builds and runs the test targets with `c3c test`, or only `target`; the exit code is 1 when a test fails. In a workspace, `test <target>` tests the members that have that target. Options after `--` go to c3c's test runner, such as `--test-show-output` (show what tests print) or `--test-filter <name>`. In a workspace, members with only source-lib targets are skipped. `--target` is refused unless it names the host.

## clean

```text
c3ro clean [--deps]
```

Removes the output directory of `project.json`. `--deps` also empties `.c3ro/` (the dependency links), all but its `lock`; the global cache is never removed. `clean` waits for another c3ro that is building in the project. c3ro refuses an `"output"` that is absolute or contains `.` or `..`.

## fmt

```text
c3ro fmt [--check]
```

Formats the `.c3` and `.c3i` files of `"sources"` and `"test-sources"` in `project.json` with [c3fmt](https://github.com/lmichaudel/c3fmt), and lists the files it changed. `--check` changes nothing and fails when a file is not formatted.

- c3fmt is `$C3FMT`, else `c3fmt` from `PATH` (c3c's release archives include it)
- Settings come from `"fmt"` in `c3ro.json` ([configuration.md](configuration.md#fmt)); `.c3fmt` files are not read
- In a workspace, members are chosen as for `build`, and `"fmt"` is read from the root

## package

```text
c3ro package [--locked]
c3ro package --bundle [-p <member>] [--name <name>] [--locked]
```

Builds every source-lib target and copies it to `dist/<name>-<version>.c3l` at the project or workspace root, for a release page or for users of c3c alone. `<version>` is `"version"` of `project.json`; a library without one fails. Dependencies are not bundled: c3c names them in the `.c3l`'s `manifest.json`. In a workspace, members without a source-lib target are skipped.

With `--bundle`, it packs one library and every library it needs (members, git, registry and recipe-built libraries, as `c3ro.lock` records them) into `dist/bundle/<name>.c3l`. A user of c3c alone then lists one library and keeps the file name as it is. In a workspace with more than one library, pick it with `-p`. C flags for one OS or target go in `"bundle": { "cflags": { "macos": "..." } }` of the root's `c3ro.json`.

| Option | Meaning |
|--------|---------|
| `--bundle` | One `.c3l` with every library it needs |
| `--name <name>` | With `--bundle`: the library's name and file name (default: the source-lib target's name) |

Each library goes below `<lib>/` in the bundle, and their linked libraries into one `linked-libs/`. The bundle supports the targets every library supports. A module may span libraries, as it may without a bundle. It fails when two libraries have a linked library file of the same name, when C sources have different `cflags`, or when a library uses a manifest key that applies to all of a library (`exec`, `cc`, `templates`, per-target `cflags`).

## add

```text
c3ro add <spec> [--name <name>] [--tag|--rev|--branch <ref>] [--build <recipe.lua>]
```

Adds a dependency to `c3ro.json`, fetches it, and updates `c3ro.lock` and `project.json`. When anything fails, `c3ro.json` and `c3ro.lock` stay as they were.

| Spec | Dependency |
|------|------------|
| `./path`, `../path` | A path dependency: a c3ro or c3c project with a source-lib target, an unpacked `.c3l`, or a `.c3l` file (`./vendor/foo-1.2.0.c3l` is named `foo`) |
| `github:user/repo@v1.0` | A git dependency on the tag `v1.0` |
| `github:user/repo#51b7f2a` | A git dependency on a commit |
| `https://…`, `git@…` | A git URL; give the ref with `--tag`, `--rev` or `--branch` |
| `ns/name@version` | A registry library (the version is required) |

| Option | Meaning |
|--------|---------|
| `--name <name>` | The dependency's name in `c3ro.json` (default: the library's own name). For a repository that is a workspace, the member to use |
| `--tag`, `--rev`, `--branch <ref>` | Which commit of a git dependency. A branch moves only on `update` |
| `--build <file>` | A Lua recipe that builds the dependency ([recipes.md](recipes.md)) |

When a git or path dependency is a workspace with several libraries, c3ro takes the member named like `--name`, else the one named like the repository, else the only library; otherwise `add` lists the members.

In a workspace, `add` edits the `c3ro.json` of the member you are in, or of `-p <member>`.

## remove

```text
c3ro remove <name>
```

Removes the dependency from `c3ro.json` and updates `c3ro.lock` and `project.json`.

## fetch

```text
c3ro fetch
```

Makes `.c3ro/deps/` match `c3ro.lock`, without moving branches or registry entries. Creates the lock file when it is missing and updates it when it does not match `c3ro.json`. `build`, `run`, `test` and `package` do this themselves.

## update

```text
c3ro update [name]
```

Resolves the dependencies again (every one, or `name`, which may be any library in `c3ro.lock`), moves branches to their latest commit, takes the checksum a registry publishes now, and rewrites `c3ro.lock`. The other members of `name`'s git repository move with it, so they stay on one commit.

## tree, why and outdated

```text
c3ro tree [--locked] [--offline]
c3ro why <name> [--locked] [--offline]
c3ro outdated [--locked] [--offline]
```

They first update `c3ro.lock` as `build` would, then print to stdout.

- `tree`: each package, then the libraries it asks for, nested, with where each comes from. A library already shown is marked `(*)`
- `why <name>`: every chain from a package to the library, such as `cli → core → leaf`
- `outdated`: git dependencies on a tag that has a higher version-like tag (`v1.10` is higher than `v1.9`), git dependencies on a branch that moved, and registry libraries with a newer version. It changes nothing: move a branch with `update <name>`, and change the tag or version in `c3ro.json`

## cache

```text
c3ro cache [list]
c3ro cache clean
c3ro cache prune [--days <n>]
```

`list` (the default) prints the cache directory and how many entries and bytes `git/`, `src/`, `built/` and `registry/` hold. c3ro marks the entries a build uses; `prune` removes those no build used for 30 days (or `--days <n>`), and `clean` removes them all. Both wait for projects that are resolving dependencies. What is removed comes back on the next build that needs it; until then, plain `c3c build` in such a project needs `c3ro fetch`.

## search and info

```text
c3ro search [query]
c3ro info <ns/name>
```

Browse the registry of `"fetch-url"` (c3c's default without one). `query` is part of `ns/name`, or `tag:<tag>`. `info` lists the versions and checksums and shows the `c3ro add` line for the latest version.

## x

```text
c3ro x [task] [-- args]
```

Runs a task of `"tasks"` in `c3ro.json` ([configuration.md](configuration.md#tasks)) in the directory of that file, with `args` added; without a task, lists them. In a workspace it looks in the member you are in (or `-p`), then at the root. c3ro lets go of the project lock first, so a task may run c3ro itself. The exit code is the task's.

## completions

```text
c3ro completions bash|zsh|fish|powershell
```

Prints a completion script, built from the help text:

| Shell | Load it |
|-------|---------|
| bash | `eval "$(c3ro completions bash)"` in `~/.bashrc` |
| zsh | `source <(c3ro completions zsh)` in `~/.zshrc`, or save it as `_c3ro` in a directory of `$fpath` |
| fish | `c3ro completions fish > ~/.config/fish/completions/c3ro.fish` |
| PowerShell | `c3ro completions powershell \| Out-String \| Invoke-Expression` in `$PROFILE` |

## workspace init

```text
c3ro workspace init
```

Makes the current directory a workspace root: adds `"workspace"` to its `c3ro.json`, or writes a new one. A package already there stays the root package.

## workspace add

```text
c3ro workspace add <dir>
```

Adds an existing package to `"members"` (unless a member glob already matches it) and resolves the workspace.

## Workspaces

A workspace is a directory whose `c3ro.json` has a `"workspace"` key, with member packages below it that share one `c3ro.lock` and one `.c3ro/` at the root ([configuration.md](configuration.md#workspace)).

Which members a command works on:

- At the root: every member (and the root package, when there is one)
- Inside a member: that member
- `-p <member>`: that member, from anywhere in the workspace; `--workspace`: every member

Members are built in parallel (`-j`), each after the members it depends on through path dependencies. `build` first builds the library members (with a source-lib target) one at a time, since c3c reads every library in `.c3ro/deps` while another member builds. The first failure stops the members that have not started, unless `--keep-going`. `add` and `remove` edit one package's `c3ro.json` (at a root without a package of its own they need `-p`); `fetch` and `update` always resolve the whole workspace.

`build`, `check`, `run`, `test` and `package` build only the dependencies of the members they work on: the others' dependencies stay in `c3ro.lock` but are not built, so `build -p flex` does not build a recipe that only another member needs. A member whose `c3ro.json` has `"platforms"` not naming the target (such as `[ "macos" ]` on Linux) is left out of them with a `Skipping` line ([configuration.md](configuration.md#c3rojson)).

## Several c3ro processes

Several c3ro commands may run in one project or workspace at once. Each takes `.c3ro/lock` before it reads `c3ro.json` and keeps it while it resolves and builds; another one prints `Waiting` until it is free. `run` gives it up once the program has started, so the program may run c3ro itself. Projects that share the cache also wait for each other while they resolve dependencies.

## Environment variables

| Variable | Meaning |
|----------|---------|
| `C3C` | The c3c command (default `c3c` from `PATH`) |
| `C3FMT` | The c3fmt command for `fmt` (default `c3fmt` from `PATH`) |
| `C3RO_CACHE` | The global cache directory |
| `XDG_CACHE_HOME` | Without `C3RO_CACHE`, the cache is `$XDG_CACHE_HOME/c3ro` (default `~/.cache/c3ro`; on Windows `%LOCALAPPDATA%\c3ro`) |
| `NO_COLOR` | No colors or escape sequences |
| `FORCE_COLOR` | Colors even when the output is not a terminal |
