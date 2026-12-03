# Examples

Small projects to try c3ro with. Build c3ro first (`mise run build`, or `mise run install` to put it on `PATH`), then run the commands inside an example directory.

| Example | Shows |
|---|---|
| [hello](hello/) | `c3ro run` with program arguments, `c3ro test` |
| [geometry](geometry/) | a static library, unit tests and test failures |
| [broken](broken/) | compile error output, `NO_COLOR`, `-v`, the c3c version check and `--strict` |
| [workspace](workspace/) | a library and two programs in one workspace, `-p`, one lock at the root |
| [raylib](raylib/) | a C library built from git with a Lua recipe (needs CMake and network) |

```sh
mise run build
cd examples/hello
../../c3ro/build/c3ro run -- Alice
```

Or start your own: `c3ro new myapp && cd myapp && c3ro run`.
