# raylib

A window drawn with [raylib](https://www.raylib.com) 5.5, which c3ro builds from its git repository with the Lua recipe `recipes/raylib.lua`.

Needs `cmake`, a C compiler and network access on the first fetch. On Linux also the X11 and OpenGL headers (Debian/Ubuntu: `libx11-dev libxrandr-dev libxinerama-dev libxcursor-dev libxi-dev libgl1-mesa-dev`). CI builds it on macOS and Linux (`.github/workflows/raylib.yml`).

```sh
c3ro fetch    # clones raylib, runs the recipe (cmake), assembles raylib.c3l
c3ro run      # opens the window; close it or press Esc
```

The recipe builds `libraylib.a` with CMake, downloads the C3 bindings (`raylib.c3i`) from [c3lang/vendor](https://github.com/c3lang/vendor), and returns the table c3ro turns into a library. It runs once per raylib commit and recipe version: a second `c3ro fetch` or `c3ro build` uses the cached library, and editing the recipe makes the next `c3ro fetch` run it again.

Not part of `mise run test`, because it needs the network and CMake. The recipe also removes one function from the bindings on targets where they do not declare its callback type.
