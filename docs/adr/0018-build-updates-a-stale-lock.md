# ADR-0018: Builds update a stale lock file

- Status: Accepted
- Date: 2026-12-04

## Context

`build`, `run`, `test` and `package` used `c3ro.lock` as is and stopped when it did not match `c3ro.json`, asking for `c3ro fetch`. Editing `c3ro.json` by hand (moving members, changing a request, editing a recipe) then always took a second command.

## Decision

- `build`, `run`, `test` and `package` bring `c3ro.lock` up to date when it does not match `c3ro.json` or a recipe, as `fetch` does, and print `Updated c3ro.lock`. A matching lock file is used as is, without network
- Another c3c version alone does not rewrite the lock file during these commands; `fetch`, `add`, `remove` and `update` still record it
- `--locked` keeps the old behaviour: the command fails on a lock file that does not match (for CI and releases)

## Consequences

- Hand edits of `c3ro.json` work with one command, like cargo
- A build may now change `c3ro.lock` and reach the network for a new or changed dependency; CI that must not do so passes `--locked`
