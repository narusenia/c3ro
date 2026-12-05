# ADR-0020: Recipes of dependencies run only when trusted

- Status: Accepted
- Date: 2026-12-05

## Context

A recipe is a Lua script that runs any command (REQ-LUA-004). Until v0.5, a recipe that came with a dependency (its `c3ro.build.lua`, its `"build"` entry, or the `recipes/` of the package that asks for it) ran when the dependency was fetched, with only a notice. Adding a dependency, or a new commit of it, could run code nobody read.

## Decision

- The root's `c3ro.json` gets `"recipes": { "policy": ..., "trusted": { "<dependency>": "<sha256>" } }`. The default policy is `ask`; `allow` keeps the old behaviour, `deny` refuses every recipe of a dependency
- Trust is per dependency and per sha256 of the recipe, so a changed recipe is asked about again, and the list is committed with the project, so CI runs what a person allowed
- The check happens in the resolver's worker threads, which only record what they stopped at. The main thread asks in a terminal after the resolution has stopped, writes the answer to `c3ro.json` on disk (not the manifest in memory, which a failed `add` must not save), and resolves again; resolution is cached, so it costs little
- Without a terminal there is no question: it fails with the entry to add
- The project's own recipes always run: the project's author wrote them
- Rejected: `allow` as the default (the reason for the feature), a per-user trust store outside the project (CI would not see it), asking in the worker threads (they draw progress lines at the same time)

## Consequences

- A breaking change: projects whose dependencies bring recipes fail in CI until they list them in `"trusted"` or set `"policy": "allow"`
- A cached build from an earlier run is used without asking: only running code is checked
