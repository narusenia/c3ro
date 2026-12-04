# ADR-0006: Recipe locations and names

- Status: Accepted
- Date: 2026-12-03

## Context

Most C3 libraries do not know c3ro, so recipes cannot be expected inside dependencies. `build.lua` is a common name used by other tools.

## Decision

Lookup order:

1. `build` path in the consumer's `c3ro.json` entry
2. `recipes/<name>.lua` in the consumer's project
3. `recipes/<name>.lua` of the workspace or package whose `c3ro.json` asks for the dependency, when that is another project (a transitive dependency)
4. `c3ro.build.lua` at the dependency's root

- Consumer recipes use plain names; the `recipes/` directory states their role
- The dependency-side name carries the tool name because a repository root holds files of many tools
- A shared recipe repository is planned (REQ-FUT-003)

## Consequences

- Libraries unaware of c3ro work through consumer recipes
- Libraries that adopt c3ro need no configuration from users
- A library that builds its own dependencies with recipes in its `recipes/` works for its users without `build` entries; like a dependency's `c3ro.build.lua`, such a recipe is announced when it runs
