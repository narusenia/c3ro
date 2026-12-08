# DEP requirements (dependencies)

## REQ-DEP-001: `c3ro.json` manifest

| Item | Value |
|------|-------|
| ID | REQ-DEP-001 |
| Priority | Must |
| Status | Draft |

### Description

c3ro's own settings live in `c3ro.json` next to `project.json` (ADR-0002). `project.json` stays the source of truth for everything c3c knows (sources, targets, options).

```json
{
  "c3c": "0.8.6",
  "fetch-url": "https://example.com/registry",
  "dependencies": {
    "raylib": { "registry": "c3lang/raylib6@6.0" },
    "mylib":  { "git": "https://github.com/user/mylib", "tag": "v0.3.0" },
    "zlib":   { "git": "https://github.com/madler/zlib", "rev": "51b7f2a", "build": "recipes/zlib.lua" },
    "util":   { "path": "../util" }
  },
  "overrides": { }
}
```

- `c3c`: expected c3c version (REQ-OPS-001)
- `fetch-url`: optional registry for registry dependencies (REQ-DEP-004)
- `dependencies.<name>`: exactly one of `registry`, `git`, `path`; `git` takes exactly one of `tag`, `rev`, `branch`; `build` is an optional recipe path (REQ-LUA-002); `registry` must name a version (`ns/name@version`, ADR-0004)
- `overrides`: same shape as `dependencies`; replaces any dependency of that name anywhere in the tree (REQ-DEP-007)
- `fmt`: settings for c3fmt, used by `c3ro fmt` (REQ-CLI-006)
- The key is the library name c3c sees (`provides` of the `.c3l`)

Parsed with the C3 standard library JSON parser. Unknown keys are an error naming the key and the entry (the parser gives no file positions), and saying that the file may need a newer c3ro than the running version. When c3ro writes the file (`add`, `remove`), dependencies and overrides are sorted by name and each entry is on one line.

### Acceptance criteria

- [x] Each example entry above parses
- [x] An entry with two sources, or `git` without a ref, is rejected with a message naming the entry
- [x] A missing `c3ro.json` means no dependencies
- [x] An unknown key names the running c3ro version and says a newer c3ro may be needed

### Dependencies

- None

## REQ-DEP-002: Path dependencies

| Item | Value |
|------|-------|
| ID | REQ-DEP-002 |
| Priority | Must |
| Status | Draft |

### Description

`{ "path": "../util" }` points to a directory relative to `c3ro.json`. The directory is either an unpacked `.c3l` (has `manifest.json`) or a c3ro/c3c project with a `source-lib` target, which c3ro builds into a `.c3l`. The path may also name a packed `.c3l` file (a zip, as c3c or a release makes it), whose file name may carry a version (`vendor/foo-1.2.0.c3l`); `add` then names the dependency `foo`, and `.c3ro/deps/foo.c3l` points to the file. A path dependency is not copied into the cache; changes are picked up on the next build (a project is rebuilt with c3c on every build). The lock file records the path but no hash.

### Acceptance criteria

- [x] An edit in the path dependency is visible on the next `c3ro build`
- [ ] Both directory kinds work

### Dependencies

- REQ-DEP-001

## REQ-DEP-003: Git dependencies

| Item | Value |
|------|-------|
| ID | REQ-DEP-003 |
| Priority | Must |
| Status | Draft |

### Description

c3ro runs the `git` command (no libgit2). It clones into the cache (REQ-DEP-008), checks out the commit from the lock file, or resolves `tag` / `rev` / `branch` to a commit and records it. A `branch` moves only on `c3ro update`.

After checkout, the library is produced by, in order: the recipe (REQ-LUA-002), an existing `manifest.json` (unpacked `.c3l`), or a `project.json` with a `source-lib` target.

Short forms for `c3ro add`: `github:user/repo@v1.0` (tag), `github:user/repo#51b7f2a` (rev), and full URLs.

### Acceptance criteria

- [ ] A tag, a rev and a branch dependency resolve to commits recorded in the lock file
- [x] With an existing lock file, no `git fetch` runs when the commit is already in the cache
- [ ] A missing `git` command gives a clear error

### Dependencies

- REQ-DEP-001, REQ-DEP-005, REQ-DEP-008

## REQ-DEP-004: Registry dependencies through `c3c fetch`

| Item | Value |
|------|-------|
| ID | REQ-DEP-004 |
| Priority | Must |
| Status | Draft |

### Description

`{ "registry": "c3lang/raylib6@6.0" }` is fetched by running `c3c --decompress=no --path <tmp> fetch` (c3c 0.8.6), which verifies the sha256 from the repository. c3ro hashes the downloaded `.c3l`, stores it as `<cache>/registry/<sha256>/<name>.c3l`, records the sha256 in the lock file and passes it back on later fetches (`ns/name@ver:sha256`); a locked sha256 already in the cache needs no network. A `fetch-url` in `c3ro.json` (first) or `project.json` selects another repository and is passed as `--fetch-url`; a `file://` URL works, which the offline tests use.

c3ro does not re-implement the registry protocol; it only runs `c3c fetch` with output captured and shows c3c's reason on failure.

`c3ro search [query]` and `c3ro info <ns/name>` show `c3c fetch-list [query]` and `c3c fetch-info` from the same repository; the query is part of `ns/name` or `tag:<tag>`. `info` adds a hint with the `c3ro add` line for the latest version.

### Acceptance criteria

- [x] A registry dependency is fetched into `.c3ro/deps/` and builds
- [x] A changed checksum fails the fetch with a clear message

### Dependencies

- REQ-DEP-005, REQ-DEP-008

## REQ-DEP-005: Lock file `c3ro.lock`

| Item | Value |
|------|-------|
| ID | REQ-DEP-005 |
| Priority | Must |
| Status | Draft |

### Description

A flat list, one entry per library (ADR-0004): name, source kind and location, the request (`tag:v1`, `branch:main`, ...), the resolved `commit` (git) or `sha256` (registry), and `requested-by` (`(root)` for `c3ro.json`, else the names of the dependencies that asked, sorted). The c3c version used is recorded at the top. JSON, sorted by name, so diffs stay small. `recipe`: the sha256 of the Lua recipe that built the library, when one did (REQ-LUA-004). For git the commit is the integrity anchor, so the produced `.c3l` is not hashed.

A lock file that matches `c3ro.json` is used as is by `build`, `run`, `test`, `package` and `fetch`; `update` resolves again. One that does not match (or a recipe that changed) is brought up to date by `fetch`, and by `build`, `run`, `test` and `package`, which report `Updated c3ro.lock` (ADR-0018). With `--locked`, the whole resolved tree must equal the lock file, not only the direct requests. A lock file entry without a full commit or sha256, with an unknown source or a repeated name is invalid; CRLF line ends are no change. These four do not rewrite the lock file for another c3c version alone. With `--locked` they fail instead.

### Acceptance criteria

- [ ] Two machines with the same lock file and c3c version produce the same `.c3ro/deps/`
- [x] `c3ro build` does not change a lock file that matches, even with another c3c version
- [x] `c3ro build` updates a lock file that does not match and reports it; `c3ro build --locked` fails instead

### Dependencies

- REQ-DEP-001

## REQ-DEP-006: `project.json` partial update

| Item | Value |
|------|-------|
| ID | REQ-DEP-006 |
| Priority | Must |
| Status | Draft |

### Description

So that plain `c3c build` and editors (ccu-lsp) see dependencies, c3ro writes two keys of `project.json` (ADR-0007):

- `dependency-search-paths` contains `.c3ro/deps`
- `dependencies` lists the names of all resolved libraries, after the names written there by hand. A name is c3ro's when it was in `c3ro.lock` or `.c3ro/deps/` before the run; the others (such as a library in `lib/` of a c3c project) stay

The change is a text edit of those two values only. Comments, trailing commas, key order and formatting elsewhere stay byte-identical. When a key is missing it is inserted as the first member of the object (always valid JSON, whatever follows). c3ro prints `project.json updated` when it changes the file.

### Acceptance criteria

- [x] A `project.json` with comments and trailing commas keeps them after `c3ro add`
- [x] `c3c build` works without c3ro after `c3ro fetch`
- [x] No write happens when the values are already correct
- [x] A dependency written by hand (`lib/handlib.c3l`) stays through `add` and `remove` of c3ro dependencies

### Dependencies

- REQ-DEP-009

## REQ-DEP-007: Transitive dependencies, conflicts and overrides

| Item | Value |
|------|-------|
| ID | REQ-DEP-007 |
| Priority | Must |
| Status | Draft |

### Description

A dependency with its own `c3ro.json` brings its dependencies (git and path dependencies; registry libraries carry no `c3ro.json`). Versions are exact (ADR-0004). A path inside a dependency's `c3ro.json` is relative to that dependency. When two requests for one name differ (source, location or ref), resolution fails and c3ro prints the dependency tree with each request, the conflicting ones in red. An entry in the root `overrides` replaces every request of that name, including the root's own, and resolves the conflict. `overrides` in dependencies are ignored. `project.json` lists every resolved library. A source-lib dependency is built without its own dependencies present (c3c records them in the `.c3l` manifest).

### Acceptance criteria

- [x] A three-level chain resolves and appears in the lock file
- [x] A conflict shows both paths in the tree
- [x] An override resolves the conflict

### Dependencies

- REQ-DEP-001, REQ-DEP-005

## REQ-DEP-008: Cache and project layout

| Item | Value |
|------|-------|
| ID | REQ-DEP-008 |
| Priority | Must |
| Status | Draft |

### Description

- Global cache: `$XDG_CACHE_HOME/c3ro` (default `~/.cache/c3ro`), overridable with `C3RO_CACHE`. Holds git clones and built `.c3l` files keyed by sha256, shared between projects
- Cache layout: `git/<url>` (bare mirrors), `src/<url>-<commit>` (checked-out trees; a source-lib project is built inside it)
- Project: `.c3ro/deps/<name>.c3l`, a symlink to the library (on Windows possibly a junction, hard link or copy, REQ-OPS-002) (in the cache, or the path dependency); `.c3ro/` is git-ignored. Symlinks only for now (macOS and Linux); a copy fallback comes with Windows
- Several c3ro processes may run in one project at once. Each takes `.c3ro/lock` (`flock`, `LockFileEx` on Windows; not inherited by the programs it starts) before it reads `c3ro.json` and keeps it while it resolves, builds or tests, so no build sees `.c3ro/deps` or a library member change under it and two `add`s do not lose one another; another process prints `Waiting` and goes on when the lock is free. `run` gives it up once the program has started. While dependencies are resolved, c3ro also holds `<cache>/lock`, so projects that share the cache do not remove each other's checkouts, downloads or recipe builds On macOS and Linux a link that already points at the library is also kept, and a changed one is replaced in one step (a new link renamed over the old)
- `c3ro clean` removes c3c's output directory; `c3ro clean --deps` also removes everything in `.c3ro/` but `lock`, holding the lock while it does. The global cache is never removed implicitly
- `--offline` uses the cache only: git dependencies resolve from the mirrors already there (also for `update`), registry libraries from cached files; anything missing fails with `not in the cache, and --offline does not fetch it`. `search` and `info` refuse it (exit 2). Commands a recipe runs are not checked

### Acceptance criteria

- [ ] A second project using the same dependency does not clone or build it again
- [x] Deleting `.c3ro/` and running `c3ro build` restores it from the cache without network
- [x] Two `c3ro build` runs in one workspace at once both succeed (macOS, Linux)
- [x] The same on Windows (CI)
- [x] `--offline fetch` restores `.c3ro/` from the cache without running `git fetch`; with an empty cache it fails for git and registry dependencies

### Dependencies

- None

## REQ-DEP-009: `add`, `remove`, `fetch`, `update`

| Item | Value |
|------|-------|
| ID | REQ-DEP-009 |
| Priority | Must |
| Status | Draft |

### Description

- `c3ro add <spec> [--name n] [--build recipe.lua]`: add to `c3ro.json`, resolve, fetch, update the lock file and `project.json`
- `c3ro remove <name>`: the reverse
- `c3ro fetch`: make `.c3ro/deps/` match the lock file (create the lock file if missing)
- `c3ro update [name]`: re-resolve branches and registry entries, rewrite the lock file (a registry entry takes the sha256 the repository now publishes). `name` may be any library in the lock file; the other members of its git repository are resolved again with it, so they stay on one commit
- `c3ro search [query]`, `c3ro info <ns/name>`: browse the registry (REQ-DEP-004)

Fetches of independent dependencies run in parallel and show one progress line each (REQ-UI-003).

### Acceptance criteria

- [ ] `c3ro add github:user/repo@v1` then `c3ro build` works
- [ ] `c3ro remove` leaves `c3ro.json`, the lock file and `project.json` as before the add
- [x] A failed fetch leaves `c3ro.json` and the lock file unchanged

### Dependencies

- REQ-DEP-001 to REQ-DEP-008

## REQ-DEP-010: Dependencies on workspace members

| Item | Value |
|------|-------|
| ID | REQ-DEP-010 |
| Priority | Should |
| Status | Draft |

### Description

A git or path dependency may point to a workspace root (REQ-WS-001) that has no library of its own, such as a repository with several libraries (ADR-0017).

- c3ro picks the member whose source-lib target or directory has the dependency's name: `c3ro add github:user/repo@v1 --name core`. Without `--name`, the name is the repository's, so a member named like the repository is taken; else the only library member; with several, `add` fails and lists them
- In `c3ro.json` and `c3ro.lock` the dependency is the repository, as any git dependency; the member is found again by name
- A path dependency of such a member that points inside the same repository (its sibling members) is requested as the same repository and ref, so `c3ro.lock` records the repository, not a cache path, and the siblings come from the same commit
- The workspace's own `overrides` and `"output"` are not used; its `recipes/` serves the dependencies its members ask for (REQ-LUA-002)

### Acceptance criteria

- [x] A git workspace with the libraries alpha and beta (alpha uses beta through a path) is added with `--name alpha`, builds and runs; beta is locked as the same repository and tag
- [x] Without `--name`, `add` fails and names alpha and beta; an unknown name fails and names them too
- [x] beta can also be added directly from the same tag without a conflict
- [x] Without `--name`, a repository named alpha that holds alpha and beta gives alpha

### Dependencies

- REQ-DEP-003, REQ-DEP-007, REQ-WS-001

## REQ-DEP-011: `tree`, `why`, `outdated`

| Item | Value |
|------|-------|
| ID | REQ-DEP-011 |
| Priority | Should |
| Status | Draft |

### Description

The three commands first bring `c3ro.lock` in line with `c3ro.json` as `build` does (`--locked` fails instead, `--offline` uses the cache), then read it. Their results go to stdout as plain text.

- `tree` prints each chosen package, then the libraries it asks for and, below each, the ones that library asks for (`requested-by` in the lock), with the source, request and short commit. A library shown before is marked `(*)` and not expanded again
- `why <name>` prints every chain from a package to the library, one per line: `cli → core → leaf`. A library that is not in the lock fails
- `outdated` lists git dependencies on a tag with a higher version-like tag in the repository (`v1.10` > `v1.9`; other tags are ignored), git dependencies on a branch whose branch moved, and registry libraries with a higher `Latest` version. Path dependencies and revs are not checked. It fetches the mirrors (not with `--offline`) but changes neither `c3ro.json` nor the lock

### Acceptance criteria

- [x] `tree` shows a git tag and a branch dependency; in a workspace each member, with a repeated library marked `(*)`
- [x] `why leaf` lists `cli → leaf`, `core → leaf` and `cli → core → leaf`
- [x] `outdated` reports nothing when up to date, then a new tag `v1.5` (not `not-a-version`) and a moved branch

### Dependencies

- REQ-DEP-005, REQ-DEP-007

## REQ-DEP-012: `cache`

| Item | Value |
|------|-------|
| ID | REQ-DEP-012 |
| Priority | Could |
| Status | Draft |

### Description

The cache (REQ-DEP-008) is shared by every project and grows; c3ro removes from it only when asked.

- `c3ro cache` or `cache list` prints the cache directory and, for `git/`, `src/`, `built/` and `registry/`, the number of entries and their size
- Each time a dependency resolves, c3ro marks the entries it used (the mirror, the checkout, the recipe build, the registry file) in `<cache>/used/<kind>/<entry>`
- `cache prune` removes entries not marked for 30 days (`--days <n>`); an entry without a mark counts from its own time. `cache clean` removes every entry and the marks
- Both hold `<cache>/lock`, so no project resolves meanwhile. Removed entries come back on the next build of a project that needs them; `.c3ro/deps` links point nowhere until then, so plain `c3c build` needs `c3ro fetch` first

### Acceptance criteria

- [x] `cache list` counts the mirrors and checkouts of a project
- [x] `cache prune` keeps entries used now; with their marks dated 2000, `--days 7` removes them and keeps the mirrors still in use
- [x] `cache clean` empties the cache but its lock, and the next build fetches again
- [x] An unknown `cache` command exits 2

### Dependencies

- REQ-DEP-008

## REQ-DEP-013: Dependencies for some platforms

| Item | Value |
|------|-------|
| ID | REQ-DEP-013 |
| Priority | Could |
| Status | Draft |

### Description

A dependency entry may carry `"platforms": [ ... ]`: OS names (`macos`, `linux`, `windows`) or targets (`macos-aarch64`, `linux-x64`). It applies when one of them is the OS or the target being built (the host, or `build --target`).

- A dependency that does not apply is resolved as usual (git fetched and checked out, registry file downloaded) and recorded in `c3ro.lock`, so the lock file is the same on every machine and `--locked` passes everywhere. It is not built by its recipe, not linked in `.c3ro/deps` and not listed in `project.json`; its recipe checksum in the lock is kept as recorded by a machine where it applies. The libraries it asks for are treated the same way
- A path dependency that does not apply need not exist
- The status line says `(not for this target)`
- A library asked for both by a dependency that does not apply and by one that does is built, linked and listed, whichever request c3ro reaches first
- A dependency packed from its own `project.json` (a workspace member reached by git or path, REQ-DEP-010, or any library with a `c3ro.json`) gets in its `.c3l` the dependencies its `c3ro.json` asks for on this target, whatever the committed `project.json` lists for the platform it was written on. Names its `project.json` lists that c3ro does not resolve were written by hand and stay. c3ro writes the corrected `.c3l` beside the packed one as `<name>.<target>.c3l` and links that one; the dependency's `project.json` is not changed

### Acceptance criteria

- [x] With a git dependency for `beos` and one for the host OS, `build` locks both and links and lists only the host's; `--locked` passes
- [x] A path dependency for `beos-x64` that does not exist does not fail
- [x] `"platforms"` that is not a list fails with a message
- [x] In a workspace, a library asked for by an earlier member only for `plan9` and by a later member for every OS is linked and listed in the later member's `project.json`
- [x] A member of a git workspace whose `c3ro.json` asks for one library on the host OS and another on a second OS, and whose committed `project.json` lists the second one, builds and runs; its `.c3l` lists the host's library, and after `check --target` for the second OS the second one

### Dependencies

- REQ-DEP-001, REQ-DEP-005, REQ-DEP-006
