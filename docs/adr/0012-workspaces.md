# ADR-0012: Workspaces

- Status: Accepted
- Date: 2026-12-04

## Context

Path dependencies and transitive resolution already let one repository hold a library and the programs that use it, but each package then has its own `c3ro.lock` and `.c3ro/`, may resolve a shared library to different commits, and is built on its own. C3 has one global module namespace, so a program can link only one version of a library anyway (ADR-0004).

## Decision

- A `workspace` key in a `c3ro.json` makes a workspace root; `members` lists paths and globs. The root may be a package too, or only the workspace
- One resolution for the whole workspace: one `c3ro.lock` and one `.c3ro/` at the root. Members' `project.json` point at the root's `.c3ro/deps` and list only their own dependencies
- Workspace-wide settings (`overrides`, `c3c`, `fetch-url`, `cc`) and `recipes/` are read from the root only
- Members use each other through ordinary path dependencies, so a member still builds when copied out of the workspace
- Commands act on the members where they run: all of them at the root, one inside a member; `-p` and `--workspace` choose explicitly. Members build in parallel (`-j`), each after the members it depends on; their output is shown afterwards in order. The first failure stops members not yet started unless `--keep-going`
- `new` and `init` inside a workspace create members; `c3ro workspace init` and `workspace add` convert existing directories
- A package inside the root that `members` does not list stays standalone, so examples and fixtures can live in the repository
- Rejected: Cargo's `workspace.dependencies` (the root's `overrides` covers pinning), `exclude` (unlisted packages are already standalone), a lock per member (it would allow different versions inside one repository)

## Consequences

- Conflicts between members are found when any member is built, not only when the conflicting members are
- A library member is packed into a `.c3l` while dependencies are resolved, and packed again when the member itself is built; its users must not build at the same time, so parallel builds follow the dependency levels
- Moving a standalone package into a workspace leaves its old lock and `.c3ro/` unused until deleted
