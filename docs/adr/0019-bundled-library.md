# ADR-0019: One .c3l with every library it needs

- Status: Accepted
- Date: 2026-12-05

## Context

`c3ro package` (ADR-0017) writes one `.c3l` per library and leaves dependencies out. A user of c3c alone then has to find every library the one they want needs, list each in `project.json` (cubeui needs 7), and keep the file names unversioned, because c3c finds a library by the file name `<name>.c3l`. c3c does not follow the `dependencies` of a library's manifest for them.

## Decision

- `c3ro package --bundle` packs one library member and every library it needs (workspace members, recipe-built libraries, git and registry libraries) into `dist/bundle/<name>.c3l`, without a version in the file name. `<name>` is the source-lib target's name, or `--name`; it is also `"provides"`
- The libraries it needs come from `c3ro.lock` (`requested-by`), so the bundle holds what the build uses. They are ordered with each library before the ones it needs, for linkers that read libraries in order
- Each library goes below `<lib>/`. One `manifest.json`:
  - `sources`, `c-sources` and `c-include-dirs` get the `<lib>/` prefix and are joined
  - every library's `linklib-dir` goes into one `linked-libs/`, per target as c3c expects
  - `targets` are the ones every library that names targets has in common; per target, `linked-libraries` and `link-args` are joined without repeats, and paths get the prefix
  - `dependencies` keep only libraries not in the bundle
  - `version`, `langrev` and `authors` come from the chosen library
- Anything that cannot keep its meaning in one library is an error, not a choice: a linked library file in two libraries, C sources with different `cflags`, different `wincrt`, no common target, and keys that apply to all of a library or run code (`exec`, `cc`, `templates`, per-target `cflags` and `*-override`)
- A module may span libraries, as C3 allows; c3c reports declarations that really clash. Until v0.6.0 a module in two libraries was an error, which refused libraries that add to the module of the library they build on
- More than one library in the chosen packages is an error; `-p` picks the member
- Rejected: a choice of winner on a clash (the library would build differently from what was tested), the bundle next to the versioned files in `dist/` (two kinds of file in one place)

## Consequences

- A bundle holds other people's libraries; their licenses travel with it, and the user publishes it
- A bundle with a recipe-built library supports only the target it was built for
- The `.c3l` of the chosen library is rebuilt each time; the others are read from `.c3ro/deps/`
