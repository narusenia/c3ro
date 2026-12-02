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
  src/main.c3    test/main_test.c3
```

Options:

- `--kind exe|static-lib|dynamic-lib|source-lib` (default `exe`)
- `--vcs git|none` (default `git`)
- `--mise`: also write `mise.toml` pinning the current c3c (`"github:c3lang/c3c" = "<version>"`); off by default (ADR-0009)

### Acceptance criteria

- [ ] `c3ro new hello && cd hello && c3ro run` prints the template's greeting
- [ ] `c3ro test` passes in a new project
- [ ] Each `--kind` builds with `c3ro build`
- [ ] `c3ro new` without a name runs the prompts in a TTY and fails with a clear message when stdin is not a TTY
- [ ] An existing non-empty directory is not overwritten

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

For `run`, the program's own stdout, stderr and stdin are passed through unchanged after the build step finishes.

`-- args` after `run` go to the program. Build profiles (for example a release flag) are not decided yet; until then the optimization level comes from `project.json`.

### Acceptance criteria

- [ ] `c3ro build` in a subdirectory of a project builds the project
- [ ] `c3ro run -- a b` passes `a b` to the program, and its exit code is returned
- [ ] `c3ro test` returns 1 when a test fails
- [ ] Missing dependencies are fetched before the build, and an up-to-date project does no network access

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

`ERROR` is a badge with a red background (REQ-UI-004). The surrounding lines are read from the source file by c3ro. Lines that c3ro cannot parse are printed unchanged, so no information is lost.

### Acceptance criteria

- [ ] A type error, a syntax error and a linker error each produce readable output (fixtures captured from c3c 0.8.6)
- [ ] Unknown output lines appear unchanged and in order
- [ ] With `NO_COLOR` the output has no escape sequences

### Dependencies

- REQ-UI-002, REQ-UI-004

## REQ-CLI-004: Verbosity levels

| Item | Value |
|------|-------|
| ID | REQ-CLI-004 |
| Priority | Must |
| Status | Draft |

### Description

- `-q`: errors only
- default: the REQ-UI-006 style
- `-v`: also print every external command c3ro runs (`c3c`, `git`, recipe commands) and c3c's raw output

### Acceptance criteria

- [ ] `-q` prints nothing on a successful build
- [ ] `-v` shows the exact `c3c` command line

### Dependencies

- None
