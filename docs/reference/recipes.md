# Recipe reference

A recipe is a Lua 5.4 script that turns a git or path dependency that is not a C3 library (a C library, for example) into one. c3ro has Lua built in; nothing needs to be installed. A full example is [examples/raylib](../../examples/raylib).

```lua
-- recipes/raylib.lua
local src, out = c3ro.source_dir, c3ro.out_dir
c3ro.run("cmake", { "-S", src, "-B", out .. "/b", "-DCMAKE_BUILD_TYPE=Release" })
c3ro.run("cmake", { "--build", out .. "/b" })
c3ro.run("curl", { "-fsSL", "-o", out .. "/raylib.c3i",
  "https://raw.githubusercontent.com/c3lang/vendor/main/libraries/raylib55.c3l/raylib.c3i" })

return {
  provides = "raylib",
  sources = { out .. "/raylib.c3i" },
  linked_libs = { out .. "/b/raylib/libraylib.a" },
  link = { "raylib", "Cocoa.framework", "OpenGL.framework", "CoreVideo.framework", "IOKit.framework" },
}
```

## Where c3ro looks

For a dependency named `<name>`, the first that exists:

1. `"build"` of its entry in your `c3ro.json` (a path relative to that `c3ro.json`; `add --build` takes it relative to the current directory)
2. `recipes/<name>.lua` in your project (in a workspace: at the root)
3. For a dependency of a dependency: `"build"` of the entry that asks for it, then `recipes/<name>.lua` of the package or workspace that asked for it (a package nested in your project's directory counts as another one)
4. `c3ro.build.lua` at the root of the dependency itself

Before it first runs a recipe that came from another package (3 or 4, or the `"build"` of a dependency's own `c3ro.json`), c3ro says which script it runs, also with `-q`. Recipes are not sandboxed: read them as you would a build script. Registry dependencies never use recipes.

## Trusting recipes of dependencies

Your own recipes (1 and 2) always run. A recipe from another package runs only when the root's `c3ro.json` allows it:

```json
"recipes": { "policy": "ask", "trusted": { "sdl3": "4f1c…(sha256 of the recipe)" } }
```

| `policy` | Recipes of dependencies |
|----------|-------------------------|
| `ask` (default) | Run when their sha256 is in `trusted`. Otherwise c3ro asks in a terminal and, on yes, adds the entry; without a terminal (CI) it fails and prints the entry to add |
| `allow` | Always run (as c3ro up to v0.5 did) |
| `deny` | Never run; such a dependency fails |

A changed recipe has a new sha256 and is asked about again. A library a recipe built earlier is used from the cache without asking.

## When it runs

- When the dependency is fetched, not on every build. Again only when the dependency's commit or the recipe's contents change; both are recorded in `c3ro.lock`. `build --locked` fails instead of running a changed recipe
- The result is kept in the cache per commit, recipe and target, so other projects reuse it. For a path dependency the files' contents take the commit's place
- Each recipe runs in a fresh Lua state, one at a time, with `c3ro.source_dir` as the current directory: relative paths start there

## API

| Name | Meaning |
|------|---------|
| `c3ro.source_dir` | The dependency's checkout (or the path dependency's directory) |
| `c3ro.out_dir` | An empty scratch directory for the build |
| `c3ro.target` | The target being built: `{ os = "macos" \| "linux" \| "windows", arch = "aarch64" \| "x64" }`. Follows `build --target` |
| `c3ro.cc` | The C compiler for that target: `cc` on the host (MSVC's `cl` on Windows, run the build from a Visual Studio developer prompt), or the cross compiler (`"cc"` in `c3ro.json`) |
| `c3ro.env` | The environment variables, by name |
| `c3ro.run(cmd, args)` | Run `cmd` with the list `args`, without a shell. The output is shown in the progress line; a non-zero exit stops the recipe with an error naming the line and showing the output |
| `c3ro.fs.copy(from, to)` | Copy a file, or a directory with its contents. Into `to` when it is a directory |
| `c3ro.fs.mkdir(dir)` | Create a directory and its parents |
| `c3ro.fs.glob(pattern)` | A sorted list of the files that match |
| `c3ro.fs.exists(path)` | Whether the path exists |

Lua's own `io` and `os` libraries are there too; `c3ro.*` behaves the same on every platform.

Patterns (in `c3ro.fs.glob` and the result): `*` and `?` match within one path segment, a `**` segment matches any number of segments, and a path without wildcards names a file, or a directory meaning everything in it.

## Result

The recipe returns a table:

| Key | Meaning |
|-----|---------|
| `provides` | Required. The library's name, as `import` and `c3ro.json` use it |
| `sources` | C3 sources and `.c3i` interface files (patterns); kept relative to the pattern's directory part |
| `c_sources` | C files that c3c compiles with the program (patterns) |
| `linked_libs` | Built libraries to link, such as `.a`, `.lib` or `.dylib` files (patterns) |
| `link` | Library names for the linker, such as `"raylib"`, `"m"` or, on macOS, `"Cocoa.framework"` |
| `version` | The library's version, for its manifest |

Each pattern must match at least one file, and unknown keys are an error. c3ro assembles `<provides>.c3l/` from the table: `src/`, `csrc/`, `linked-libs/<os>-<arch>/` and a `manifest.json` that links `link` for the target.
