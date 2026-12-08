# Configuration reference

A c3ro project is a c3c project with a `c3ro.json` next to its `project.json`:

```text
hello/
  project.json   c3c's file: sources, targets, options (c3ro edits two keys)
  c3ro.json      c3ro's file: dependencies and settings (you edit it, or c3ro add)
  c3ro.lock      written by c3ro: the exact dependencies (commit it)
  .c3ro/         written by c3ro: links to the dependencies (git-ignored)
  recipes/       optional Lua recipes, recipes/<name>.lua
```

Commands are in [cli.md](cli.md), recipes in [recipes.md](recipes.md).

## c3ro.json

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
  "overrides": {},
  "cc": { "linux-x64": "zig cc -target x86_64-linux-gnu" },
  "fmt": { "max_line_length": 120 }
}
```

Every key is optional; a project without `c3ro.json` has no dependencies. An unknown key is an error that names it (it may be a setting of a newer c3ro). When c3ro writes the file (`add`, `remove`), it sorts dependencies by name and puts each on one line.

| Key | Meaning |
|-----|---------|
| `c3c` | The c3c version the project expects. c3ro warns when `c3c --version` differs (`--strict`: fails). c3ro never installs c3c |
| `fetch-url` | The registry for registry dependencies, `search` and `info` (also read from `project.json`). A `file://` URL works |
| `dependencies` | The dependencies, by name ([below](#dependencies)) |
| `overrides` | Entries shaped like `dependencies` that replace every request of that name in the whole tree, including the project's own. Used to settle a conflict. Ignored in dependencies |
| `cc` | The C compiler command per cross target, `{ "<os-arch>": "<command>" }`, for `build --target` and recipes |
| `fmt` | c3fmt settings for `c3ro fmt` ([below](#fmt)) |
| `recipes` | Whether recipes of dependencies run: `{ "policy": "ask" \| "allow" \| "deny", "trusted": { "<dependency>": "<sha256>" } }` ([recipes.md](recipes.md#trusting-recipes-of-dependencies)). Root only |
| `tasks` | Commands for `c3ro x` ([below](#tasks)) |
| `platforms` | In a workspace member: the OSes or targets it is for, such as `[ "macos" ]` or `[ "linux-x64" ]`. Elsewhere `build`, `check`, `run`, `test` and `package` skip it, and its dependencies are locked but not built |
| `bundle` | `{ "cflags": { "<OS or target>": "<flags>" } }`: C flags that `package --bundle` adds to the bundle's targets of that OS or name, such as `{ "macos": "-mmacosx-version-min=11.0" }`. Root only |
| `workspace` | Makes the directory a workspace root ([below](#workspace)) |

### dependencies

The key is the library's name as c3c sees it (`provides` of the `.c3l`). Each entry has exactly one source:

| Entry | Source |
|-------|--------|
| `{ "path": "../util" }` | A directory relative to this `c3ro.json`: a project with a source-lib target (c3ro builds it on every build, so edits show at once), an unpacked `.c3l`, or a packed `.c3l` file such as `vendor/foo-1.2.0.c3l` |
| `{ "git": "<url>", "tag": "v1" }` | A git repository at a tag, a commit (`"rev"`) or a branch (`"branch"`); exactly one of the three. A branch moves only on `c3ro update` |
| `{ "registry": "ns/name@version" }` | A library from the registry, fetched with `c3c fetch`; the version is required |

`"build": "<file.lua>"` (git and path) names a recipe that builds the library ([recipes.md](recipes.md)). Without a recipe, a git dependency must be an unpacked `.c3l` (with `manifest.json`) or a project with a source-lib target.

`"platforms": [ "windows", "linux-x64" ]` limits a dependency to these OSes (`macos`, `linux`, `windows`) or targets (`macos-aarch64`, `linux-x64`, …), matched against the host or `build --target`. Elsewhere it is still resolved and recorded in `c3ro.lock`, so every machine writes the same lock file, but it is not built, linked or listed in `project.json`, and neither are the libraries it alone asks for. A path for another platform need not exist. A dependency's `.c3l` lists the dependencies its `c3ro.json` asks for on the target being built, even when the `project.json` committed in it was written on another platform.

Versions are exact: there are no ranges. A dependency's own `c3ro.json` brings its dependencies; when two requests for one name differ, c3ro shows the tree with the conflicting requests, and an entry in `overrides` settles it.

A git or path dependency may be a workspace with several libraries: the member is found by the dependency's name (see `add --name` in [cli.md](cli.md#add)).

### tasks

```json
"tasks": {
  "gen": [ "c3c", "compile-run", "tools/gen.c3" ],
  "serve": "python3 -m http.server -d build",
  "assets": "lua:tools/assets.lua"
}
```

| Value | Runs |
|-------|------|
| A list of words | That command, without a shell (the same on every OS) |
| A string | A shell line: `sh -c` on macOS and Linux, `cmd /c` on Windows. Arguments after the task name are appended; on Windows an argument with `"`, `&`, `|`, `<`, `>`, `^`, `%`, `!`, `(` or `)` is refused, so use a list task for those |
| `"lua:<file>"` | A Lua script with the [recipe API](recipes.md#api) and `c3ro.args`; `c3ro.out_dir` is `.c3ro/task` |

### fmt

An object of [c3fmt](https://github.com/lmichaudel/c3fmt)'s settings with string, integer or boolean values, such as `{ "max_line_length": 100, "brace_style": "K&R", "use_tabs": false }`. c3ro writes them to `.c3ro/c3fmt.conf` and adds `newline_at_eof: true` unless it is set. `.c3fmt` files are not read. The c3fmt that comes with c3c 0.8.6 (0.3.4) does not know settings added later.

### workspace

```json
{
  "workspace": { "members": ["libs/*", "apps/cli"], "output": "build" },
  "dependencies": {}
}
```

| Key | Meaning |
|-----|---------|
| `members` | Paths and globs relative to the root (`*` and `?` within one path segment, `**` for any depth). A glob matches directories with a `project.json`; a plain path must have one |
| `output` | Optional. Build every member into `<root>/<output>/<member>/` instead of its own `"output"`, without changing its `project.json`. A relative directory inside the root |

- A member's name is its directory's name, and must be unique. Members depend on each other with path dependencies (`c3ro add ../../libs/core`)
- The root may also be a package itself (with a `project.json`), or hold only the workspace
- `c3ro.lock` and `.c3ro/` exist only at the root, and every library has one version in the whole workspace
- `overrides`, `c3c`, `fetch-url`, `cc`, `fmt`, `recipes`, `bundle` and `recipes/` are read at the root only; in a member they are ignored with a warning
- Workspaces do not nest

## project.json

c3ro reads `project.json` (targets, `sources`, `test-sources`, `output`, `version`, `opt`) and changes only two keys, as a text edit that keeps comments, trailing commas and formatting:

- `dependency-search-paths` gets `.c3ro/deps` (in a workspace member, the root's, such as `../../.c3ro/deps`)
- `dependencies` lists the resolved libraries. Names you wrote there yourself, such as a library in `lib/`, stay in front: c3ro changes only the names it put there (those in `c3ro.lock` or `.c3ro/deps/`)

So plain `c3c build` and editors see the dependencies after `c3ro fetch`. c3ro prints `project.json updated` when it changes the file.

## c3ro.lock

```json
{
  "version": 1,
  "c3c": "0.8.6",
  "packages": [
    { "name": "raylib", "source": "git", "location": "https://github.com/raysan5/raylib.git", "request": "tag:5.5", "commit": "c1ab645…", "recipe": "bd5f853…", "requested-by": [ "(root)" ] }
  ]
}
```

One entry per library, sorted by name: where it comes from, what was asked (`tag:v1`, `branch:main`, …), the resolved `commit` (git) or `sha256` (registry), the sha256 of the `recipe` that built it, and `requested-by` (`(root)` for the project's own `c3ro.json`, else the dependencies or workspace members that asked). Commit it, so every machine builds the same dependencies.

- `build`, `run`, `test`, `package` and `fetch` use a lock file that matches `c3ro.json` as it is, without network when the dependencies are in the cache
- When `c3ro.json` or a recipe changed (a dependency added, changed or removed anywhere in the tree), they update the lock file and print `Updated c3ro.lock`; with `--locked` (`build`, `check`, `run`, `test`, `package`, `tree`, `why`, `outdated`) they fail instead, which suits CI
- An entry with an unknown source, a missing or cut commit or checksum, or a repeated name makes the lock file invalid. Line ends (LF or CRLF) do not matter
- c3ro writes `c3ro.json`, `c3ro.lock` and `project.json` through a temporary file, so an interrupted write leaves the old file
- Another c3c version alone does not rewrite it
- `c3ro update` resolves again on purpose

## Directories

| Path | Contents |
|------|----------|
| `.c3ro/deps/<name>.c3l` | A link to each library (in the cache, or the path dependency's output). Removed by `clean --deps` |
| `.c3ro/lock` | Held by a running c3ro, so several can run in one project. `clean --deps` keeps it |
| `.c3ro/built/` | Libraries that recipes built from path dependencies |
| Cache (`C3RO_CACHE`, else `$XDG_CACHE_HOME/c3ro` or `~/.cache/c3ro`, `%LOCALAPPDATA%\c3ro` on Windows) | Git mirrors (`git/`), checkouts (`src/`), recipe builds (`built/`) and registry downloads (`registry/`), shared by all projects; `lock` there is held while a project resolves dependencies, and `used/` records when a build last used each entry. Only `c3ro cache clean` and `cache prune` remove anything |
| `dist/` | `c3ro package`'s `.c3l` files, and `dist/bundle/` for `--bundle` (git-ignored by `new`) |
