# ADR-0005: Embedded Lua 5.4 for build recipes

- Status: Accepted
- Date: 2026-12-03

## Context

Some git dependencies need a special build (CMake, make, generated files, C libraries). Options were Lua scripts, or C3 build scripts run with `c3c compile-run` (like cargo's `build.rs`). For Lua, either embed the interpreter or call an external `lua`.

## Decision

- Recipes are Lua 5.4, embedded in c3ro from vendored C sources (MIT) through `c-sources`
- A recipe builds material and returns a table; c3ro assembles the `.c3l`
- Recipes run once per dependency commit and recipe hash, not per build
- No sandbox, like cargo build scripts; c3ro announces a dependency's own recipe before its first run
- Rejected: external `lua` (version differences, extra install, results depend on the machine)

## Consequences

- Same recipe behavior on every machine; no Lua install needed
- c3ro carries the Lua sources and a small C binding layer
- Users must trust recipes they fetch
