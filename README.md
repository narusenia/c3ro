# c3ro

A project and package manager for [C3](https://c3-lang.org), written in C3.

- `c3ro new`, `build`, `run`, `test` on top of `c3c`, with clean, modern output
- Dependencies from the c3c registry, git and local paths, pinned in `c3ro.lock`
- Lua recipes for libraries that need a special build
- Cross builds: `c3ro build --target linux-x64`
- Ships **cubiq**, a terminal styling library for C3

<img src="docs/images/add-run.png" alt="c3ro add ../mathx, then c3ro run" width="520">

Status: early development; `new`, `build`, `run`, `test`, `clean` and dependencies (registry, git, path, transitive) and Lua build recipes, the interactive `c3ro new` and cross builds work; the v0.1.0 release is next. See [docs/requirements/overview.md](docs/requirements/overview.md) and [docs/implementation/roadmap.md](docs/implementation/roadmap.md).

## Output

Compile errors come with the source line:

<img src="docs/images/compile-error.png" alt="c3ro build showing a type error with a source excerpt" width="640">

Two different requests for one library fail with the dependency tree:

<img src="docs/images/conflict.png" alt="c3ro add failing with a conflict tree for leaf" width="600">

## Try it

```sh
mise install          # c3c 0.8.6
mise run build        # build/c3ro
cd examples/hello && ../../build/c3ro run -- Alice
```

More in [examples/](examples/README.md). `mise run install` copies c3ro to `~/.local/bin`.

## License

Dual-licensed under MIT ([LICENSE-MIT](LICENSE-MIT)) or Apache-2.0 ([LICENSE-APACHE](LICENSE-APACHE)).
