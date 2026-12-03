# OPS requirements (toolchain, platforms, tests, distribution)

## REQ-OPS-001: c3c version check

| Item | Value |
|------|-------|
| ID | REQ-OPS-001 |
| Priority | Must |
| Status | Draft |

### Description

c3ro uses the `c3c` on `PATH` (or `C3C`) and never installs it (ADR-0009). When `c3ro.json` has `"c3c"`, c3ro compares it with `c3c --version` before running c3c and warns on a mismatch; `--strict` makes it an error. The c3c version is also recorded in the lock file.

### Acceptance criteria

- [x] A mismatch prints one warning line with both versions
- [x] A missing `c3c` gives a clear error suggesting how to install it

### Dependencies

- None

## REQ-OPS-002: Platforms

| Item | Value |
|------|-------|
| ID | REQ-OPS-002 |
| Priority | Must |
| Status | Draft |

### Description

c3ro supports macOS and Linux (arm64 and x86_64) and Windows x64 (from v0.3, ADR-0014). Code that depends on the OS (processes, terminal mode, paths, links) lives in `c3ro/src/sys.c3` and `cubiq/src/sys.c3` (ADR-0010).

On Windows:

- c3c compiles C sources (the vendored Lua, `c-sources` of projects) with MSVC's `cl.exe`, so the Visual Studio Build Tools are needed for those; plain C3 projects need only c3c
- Links in `.c3ro/deps` are symlinks when Windows allows them (developer mode or administrator), else junctions for directories and hard links for files, else copies
- Commands are looked up in `PATH` with `PATHEXT`, so `.cmd` shims (such as mise's) work; `.cmd` and `.bat` run through `cmd /c`
- Recipes get MSVC's `cl` as `c3ro.cc` on the host; recipes that call `cl` or `lib` need a Visual Studio developer environment
- The cache is `%LOCALAPPDATA%\c3ro` (`C3RO_CACHE` still wins). Paths are handled with `/` inside c3ro; paths Windows gives with `\` are converted when read
- The C compiler wrapper of a cross build is a `.cmd` file; there is no default cross compiler, so `--target` needs `"cc"` in c3ro.json
- Recipes see `c3ro.target.os == "windows"`; `examples/raylib` builds on Windows too
- Prompts use the console API (raw input with virtual terminal sequences); colors turn on virtual terminal processing
- Release archives: `c3ro-v<ver>-windows-x86_64.zip` with `c3ro.exe`, built on a Windows runner

### Acceptance criteria

- [x] CI passes on macOS and Linux
- [x] CI passes on Windows x64: unit tests and the end-to-end tests in Git Bash, except the pseudo-terminal tests (tty, prompts)
- [x] `examples/raylib` builds on Windows in its workflow
- [ ] The release has a Windows zip, checked by running it on a Windows runner, and `mise use github:NaruseNia/c3ro` installs it (the zip and its check pass in the release workflow; `mise use` is checked when the next release is published)

### Dependencies

- REQ-OPS-004

## REQ-OPS-003: Test strategy

| Item | Value |
|------|-------|
| ID | REQ-OPS-003 |
| Priority | Must |
| Status | Draft |

### Description

| Layer | Content | Task |
|---|---|---|
| Unit | `c3ro test` over the workspace (ADR-0013): manifest and lock parsing, `project.json` partial edits, c3c output parsing | `mise run test` |
| cubiq snapshots | Render to a string and compare with expected files, in color and `NO_COLOR` modes; animations compare the final frame | `mise run test` |
| End to end | `new → add → build → run` in a temporary directory; git dependencies from local bare repositories (`file://`), no network | `mise run test` |
| Recipes | A fixture recipe compiling one C file with `cc` | `mise run test` |
| Registry | Real `c3c fetch` against the network | `mise run test:network`, not required in CI |

CI: GitHub Actions on macOS and Linux.

### Acceptance criteria

- [ ] `mise run test` needs no network
- [ ] CI runs `mise run test` on both platforms

### Dependencies

- None

## REQ-OPS-004: Build and distribution

| Item | Value |
|------|-------|
| ID | REQ-OPS-004 |
| Priority | Must |
| Status | Draft |

### Description

- A tag push (`v<version>`, matching `c3ro --version`) builds release binaries in CI and attaches them to a GitHub Release: macOS arm64 and x86_64, Linux x86_64 and arm64, Windows x64 (`.github/workflows/release.yml`). c3ro builds them itself with `--target` (REQ-CLI-005, ADR-0011) from the optimized `c3ro-release` target, two per runner (macOS arm64, Linux x86_64) and the Windows one on a Windows runner (ADR-0014); each archive is run on a native runner before publishing, and after publishing `mise use` installs it on each OS
- Release asset names follow what mise's `github:` backend detects (`c3ro-v<version>-<macos|linux>-<aarch64|x86_64>.tar.gz`, holding `c3ro-v<version>-<os>-<arch>/c3ro`, the README and the licenses; `c3ro-v<version>-windows-x86_64.zip` with `c3ro.exe`), so `mise use github:NaruseNia/c3ro` installs c3ro the same way as c3c
- From source: `mise run install` (default `~/.local/bin`, overridable)
- Homebrew tap and an install script are planned only

### Acceptance criteria

- [x] `mise use github:NaruseNia/c3ro` installs a working binary on macOS and Linux
- [x] The binary needs nothing at run time except `c3c` and `git`

### Dependencies

- REQ-OPS-002
