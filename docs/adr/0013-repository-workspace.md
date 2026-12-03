# ADR-0013: The repository is a c3ro workspace

- Status: Accepted
- Date: 2026-12-04

## Context

c3ro was built with plain `c3c build`, with cubiq's sources compiled into the same target (ADR-0010), so c3ro's own dependency handling and workspaces (ADR-0012) were not used on c3ro itself, and the cubiq boundary was only a grep in CI.

## Decision

- The repository root is a virtual workspace root with two members: `c3ro/` (the CLI, with `vendor/lua/`) and `cubiq/` (a `source-lib`), so cubiq is a real library that c3ro uses through a path dependency
- `test/e2e/`, `test/snapshots/`, `examples/` and `docs/` stay at the root; examples are standalone packages, not members
- `mise run build` builds `c3ro/build/c3ro` with c3ro itself, from a copy in `.c3ro/stage/` so the running binary is never overwritten. A fresh checkout is bootstrapped once with c3c alone (`mise run bootstrap`: pack cubiq, link it into `.c3ro/deps`, build c3ro)
- Unit tests run with `c3ro test` over the workspace; releases are cross-built with `c3ro build -p c3ro c3ro-release --target ...`
- Supersedes the source layout in ADR-0010

## Consequences

- c3ro's own build exercises path dependencies, the root lock and workspace commands on every CI run
- cubiq can move to its own repository by changing one path dependency into a git dependency
- A change that breaks workspaces can break the build of c3ro itself; the bootstrap task still works with c3c alone
