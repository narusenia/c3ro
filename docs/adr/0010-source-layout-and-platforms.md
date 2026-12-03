# ADR-0010: Source layout and platforms

- Status: Accepted; the source layout is superseded by ADR-0013
- Date: 2026-12-03

## Context

c3ro, cubiq and the vendored Lua sources share one repository. c3c supports Windows, but terminal raw mode, console escape sequences, paths and process creation differ there.

## Decision

- `src/c3ro/` (CLI), `src/cubiq/` (styling library), `vendor/lua/` (Lua C sources); since ADR-0013 the members `c3ro/` (with `vendor/lua/`) and `cubiq/`
- v0.1 targets macOS and Linux; OS-dependent code (processes, terminal mode, paths, symlinks) sits in one module per program
- Windows is planned (REQ-FUT-003); added in ADR-0014
- Repository conventions follow ccu-lsp: mise, `docs/requirements` with REQ IDs, ADRs, English, `.agents/` as the source for agent files

## Consequences

- Windows support later means adding implementations to the OS modules, not changing callers
