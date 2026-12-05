# FUT requirements (planned after v0.1)

## REQ-FUT-001: Semver ranges

| Item | Value |
|------|-------|
| ID | REQ-FUT-001 |
| Priority | Could |
| Status | Planned |

### Description

Version ranges (`^1.2`, `~1.2.3`, `>=1.0, <2.0`) for registry dependencies and for git tags that look like versions. Resolution still picks one version per name (ADR-0004); the resolver chooses the highest version that satisfies every request and fails with the REQ-DEP-007 tree otherwise. The lock file format does not change.

### Dependencies

- REQ-DEP-005, REQ-DEP-007

## REQ-FUT-002: ccu-lsp integration

| Item | Value |
|------|-------|
| ID | REQ-FUT-002 |
| Priority | Should |
| Status | Planned |

### Description

ccu-lsp already sees dependencies through `project.json` (REQ-DEP-006). Further integration, to be specified with ccu-lsp:

- ccu-lsp reads `c3ro.json` and `c3ro.lock`: completion and diagnostics for manifest entries, go to definition into `.c3ro/deps/`
- ccu-lsp suggests `c3ro fetch` when `.c3ro/deps/` is missing or stale

### Dependencies

- REQ-DEP-001, REQ-DEP-005, REQ-DEP-006

## REQ-FUT-003: Other planned features

| Item | Value |
|------|-------|
| ID | REQ-FUT-003 |
| Priority | Could |
| Status | Planned |

### Description

- `c3ro publish` to the c3c library registry
- A task runner (`c3ro x <task>`)
- `--json` machine-readable output
- External templates (`c3ro new --template github:user/tpl`)
- A shared recipe repository (like vcpkg ports)
- Installing and switching c3c (`c3ro toolchain install`)
- Splitting cubiq into its own repository and `.c3l`
- Homebrew tap and an install script
- cubiq: tables, progress bars, Markdown rendering, full-screen TUI

### Dependencies

- None

## REQ-FUT-004: Gaps found in the v0.5.1 review

| Item | Value |
|------|-------|
| ID | REQ-FUT-004 |
| Priority | Could |
| Status | Planned |

### Description

Features a review of v0.5.1 found missing (semver ranges are REQ-FUT-001):

- `--offline`: resolve and build from the cache and `.c3ro/deps/` only, and fail instead of fetching
- `c3ro tree`, `c3ro why <name>` and `c3ro outdated`: show the resolved tree, why a library is in it, and newer tags or registry versions
- Cache management: `c3ro cache list|clean|prune` for checkouts, registry files and recipe builds
- Development dependencies: libraries used only by `c3ro test`
- Build profiles: named sets of options (`-O`, defines) in `c3ro.json`
- Dependencies per OS or target
- Git submodules in git dependencies
- Keeping dependencies written by hand in `project.json` instead of replacing the list c3ro manages
- `--exclude <member>` for workspace commands
- A trust policy for recipes of dependencies (ask, allow or refuse before running another package's `"build"` or `recipes/`)
- `c3ro check` (type check without building), `c3ro vendor` (copy dependencies into the project), and shell completions

### Dependencies

- REQ-DEP-005, REQ-DEP-008, REQ-LUA-002, REQ-WS-003
