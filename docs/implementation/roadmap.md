# Roadmap

Each stage leaves c3ro usable.

| Stage | Content | Done when |
|---|---|---|
| M0 | Source layout, `project.json`, CI, cubiq core (REQ-UI-001, REQ-UI-002), REQ-OPS-002, REQ-OPS-003 skeleton | `mise run test` passes in CI on macOS and Linux; cubiq prints styled text that respects `NO_COLOR` |
| M1 | `new` without prompts (REQ-CLI-001), `build` / `run` / `test` / `clean` (REQ-CLI-002), error formatting (REQ-CLI-003), REQ-CLI-004, REQ-OPS-001 | c3ro is a pleasant daily wrapper for c3c |
| M2 | `c3ro.json`, path and git dependencies, `c3ro.lock`, `project.json` edits, cache, `add` / `remove` / `fetch` / `update`, spinners (REQ-DEP-001 to 003, 005, 006, 008, 009, REQ-UI-003) | A git-hosted C3 library can be added and built |
| M3 | Registry through `c3c fetch`, transitive dependencies, conflicts and overrides (REQ-DEP-004, REQ-DEP-007) | Registry libraries work, conflicts are explained |
| M4 | Embedded Lua and recipes (REQ-LUA), multi-line progress | A C library such as raylib builds from a recipe |
| M5 | Prompts and interactive `new` (REQ-UI-005), badges and boxes polish (REQ-UI-004, REQ-UI-006), cross builds (REQ-CLI-005), REQ-OPS-004 | **v0.1.0 released**; `mise use github:NaruseNia/c3ro` works |
| M6 | Workspaces (REQ-WS-001 to 004, ADR-0012) | A repository with libraries and programs builds from its root with one lock; **v0.2.0 released** |
| M7 | Windows x64 (REQ-OPS-002, ADR-0014) | CI, the raylib example and the release work on Windows; **v0.3.0 released** |
| M8 | `c3ro fmt` (REQ-CLI-006), library distribution: workspace output (REQ-WS-005), dependencies on workspace members (REQ-DEP-010), `c3ro package` (REQ-CLI-007) | Libraries of a workspace can be used from git and handed out as `.c3l`; **v0.4.0 released** |
| Later | REQ-FUT-001 semver, REQ-FUT-002 ccu-lsp integration, REQ-FUT-003 | — |

## Notes

- M0 done on 2026-12-03 (CI green on macOS and Linux).
- M1 done on 2026-12-03, except the interactive `new` (M5).
- M2 done on 2026-12-03. Not yet covered by automated tests: `rev` requests end to end, a path dependency that is an unpacked `.c3l`, a missing `git`, sharing the cache between two projects, and the spinner in a real TTY.
- M3 done on 2026-12-03, with `c3ro search` and `c3ro info`. Registry tests use a `file://` registry. Not yet covered: the real registry in CI, `update <name>` for a transitive-only dependency (only direct names are accepted), registry libraries' own dependencies (left to c3c), and a dependency renamed by its library's `provides` while also requested elsewhere.
- M4 done on 2026-12-03. Sibling dependencies are fetched in parallel, one progress line each; recipes run one at a time. raylib 5.5 builds from a CMake recipe on macOS and Linux (`examples/raylib`, in its own workflow `raylib.yml`, since it needs the network and CMake). Not yet covered: parallel fetches across levels of the tree (children wait for all their siblings).
- M5 done on 2026-12-03: prompts and the interactive `new`, boxes with wide-character widths, output snapshots, `c3ro build --target` (added to M5) and the release workflow. v0.1.0 is released; `mise use github:NaruseNia/c3ro` was checked on macOS arm64 and in a Linux arm64 container.
- M6 done on 2026-12-04, released as v0.2.0: workspaces with one lock at the root, commands by place with `-p` and `--workspace`, `new` and `workspace init` / `add` for members. Afterwards: parallel member builds by dependency level (`-j`), `--keep-going`, diagnostics paths from the workspace root, and a workspace cross build in CI on macOS and Linux.
- After M6 (2026-12-04): the repository became a c3ro workspace with the members `c3ro/` and `cubiq/`, built by c3ro itself (ADR-0013).
- M7 done on 2026-12-04, released as v0.3.0: Windows x64. CI runs the unit and end-to-end tests in Git Bash (without the pseudo-terminal tests), the raylib example builds on Windows, and the release workflow builds and checks a Windows zip. The prompts in a Windows console were checked by hand on a real machine (console input is read with `ReadFile`, since the C runtime's text mode held Enter back). Not covered by CI: the prompts in a Windows console, cross builds from Windows, and `.c3ro/deps` without developer mode on a real machine (CI runners may allow symlinks).
- M8 done on 2026-12-04, released as v0.4.0: `c3ro fmt` with c3fmt (REQ-CLI-006, ADR-0015); c3ro and cubiq are formatted with it (line length 150) and CI checks them (`mise run check:fmt`). Distributing libraries of a workspace (ADR-0016, ADR-0017): members can build into the root's `"output"` (REQ-WS-005), git and path dependencies pick a member of a workspace by name (REQ-DEP-010), and `c3ro package` writes `dist/<name>-<version>.c3l` (REQ-CLI-007).
- After M8, released as v0.5.0 on 2026-12-04 (from work on a project that uses c3ro): `-O0` to `-Oz` for `build`, `run` and `test`; options for c3c's test runner after `test --`; recipes of transitive dependencies in the asking package's `recipes/` (ADR-0006); `-q` shows warnings of the linker; a hint for unknown `c3ro.json` keys; the project lock `.c3ro/lock`, so several c3ro processes run in one project (also on Windows, in CI); `build`, `run`, `test` and `package` update a stale `c3ro.lock` unless `--locked` (ADR-0018), which CI and the release workflow use; the user references in `docs/reference/`.
- v0.5.1 on 2026-12-05: fixes from a self-review and two outside reviews of v0.5.0. Library members of a workspace build alone (c3c opens every `.c3l` in `.c3ro/deps`); the project lock is taken before `c3ro.json` is read, kept from child processes and held by `clean` and by `run` until the program starts; a cache lock between projects; `--locked` checks the whole resolved tree; lock files are validated and written through a temporary file; registry files in the cache are checked by sha256; Windows paths, `.cmd` commands, CRLF lock files and other fixes. Not fixed: different recipes for one request (the first wins), UNC paths, and Esc on Windows.
- v0.6.0 on 2026-12-05: recipes of dependencies need trust (`"recipes"` in `c3ro.json`, ADR-0020); `package --bundle` (ADR-0019); `init` in a c3c project, hand-written dependencies kept, `.c3l` file dependencies; `tree`, `why`, `outdated`, `cache list|clean|prune`, `--offline`, `--exclude`, `"platforms"`; `check`, `completions` and tasks (`c3ro x`). Fixes from an outside review before the release. Not fixed: a library first asked for by a dependency for another platform is not built, rollback across `project.json` and lock writes, and `-v` output mixed with progress.
- v0.6.1 on 2026-12-05: `package --bundle` lets a module span libraries, so a library that adds to the module of the library it builds on (as cubeui does to cubeui_core) can be bundled; c3c reports declarations that really clash.

- M1 comes first so cubiq's look is refined in daily use before dependencies arrive.
- Lua (M4) comes after the registry: the C binding is the heaviest part and benefits from a settled base.
