# CLI requirements (commands and output)

## REQ-CLI-001: `c3ro new`

| Item | Value |
|------|-------|
| ID | REQ-CLI-001 |
| Priority | Must |
| Status | Draft |

### Description

`c3ro new <name>` creates a project directory without asking questions. `c3ro new` without a name asks for the name, the kind (`exe`, `static-lib`, `dynamic-lib`, `source-lib`) and whether to run `git init`, using cubiq prompts (REQ-UI-005). `c3ro init` does the same in the current directory.

c3ro does not call `c3c init`: its layout has many empty directories (`docs/`, `lib/`, `resources/`, `scripts/`). Templates are embedded in the c3ro binary with `$embed`.

Generated files:

```text
hello/
  project.json   c3ro.json   .gitignore   README.md
  src/main.c3    test/hello_test.c3
```

Library kinds get `src/<name>.c3` instead of `src/main.c3`. A `source-lib` project also gets a `<name>_test` target of type `test`, because c3c 0.8.6 refuses `c3c test` on a source-lib target.

The name must be a valid C3 module name (lower case letter, then `[a-z0-9_]`, at most 31 characters). `init` takes the name from the directory and keeps files that already exist.

`init` where a `project.json` already is (a project made with `c3c init` or by hand) adds only `c3ro.json` and `/.c3ro/` in `.gitignore` (and `mise.toml` with `--mise`). `project.json`, its sources and the dependencies it lists stay as they are (REQ-DEP-006); the directory name need not be a module name. With `c3ro.json` already there, it fails.

Options:

- `--kind exe|static-lib|dynamic-lib|source-lib` (default `exe`)
- `--vcs git|none` (default `git`)
- `--mise`: also write `mise.toml` pinning the current c3c (`"github:c3lang/c3c" = "<version>"`); off by default (ADR-0009)

### Acceptance criteria

- [x] `c3ro new hello && cd hello && c3ro run` prints the template's greeting
- [x] `c3ro test` passes in a new project
- [x] Each `--kind` builds with `c3ro build`
- [x] `c3ro new` without a name runs the prompts in a TTY and fails with a clear message when stdin is not a TTY
- [x] An existing non-empty directory is not overwritten

### Dependencies

- REQ-UI-005 (interactive mode only)

## REQ-CLI-002: `build`, `run`, `test`, `clean` through c3c

| Item | Value |
|------|-------|
| ID | REQ-CLI-002 |
| Priority | Must |
| Status | Draft |

### Description

`c3ro build [target]`, `run [target] [-- args]`, `test [target]` and `clean` find the project root (the nearest `project.json` upwards), make sure dependencies are present (REQ-DEP-009, `fetch` without network when the lock file is satisfied), then run the matching `c3c` command. c3c's output is captured and shown through cubiq (REQ-CLI-003). The exit code is c3c's exit code (for `run`, the program's).

For `run`, the program's own stdout, stderr and stdin are passed through unchanged after the build step finishes. c3ro's own status lines go to stderr (like cargo), so `c3ro run | other` gets only the program's output.

`clean` removes the output directory itself: c3c 0.8.6 `clean` leaves it in place. It refuses an `output` that is absolute or contains `.` / `..`.

In a workspace, `test <target>` tests only the members that have that target, as `build <target>` does. `-- args` after `run` go to the program; after `test` they go to c3c's test runner (`--test-show-output` shows what tests print and log, `--test-filter` picks tests). The optimization level comes from `project.json`'s `"opt"`; `-O0` to `-O5`, `-Os` or `-Oz` on `build`, `run` or `test` replaces it for that command in every chosen member and is passed to c3c. Named build profiles (for example a release flag) are not decided yet.

### Acceptance criteria

- [x] `c3ro build` in a subdirectory of a project builds the project
- [x] `c3ro run -- a b` passes `a b` to the program, and its exit code is returned
- [x] `c3ro test` returns 1 when a test fails
- [x] `c3ro test -- --test-show-output` passes the option to `c3c test`
- [x] `c3ro build -O2` passes `-O2` to c3c and shows it in the header; other commands refuse `-O`
- [x] Missing dependencies are fetched before the build, and an up-to-date project does no network access

### Dependencies

- REQ-CLI-003, REQ-DEP-009, REQ-OPS-001

## REQ-CLI-003: Compiler error formatting

| Item | Value |
|------|-------|
| ID | REQ-CLI-003 |
| Priority | Must |
| Status | Draft |

### Description

c3ro parses c3c's normal output (not `--lsp`, which stops before code generation) and shows each error as:

```text
  ✗  Compiling hello (O0)

  ERROR  src/main.c3:12:5
  'io::println' could not be found, did you perhaps want 'io::printfn'?

    11 │ fn int main(String[] args)
    12 │     io::println("hi");
       │     ^^^^^^^^^^^
    13 │     return 0;

  ➜  failed in 0.31s
```

`ERROR` is a badge with a red background (REQ-UI-004). The surrounding lines are read from the source file by c3ro. Lines that c3ro cannot parse are printed unchanged, so no information is lost. Linker errors have no fixed format and are always shown this way. Without color, escape sequences in c3c's own output (the test runner colors its results) are removed. Blank lines are dropped.

### Acceptance criteria

- [x] A type error, a syntax error and a linker error each produce readable output (fixtures captured from c3c 0.8.6)
- [x] Unknown output lines appear unchanged and in order
- [x] With `NO_COLOR` the output has no escape sequences

### Dependencies

- REQ-UI-002, REQ-UI-004

## REQ-CLI-004: Verbosity levels

| Item | Value |
|------|-------|
| ID | REQ-CLI-004 |
| Priority | Must |
| Status | Draft |

### Description

- `-q`: errors and warnings only (c3c's diagnostics, and lines of other tools such as the linker that contain `warning:`), and the `Test Result:` line of `test`; other c3c output is held back and shown only when the command fails
- default: the REQ-UI-006 style
- `-v`: also print every external command c3ro runs (`c3c`, `git`, the commands of recipes) and c3c's raw output

### Acceptance criteria

- [x] `-q` prints nothing on a successful build without warnings
- [x] `-q` shows a linker warning (macOS: an object file built for a newer macOS than the program)
- [x] `-v` shows the exact `c3c` command line

### Dependencies

- None

## REQ-CLI-005: Cross builds

| Item | Value |
|------|-------|
| ID | REQ-CLI-005 |
| Priority | Should |
| Status | Draft |

### Description

`c3ro build [target] --target <os-arch>` (c3c's target names, such as `linux-x64`, `macos-aarch64`) builds for another platform into `<output>/<os-arch>/` (ADR-0011).

- The C compiler for the target: `"cc": { "<os-arch>": "<command>" }` in c3ro.json (for example `zig cc -target x86_64-linux-gnu`), else `cc -arch <arch>` between macOS targets, else `<arch>-linux-gnu-gcc` between Linux targets. It compiles C sources and links (`--cc` with `--linker=cc`)
- Libraries built by recipes are built for the target: `c3ro.target` names it and `c3ro.cc` is its C compiler (REQ-LUA-003); the cache keeps one build per target
- `run` and `test` refuse `--target` unless it is the host's target, with which they build as without `--target`. `build --target <host>` still builds into `<output>/<os-arch>/`
- Without `--target`, when c3c's LLVM default target (`c3c --version`) is not the host's, c3ro passes `--target <host>` to c3c, so programs, dependencies and recipe-built libraries agree

### Acceptance criteria

- [x] On macOS, a project with a recipe-built library and C sources builds for the other architecture, and a host build afterwards still runs
- [x] c3ro's release archives for macOS and Linux, arm64 and x86_64, are built with `--target` (REQ-OPS-004)
- [x] With a c3c whose default target is not the host's, c3ro passes `--target <host>`; `run` and `test` accept `--target <host>`

### Dependencies

- REQ-CLI-002, REQ-LUA-003

## REQ-CLI-006: `c3ro fmt`

| Item | Value |
|------|-------|
| ID | REQ-CLI-006 |
| Priority | Should |
| Status | Draft |

### Description

`c3ro fmt` formats the C3 sources of the project with c3fmt; `c3ro fmt --check` changes nothing and fails when a file is not formatted, showing c3fmt's diff (ADR-0015).

- c3fmt is `$C3FMT`, else `c3fmt` from `PATH` (c3c's release archives ship it). When it cannot run, the error says where to get it
- The files: those of `"sources"` and `"test-sources"` in `project.json` that end in `.c3` or `.c3i`
- Settings: `"fmt"` in `c3ro.json`, an object of c3fmt's settings (`{ "max_line_length": 100, "brace_style": "K&R" }`) with strings, integers and booleans. c3ro adds `newline_at_eof: true` unless it is set. `.c3fmt` files are not read; c3ro warns about one at the root
- In a workspace, packages are chosen as for `build` (`-p`, `--workspace`, the member you are in), and `"fmt"` is read from the root only; a member's `"fmt"` is ignored with a warning
- `fmt` lists the files it changed and how many of all; `--check` says how many files are not formatted

### Acceptance criteria

- [x] `fmt` formats only the source files of `project.json`, and lists them
- [x] `fmt --check` fails on an unformatted file and passes after `fmt`
- [x] `"fmt"` settings are used, kept when c3ro rewrites `c3ro.json`, and rejected when not a string, integer or boolean
- [x] In a workspace, `-p` formats one member and a member's `"fmt"` is warned about
- [x] c3ro's own sources pass `c3ro fmt --check` in CI

### Dependencies

- REQ-CLI-002, REQ-DEP-001, REQ-WS-003

## REQ-CLI-007: `c3ro package`

| Item | Value |
|------|-------|
| ID | REQ-CLI-007 |
| Priority | Should |
| Status | Draft |

### Description

`c3ro package` builds the source-lib targets of the chosen packages and copies each `.c3l` to `dist/<name>-<version>.c3l` at the project or workspace root, for a GitHub Release or for users of c3c alone (ADR-0017).

- Packages are chosen as for `build` (REQ-WS-003); in a workspace the members without a source-lib target are skipped. With nothing to package, it fails
- `<version>` is `"version"` of the member's `project.json`; a library without one fails before anything is built
- Dependencies are not bundled: c3c lists their names in the `.c3l`'s `manifest.json`, and libraries of the same workspace are packaged next to it
- `--bundle` instead packs one library and every library it needs into `dist/bundle/<name>.c3l` (ADR-0019); `<name>` is the target's name or `--name`. A module may span libraries, as without a bundle. A clash (a linked library file in two libraries, C sources with different `cflags`, no common target, a key that cannot be merged) fails
- `"bundle": { "cflags": { "<OS or target>": "<flags>" } }` in the root's `c3ro.json` adds C flags to the bundle's targets of that OS or name (such as `-mmacosx-version-min` for macOS only). The bundled libraries must name their targets, and a key that matches none of them fails
- `dist/` is in the `.gitignore` that `new` writes

### Acceptance criteria

- [x] In a workspace with the libraries alpha and beta and a program, `package` at the root writes `dist/alpha-0.1.0.c3l` and `dist/beta-0.1.0.c3l` and nothing for the program
- [x] Inside a member, `package` packages that member only; for a program it fails
- [x] A library without `"version"` fails
- [x] `package --bundle -p ui` in a workspace where ui needs a sibling member and a recipe-built C library writes `dist/bundle/ui.c3l`, and plain c3c builds and runs a program with only that file
- [x] `--bundle` with two libraries fails and asks for `-p`; a module in two libraries is bundled and builds with plain c3c
- [x] `"bundle": { "cflags": { "macos": ... } }` puts the flags in the bundle's macOS targets only

### Dependencies

- REQ-CLI-002, REQ-WS-003

## REQ-CLI-008: `c3ro check`

| Item | Value |
|------|-------|
| ID | REQ-CLI-008 |
| Priority | Could |
| Status | Draft |

### Description

`c3ro check [target]` works as `build` (dependencies, workspace members, `--target`, `--locked`, diagnostics), but c3c only lexes, parses and checks the sources (`c3c build -C`): nothing is compiled or written. The status lines say `Checking`, and no output path is shown.

### Acceptance criteria

- [x] `check` of a new project passes and writes no program
- [x] `check` of a broken source fails with the error formatted as for `build`

### Dependencies

- REQ-CLI-002, REQ-CLI-003

## REQ-CLI-009: Shell completions

| Item | Value |
|------|-------|
| ID | REQ-CLI-009 |
| Priority | Could |
| Status | Draft |

### Description

`c3ro completions <shell>` prints a completion script for `bash`, `zsh`, `fish` or `powershell` to stdout. The commands, their descriptions and the options come from the help text, so the scripts list what `--help` lists; the subcommands of `workspace`, `cache` and `completions` are completed too. Another shell exits 2.

### Acceptance criteria

- [x] Every command and option of the help is in the lists (unit test), and each shell gets a script
- [x] The bash script completes `out` to `outdated` and `--off` to `--offline`
- [x] `completions tcsh` exits 2

### Dependencies

- None

## REQ-CLI-010: Tasks (`c3ro x`)

| Item | Value |
|------|-------|
| ID | REQ-CLI-010 |
| Priority | Could |
| Status | Draft |

### Description

`"tasks"` in `c3ro.json` names commands; `c3ro x <task> [-- args]` runs one in the directory of that `c3ro.json`, with the arguments after `--` (or after the task's name) added.

- A list of words (`[ "c3c", "compile-run", "tools/gen.c3" ]`) runs without a shell, the same on every OS
- A string runs through the shell (`sh -c` on macOS and Linux, `cmd /c` on Windows); the arguments are quoted for it
- `"lua:<file>"` runs a Lua script with the recipe API (REQ-LUA-003: `c3ro.run`, `c3ro.fs`, `c3ro.env`, `c3ro.target`, `c3ro.cc`) and `c3ro.args`; the commands' output is shown as it comes, and `c3ro.out_dir` is `.c3ro/task`
- In a workspace, the task is looked up in the member the command runs in (or `-p`), then in the root
- c3ro gives up the project lock before it runs the task, so a task may run c3ro. The exit code is the task's; a failing Lua task exits 1
- `c3ro x` alone lists the tasks; an unknown task fails and lists them

### Acceptance criteria

- [x] A command list, a shell string with arguments and a Lua task with `c3ro.args` run
- [x] A failing Lua task fails with its error; a task that runs `c3ro build` works from a subdirectory
- [x] `add` keeps `"tasks"` when it rewrites `c3ro.json`

### Dependencies

- REQ-LUA-003
