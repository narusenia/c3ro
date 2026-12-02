# LUA requirements (build recipes)

## REQ-LUA-001: Embedded Lua 5.4

| Item | Value |
|------|-------|
| ID | REQ-LUA-001 |
| Priority | Must |
| Status | Draft |

### Description

The Lua 5.4 C sources (MIT) are vendored in `vendor/lua/` and compiled into c3ro through `c-sources` (ADR-0005). C3 calls the Lua C API with `extern fn`. Users need no Lua installation. The standard Lua libraries `io` and `os` are available; `c3ro.*` is preferred for portability.

### Acceptance criteria

- [ ] c3ro builds on macOS and Linux with no Lua on the system
- [ ] `c3ro --version` shows the embedded Lua version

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

1. `build` in the consumer's `c3ro.json` entry (any path)
2. `recipes/<name>.lua` in the consumer's project
3. `c3ro.build.lua` at the root of the dependency

No recipe means the dependency must already be a library (REQ-DEP-003). Registry dependencies do not use recipes.

### Acceptance criteria

- [ ] Each of the three locations is found, and a higher one wins over a lower one
- [ ] `c3ro add --build recipes/x.lua` writes `build` only when the path differs from the default of step 2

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
-- recipes/raylib.lua
local src = c3ro.source_dir
local out = c3ro.out_dir
c3ro.run("cmake", {"-S", src, "-B", out .. "/b", "-DCMAKE_BUILD_TYPE=Release"})
c3ro.run("cmake", {"--build", out .. "/b"})

return {
  provides = "raylib",
  sources = { src .. "/c3/**" },
  linked_libs = { out .. "/b/raylib/libraylib.a" },
  link = { "raylib" },
}
```

API:

- `c3ro.run(cmd, args)`: run without a shell; stdout and stderr are captured and shown in the progress line; a non-zero exit stops the recipe with an error
- `c3ro.fs.copy`, `c3ro.fs.mkdir`, `c3ro.fs.glob`, `c3ro.fs.exists`
- `c3ro.source_dir`, `c3ro.out_dir`, `c3ro.target` (`os`, `arch`), `c3ro.env`

Result keys: `provides` (required), `sources`, `c_sources`, `linked_libs`, `link`, `version`. Unknown keys are an error.

### Acceptance criteria

- [ ] A fixture recipe that compiles one C file with `cc` produces a usable `.c3l`
- [ ] A failing command shows its output and the recipe path
- [ ] A missing `provides` is rejected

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
- Recipes are not sandboxed (like cargo build scripts). Before the first run of a recipe from a dependency (location 3 of REQ-LUA-002), c3ro prints which script it runs
- Each recipe runs in a fresh Lua state

### Acceptance criteria

- [ ] A second `c3ro build` does not run the recipe
- [ ] Editing the recipe makes the next fetch run it again

### Dependencies

- REQ-DEP-005, REQ-LUA-003
