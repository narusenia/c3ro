# c3ro

A project and package manager for [C3](https://c3-lang.org), written in C3.

- `c3ro new`, `build`, `run`, `test` on top of `c3c`, with clean, modern output
- Dependencies from the c3c registry, git and local paths, pinned in `c3ro.lock`
- Lua recipes for libraries that need a special build
- Cross builds: `c3ro build --target linux-x64`
- Formatting with c3fmt: `c3ro fmt`
- Workspaces: several packages in one repository with one `c3ro.lock`, built in parallel
- Ships **cubiq**, a terminal styling library for C3

<img src="docs/images/add-run.png" alt="c3ro add ../mathx, then c3ro run" width="520">

Status: v0.7.0, with member platforms, builds of only the chosen members' dependencies and the host target for c3c ([release notes](https://github.com/NaruseNia/c3ro/releases/tag/v0.7.0)); macOS, Linux and Windows x64. See [docs/requirements/overview.md](docs/requirements/overview.md) and [docs/implementation/roadmap.md](docs/implementation/roadmap.md).

## Output

Compile errors come with the source line:

<img src="docs/images/compile-error.png" alt="c3ro build showing a type error with a source excerpt" width="640">

Two different requests for one library fail with the dependency tree:

<img src="docs/images/conflict.png" alt="c3ro add failing with a conflict tree for leaf" width="600">

## Formatting

`c3ro fmt` formats the project's sources with [c3fmt](https://github.com/lmichaudel/c3fmt), which comes with c3c's release archives; `c3ro fmt --check` only reports. Settings go in `c3ro.json`:

```json
{ "fmt": { "max_line_length": 100, "brace_style": "K&R" } }
```

See [REQ-CLI-006](docs/requirements/REQ-CLI.md).

## Workspaces

```sh
c3ro new repo --kind workspace && cd repo
c3ro new libs/core --kind source-lib
c3ro new apps/cli
cd apps/cli && c3ro add ../../libs/core && cd ../..
c3ro build            # every member, libraries first; -p <member> for one
```

The root's `c3ro.json` lists the members (`"workspace": { "members": ["libs/*", "apps/cli"] }`) and holds the only `c3ro.lock` and `.c3ro/`. With `"output": "build"` in `"workspace"`, every member builds into `build/<member>/` at the root. Other projects use a library of a workspace by name: `c3ro add github:user/repo@v1 --name core`, and `c3ro package` writes every library as `dist/<name>-<version>.c3l` for a release. Inside a member, commands work on that member. Try [examples/workspace](examples/workspace/); details in [REQ-WS](docs/requirements/REQ-WS.md).

## Install

```sh
mise use github:NaruseNia/c3ro
```

Or take an archive from [Releases](https://github.com/NaruseNia/c3ro/releases). c3ro needs `c3c` (0.8.x) and `git` at run time.

Windows x64 is supported since v0.3.0. Projects with C sources (and recipes that call `cl`) need the Visual Studio Build Tools there, as c3c does; see [REQ-OPS-002](docs/requirements/REQ-OPS.md).

## Try it

```sh
mise install          # c3c 0.8.6
mise run build        # c3ro/build/c3ro, built by c3ro itself
cd examples/hello && ../../c3ro/build/c3ro run -- Alice
```

More in [examples/](examples/README.md). `mise run install` copies c3ro to `~/.local/bin`. The repository is itself a c3ro workspace: `c3ro/` (the CLI) and `cubiq/` (the styling library), see [ADR-0013](docs/adr/0013-repository-workspace.md).

## Documentation

- [Command-line reference](docs/reference/cli.md): every command, option and environment variable
- [Configuration reference](docs/reference/configuration.md): `c3ro.json`, `c3ro.lock`, workspaces and what c3ro writes
- [Recipe reference](docs/reference/recipes.md): Lua recipes that build C libraries as dependencies

## License

Dual-licensed under MIT ([LICENSE-MIT](LICENSE-MIT)) or Apache-2.0 ([LICENSE-APACHE](LICENSE-APACHE)).
