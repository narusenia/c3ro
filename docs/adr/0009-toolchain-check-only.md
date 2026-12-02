# ADR-0009: Check the c3c version, do not install it

- Status: Accepted
- Date: 2026-12-03

## Context

Builds depend on the c3c version. Tools like rustup install compilers; mise and Nix already provide c3c.

## Decision

- `c3ro.json` may name a c3c version; c3ro warns on mismatch (`--strict`: error) and records the version in the lock file
- c3ro does not install c3c; installing is planned (REQ-FUT-003)
- `c3ro new` writes `mise.toml` only with `--mise`

## Consequences

- Users choose how to install c3c
- Version drift is visible but not prevented by default
