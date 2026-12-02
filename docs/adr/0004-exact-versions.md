# ADR-0004: Exact versions and one version per library

- Status: Accepted
- Date: 2026-12-03

## Context

C3 modules share one global namespace, so two versions of one library cannot be linked into one program. The C3 library ecosystem is still small.

## Decision

- Every request names an exact version, tag, commit or branch
- Resolution keeps one entry per name; differing requests are an error, shown as a tree
- The root project can force a choice with `overrides`
- The lock file is a flat list
- Semver ranges are planned (REQ-FUT-001) on top of the same one-version model

## Consequences

- Conflicts are solved by hand, but the result is predictable
- No version solver is needed for v0.1
