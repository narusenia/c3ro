# ADR-0015: `c3ro fmt` runs c3fmt

- Status: Accepted
- Date: 2026-12-04

## Context

C3 has a formatter, [c3fmt](https://github.com/lmichaudel/c3fmt) (MIT, written in C3 on tree-sitter). Since c3c 0.8.6 the c3c release archives put a `c3fmt` binary next to `c3c`, so it is installed wherever c3c is. c3fmt formats files or directories, has `--in-place` and `--check`, and reads its settings from `--config <file>` or from the nearest `.c3fmt` file above each source. Its defaults remove the newline at the end of a file, so the files `c3ro new` writes would count as unformatted.

## Decision

- `c3ro fmt [--check]` runs an external `c3fmt`: `$C3FMT`, else `c3fmt` from `PATH`, like `cargo fmt` runs rustfmt. c3ro neither downloads nor builds c3fmt
- The files are those of `"sources"` and `"test-sources"` in each chosen package's `project.json` that end in `.c3` or `.c3i`; dependencies, vendored code and other files are left alone. Packages are chosen as for `build` (REQ-WS-003)
- The settings are written to `.c3ro/c3fmt.conf` and passed with `--config`: `newline_at_eof: true` unless set, then `"fmt"` of the root's `c3ro.json` (c3fmt's keys and values, such as `{ "max_line_length": 100 }`). `.c3fmt` files are not read, and c3ro warns when the root has one, so a project has one place for its settings
- c3ro compares the files before and after `--in-place` to list the files it changed, and counts c3fmt's `Format mismatch` lines for `--check`
- Arguments are split so a command line stays under cmd.exe's 8191 characters (mise's shims on Windows are `.cmd` files)
- c3ro's own sources are formatted with it and checked in CI (`mise run check:fmt`)
- Rejected: building c3fmt into c3ro (tree-sitter and its C sources, a second grammar to keep in step), downloading a pinned c3fmt into the cache (more code, while c3c already ships one), reading `.c3fmt` files alongside `"fmt"` (two places to look)

## Consequences

- The c3fmt version follows c3c's release archive (c3c 0.8.6 ships c3fmt 0.3.4), so settings that a newer c3fmt added fail there with c3fmt's own error
- c3c installed without its release archive (built from source, some packages) needs c3fmt installed separately
- c3fmt changes the leading spaces inside `<* *>` comments
