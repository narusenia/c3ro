# ADR-0016: Workspace output at the root

- Status: Accepted
- Date: 2026-12-04

## Context

Each member of a workspace builds into its own `output` of `project.json`, so programs and libraries end up spread over the repository. Collecting them at the root (as cargo's `target/`) makes them easier to find, ignore and package. c3c 0.8.6 has `--build-dir` and `--output-dir`, which override `output` of `project.json` for one command; c3c does not create the parent directories.

## Decision

- An optional `"output"` in the root's `"workspace"` object; without it, members keep their own `output`
- Each member gets `<root>/<output>/<member name>/` for both the build directory (objects, test runner) and the output; member names are unique, so targets of the same name in two members do not collide
- c3ro passes both flags to every c3c command of a member and to the build of a member used as a path dependency; `project.json` stays as it is, so a member copied out of the workspace still builds alone
- c3ro creates the directories before members build in parallel
- The root package keeps its own `output`
- Rejected: one flat directory for every member's programs and libraries (names collide), changing `output` in the members' `project.json` (a member would no longer build on its own)

## Consequences

- `c3c build` run by hand in a member still uses the member's own `output`
- `.c3ro/deps` links of member libraries point into `<root>/<output>/`
