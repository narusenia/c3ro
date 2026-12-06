# Requirements: c3ro

## Overview

c3ro is a project and package manager for [C3](https://c3-lang.org), in the spirit of cargo, written in C3.

- **A pleasant front end to c3c**: `c3ro build` / `run` / `test` call `c3c` and present its work and errors in a modern, minimal style (ADR-0001)
- **Dependencies**: registry, git and path dependencies, a lock file, and Lua recipes for libraries that need a special build (ADR-0003, ADR-0005)
- **cubiq**: a terminal styling library grown in this repository and used by c3ro; it can be split out later (ADR-0008)
- **Dogfooding**: built in C3 to exercise the language and its standard library

Decisions and their reasons are recorded in `docs/adr/`.

## Scope

### In scope (v0.1)

- Commands: `new`, `build`, `run`, `test`, `clean`, `fmt`, `package`, `add`, `remove`, `fetch`, `update` (`REQ-CLI`, `REQ-DEP`)
- Dependency sources: the c3c library registry (through `c3c fetch`), git, path (`REQ-DEP`)
- Lua 5.4 embedded in c3ro for build recipes (`REQ-LUA`)
- cubiq: styles and colors, spinners, multi-line progress, badges and boxes, prompts (`REQ-UI`)
- c3c version check, tests, distribution (`REQ-OPS`)
- C3 language version: c3c 0.8.x only
- Platforms: macOS and Linux; Windows x64 from v0.3 (REQ-OPS-002)
- Workspaces: several packages in one repository with one lock (`REQ-WS`, after v0.1)

### Out of scope (v0.1)

Planned for later and tracked in `REQ-FUT` and `docs/implementation/roadmap.md`: semver ranges, ccu-lsp integration, `publish`, a task runner, `--json` output, external templates, a shared recipe repository, installing c3c, splitting cubiq out.

Not planned:

- Nix as a dependency source (ADR-0003); Nix and mise stay the way to provide c3c and C libraries
- Several versions of one library in one build (C3 has one global module namespace; ADR-0004)
- Sandboxing recipes (ADR-0005)
- libgit2; c3ro calls the `git` command

## Requirements

| ID | Title | Priority | Status |
|----|-------|----------|--------|
| REQ-CLI-001 | `c3ro new` | Must | Draft |
| REQ-CLI-002 | `build`, `run`, `test`, `clean` through c3c | Must | Draft |
| REQ-CLI-003 | Compiler error formatting | Must | Draft |
| REQ-CLI-004 | Verbosity levels | Must | Draft |
| REQ-CLI-005 | Cross builds | Should | Draft |
| REQ-CLI-006 | `c3ro fmt` | Should | Draft |
| REQ-CLI-007 | `c3ro package` | Should | Draft |
| REQ-CLI-008 | `c3ro check` | Could | Draft |
| REQ-CLI-009 | Shell completions | Could | Draft |
| REQ-CLI-010 | Tasks (`c3ro x`) | Could | Draft |
| REQ-DEP-001 | `c3ro.json` manifest | Must | Draft |
| REQ-DEP-002 | Path dependencies | Must | Draft |
| REQ-DEP-003 | Git dependencies | Must | Draft |
| REQ-DEP-004 | Registry dependencies through `c3c fetch` | Must | Draft |
| REQ-DEP-005 | Lock file `c3ro.lock` | Must | Draft |
| REQ-DEP-006 | `project.json` partial update | Must | Draft |
| REQ-DEP-007 | Transitive dependencies, conflicts and overrides | Must | Draft |
| REQ-DEP-008 | Cache and project layout | Must | Draft |
| REQ-DEP-009 | `add`, `remove`, `fetch`, `update` | Must | Draft |
| REQ-DEP-010 | Dependencies on workspace members | Should | Draft |
| REQ-DEP-011 | `tree`, `why`, `outdated` | Should | Draft |
| REQ-DEP-012 | `cache` | Could | Draft |
| REQ-DEP-013 | Dependencies for some platforms | Could | Draft |
| REQ-WS-001 | Workspace root and members | Should | Draft |
| REQ-WS-002 | Shared dependencies | Should | Draft |
| REQ-WS-003 | Commands in a workspace | Should | Draft |
| REQ-WS-004 | Creating workspaces and members | Should | Draft |
| REQ-WS-005 | Output at the workspace root | Could | Draft |
| REQ-WS-006 | Building only what the command builds | Should | Draft |
| REQ-LUA-001 | Embedded Lua 5.4 | Must | Draft |
| REQ-LUA-002 | Recipe discovery | Must | Draft |
| REQ-LUA-003 | Recipe API and result | Must | Draft |
| REQ-LUA-004 | Recipe execution policy | Must | Draft |
| REQ-LUA-005 | Trusting recipes of dependencies | Should | Draft |
| REQ-UI-001 | cubiq module boundary | Must | Draft |
| REQ-UI-002 | Colors, styles and terminal detection | Must | Draft |
| REQ-UI-003 | Spinners and multi-line progress | Must | Draft |
| REQ-UI-004 | Badges and boxes | Must | Draft |
| REQ-UI-005 | Prompts | Must | Draft |
| REQ-UI-006 | Visual style | Must | Draft |
| REQ-OPS-001 | c3c version check | Must | Draft |
| REQ-OPS-002 | Platforms | Must | Draft |
| REQ-OPS-003 | Test strategy | Must | Draft |
| REQ-OPS-004 | Build and distribution | Must | Draft |
| REQ-FUT-001 | Semver ranges | Could | Planned |
| REQ-FUT-002 | ccu-lsp integration | Should | Planned |
| REQ-FUT-003 | Other planned features | Could | Planned |

## Open questions

- Does c3c 0.8.6 reject unknown keys in `project.json`? Not relied on (ADR-0002), but worth checking before extending the file.
- Brand color and the glyph fallback for terminals without Unicode (REQ-UI-006).
