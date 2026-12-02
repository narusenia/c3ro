# ADR-0001: Wrap c3c and keep project.json as the build source of truth

- Status: Accepted
- Date: 2026-12-03

## Context

c3c 0.8.6 already has `init`, `build`, `run`, `test`, `clean` and a library repository (`fetch`, `project fetch`). Its project format (`project.json`) is still evolving in 0.8.x.

## Decision

- c3ro runs c3c for every build step and keeps `project.json` as the source of truth for sources, targets and compiler options
- c3ro adds what c3c lacks: styled output, templates, git and path dependencies, a lock file, recipes, automatic fetching
- Rejected: an own manifest that generates `project.json` (has to track every c3c change); calling `c3c compile` with own source lists (re-implements the project system)
- An own manifest can still grow out of `c3ro.json` (ADR-0002) if c3c's format proves too limiting

## Consequences

- c3ro stays small and follows c3c changes with little work
- Everything c3c can do stays available through `project.json`
- c3ro's output depends on parsing c3c's text output (REQ-CLI-003)
