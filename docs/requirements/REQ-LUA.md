# LUA requirements (build recipes)

## REQ-LUA-001: Embedded Lua 5.4

| Item | Value |
|------|-------|
| ID | REQ-LUA-001 |
| Priority | Must |
| Status | Draft |

### Description

The Lua 5.4 C sources (MIT; 5.4.9, see `c3ro/vendor/lua/README.md`) are vendored in `c3ro/vendor/lua/` and compiled into c3ro through `c-sources` (ADR-0005). C3 calls the Lua C API with `extern fn`. Users need no Lua installation. The standard Lua libraries `io` and `os` are available; `c3ro.*` is preferred for portability.

### Acceptance criteria

- [x] c3ro builds on macOS and Linux with no Lua on the system
- [x] `c3ro --version` shows the embedded Lua version

### Dependencies

- None

## REQ-LUA-002: Recipe discovery

| Item | Value |
|------|-------|
| ID | REQ-LUA-002 |
| Priority | Must |
| Status | Draft |

### Description

For a git (or path) dependency, the recipe is chosen in this order (ADR-0006):

1. `build` in the consumer's `c3ro.json` entry (any path, relative to that `c3ro.json`)
2. `recipes/<name>.lua` in the consumer's project
3. For a transitive dependency, the `build` of the entry in the `c3ro.json` that asks for it (relative to that file), then `recipes/<name>.lua` of the workspace or package that asks for it, when that is not the consumer's project (a package nested inside the consumer's directory counts as another one)
4. `c3ro.build.lua` at the root of the dependency

When two packages ask for the same dependency with the same request but bring different recipes, the first one found builds it (a known limitation).

No recipe means the dependency must already be a library (REQ-DEP-003). Registry dependencies do not use recipes.

### Acceptance criteria

- [x] Each of the four locations is found, and a higher one wins over a lower one
- [x] `c3ro add --build recipes/x.lua` writes `build` only when the path differs from the default of step 2

### Dependencies

- REQ-DEP-003

## REQ-LUA-003: Recipe API and result

| Item | Value |
|------|-------|
| ID | REQ-LUA-003 |
| Priority | Must |
| Status | Draft |

### Description

A recipe builds the material and returns a table describing the library. c3ro assembles the `.c3l` (`manifest.json`, sources, `linked-libs/<target>/`) from that table.

```lua
-- recipes/raylib.lua (shortened from examples/raylib)
local src, out = c3ro.source_dir, c3ro.out_dir
c3ro.run("cmake", { "-S", src, "-B", out .. "/b", "-DCMAKE_BUILD_TYPE=Release" })
c3ro.run("cmake", { "--build", out .. "/b" })
c3ro.run("curl", { "-fsSL", "-o", out .. "/raylib.c3i", "https://raw.githubusercontent.com/c3lang/vendor/main/libraries/raylib55.c3l/raylib.c3i" })

return {
  provides = "raylib",
  sources = { out .. "/raylib.c3i" },
  linked_libs = { out .. "/b/raylib/libraylib.a" },
  link = { "raylib", "Cocoa.framework", "OpenGL.framework", "CoreVideo.framework", "IOKit.framework" }, -- macOS
}
```

API:

- `c3ro.run(cmd, args)`: run without a shell; stdout and stderr are captured and shown in the progress line; a non-zero exit stops the recipe with an error that names the recipe line and shows the output
- `c3ro.fs.copy(from, to)` (a file, or a directory with its contents; into `to` when it is a directory), `c3ro.fs.mkdir` (with parents), `c3ro.fs.glob` (a sorted list of files), `c3ro.fs.exists`
- `c3ro.source_dir` (the checkout), `c3ro.out_dir` (an empty scratch directory), `c3ro.target` (`os`: `macos` / `linux` / `windows`, `arch`: `aarch64` / `x64`; the build's target, REQ-CLI-005), `c3ro.cc` (the C compiler for that target, `cc` on the host; MSVC's `cl` on Windows, which recipes call from a Visual Studio developer environment), `c3ro.env` (environment variables)
- The recipe runs with `source_dir` as the current directory, so relative paths (in `c3ro.*`, `io`, `os` and the result) start there
- Globs: `*` and `?` match within one path segment, a `**` segment matches any number of them; a path without wildcards names a file, or a directory meaning everything in it

Result keys: `provides` (required), `sources`, `c_sources`, `linked_libs`, `link`, `version`. Unknown keys are an error. Each pattern in `sources`, `c_sources` and `linked_libs` must match a file.

The library is `<provides>.c3l/` with `src/` (sources, kept relative to the pattern's directory part), `csrc/` (C sources, compiled by c3c with `csrc` as include directory), `linked-libs/<os>-<arch>/` (binaries; `linklib-dir`), and a `manifest.json` whose `targets.<os>-<arch>.linked-libraries` is `link`. A `link` entry may be `Name.framework` on macOS.

### Acceptance criteria

- [x] A fixture recipe that compiles one C file with `cc` produces a usable `.c3l`
- [x] A failing command shows its output and the recipe path
- [x] A missing `provides` is rejected

### Dependencies

- REQ-LUA-001

## REQ-LUA-004: Recipe execution policy

| Item | Value |
|------|-------|
| ID | REQ-LUA-004 |
| Priority | Must |
| Status | Draft |

### Description

- A recipe runs when its dependency is fetched, not on every build. It runs again only when the dependency's commit or the recipe's sha256 changes (both are in the lock file)
- Recipes are not sandboxed (like cargo build scripts); one that comes from another package runs only when trusted (REQ-LUA-005). Before the first run of a recipe that comes from another package (locations 3 and 4 of REQ-LUA-002, or the `build` entry of a dependency's `c3ro.json`), c3ro prints which script it runs, also with `-q`
- Each recipe runs in a fresh Lua state; recipes run one at a time, also while dependencies are fetched in parallel
- The built library is kept in `<cache>/built/<url>-<commit>-<recipe sha256>-<os-arch>/` (git) or `.c3ro/built/<name>-<files sha256>-<recipe sha256>-<os-arch>/` (path; the files' paths and contents, without `.git/` and `.c3ro/`, take the commit's place, so a recipe that writes into its source directory runs on every build). The lock file records the sha256 as `recipe`
- `build`, `run` and `test` run a recipe that no longer matches the lock file again and update the lock file; with `--locked` they fail and ask for `c3ro fetch` (ADR-0018)

### Acceptance criteria

- [x] A second `c3ro build` does not run the recipe
- [x] Editing the recipe makes the next fetch run it again

### Dependencies

- REQ-DEP-005, REQ-LUA-003

## REQ-LUA-005: Trusting recipes of dependencies

| Item | Value |
|------|-------|
| ID | REQ-LUA-005 |
| Priority | Should |
| Status | Draft |

### Description

A recipe that comes from another package (as in REQ-LUA-004) runs only when the root's `c3ro.json` allows it (ADR-0020). Recipes of the project itself (its own `"build"` entries and `recipes/`) always run.

```json
"recipes": { "policy": "ask", "trusted": { "sdl3": "<sha256 of the recipe>" } }
```

- `"policy"`: `ask` (the default), `allow` (run every recipe, as c3ro up to v0.5 did) or `deny` (run none; such a dependency fails)
- With `ask`, a recipe whose sha256 is listed for its dependency in `"trusted"` runs. Any other stops resolution. In a terminal, c3ro asks `Run <recipe> for <dependency>? It is not sandboxed`; yes adds it to `"trusted"` in the root's `c3ro.json` and resolves again, no stops. Without a terminal (CI) it fails, and the hint gives the `"trusted"` entry to add. A changed recipe has another sha256 and is asked about again
- Only running is checked: a library a recipe built before (in the cache) is used without asking
- `add` that fails after a trusted recipe leaves its dependency out of `c3ro.json`; the trust stays
- In a workspace member, `"recipes"` is ignored with a warning

### Acceptance criteria

- [x] Without a terminal, `add` of a git dependency with its own `c3ro.build.lua` fails, names the sha256, and leaves `c3ro.json` as it was; with that sha256 in `"trusted"` it runs
- [x] In a terminal, `n` stops and records nothing; `y` records the sha256 and the dependency
- [x] `"policy": "deny"` fails for a recipe from `recipes/` of the package that asks; `"allow"` runs it

### Dependencies

- REQ-LUA-002, REQ-LUA-004
