# ADR-0017: Distributing libraries from a workspace

- Status: Accepted
- Date: 2026-12-04

## Context

A workspace (ADR-0012) often holds libraries meant for other projects, such as cubiq in c3ro's repository. Before this, a git dependency had to be a repository whose root is a library, so the libraries of a workspace could not be used from git, and there was no command to make `.c3l` files to hand out. c3c packs a source-lib target into a `.c3l` (a zip with `manifest.json` and the sources).

## Decision

- Two routes: git dependencies on workspace members for c3ro users, and `.c3l` files for everyone else. The c3c registry is left for later (REQ-FUT-003)
- A git or path dependency on a workspace root picks the member by the dependency's name (its source-lib target or directory), like cargo picks a package of a git workspace; no new key in `c3ro.json`. Without a name, the member named like the repository, else the only library member, else an error listing them
- Path dependencies between members inside the fetched repository become requests for the same repository and ref, so the lock stays portable and siblings come from the same commit
- Versions follow the repository's tags; c3ro does not tie member versions to tags. A git dependency fixes a commit of the whole repository, so a member's own tag would not pin its siblings
- `c3ro package` builds the source-lib targets of the chosen packages into `dist/<name>-<version>.c3l` at the root; dependencies outside the workspace are not bundled, only named in the `.c3l` manifest. Uploading is left to the user's CI
- Rejected: a `"dir"` key for subdirectories (breaks when members move, and names already identify members), per-member tags with checks, bundling other people's libraries into `dist/` (later added as `--bundle`, in `dist/bundle/`: ADR-0019), `gh release upload` from c3ro

## Consequences

- A member found by name can be renamed only together with its users' `--name`
- A consumer recipe for a workspace repository runs in the chosen member's directory
