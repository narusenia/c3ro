# Lua 5.4.9

Sources from `src/` of https://www.lua.org/ftp/lua-5.4.9.tar.gz
(sha256 `2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6`),
without `lua.c`, `luac.c`, `lua.hpp` and the Makefile. One change: `luaconf.h` defines `LUA_USE_POSIX`
when not on Windows (marked `c3ro:`), so the build needs no OS-specific flags (ADR-0014). MIT license: `LICENSE`.
c3ro compiles them through `c-sources` in `project.json` (ADR-0005).
