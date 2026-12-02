# ADR-0002: Own settings in a separate c3ro.json

- Status: Accepted
- Date: 2026-12-03

## Context

c3c does not know git dependencies, path dependencies or recipes. These settings need a home.

## Decision

- A separate `c3ro.json` next to `project.json`
- JSON, because the C3 standard library has a parser
- Rejected: extra keys inside `project.json` (whether c3c accepts unknown keys may change between versions); TOML (needs an own parser; can be revisited)

## Consequences

- Two files per project; c3ro writes only two keys of `project.json` (ADR-0007)
- `c3ro.json` keys are fully under c3ro's control and can be validated strictly
