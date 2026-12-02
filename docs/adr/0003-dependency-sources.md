# ADR-0003: Dependency sources: registry, git and path

- Status: Accepted
- Date: 2026-12-03

## Context

No package manager for C3 exists (c3pm is a C++ tool). c3c 0.8.6 has a library registry served from GitHub with sha256 checks. Many C3 libraries live only in git repositories. Nix was considered as a backend.

## Decision

- Three sources: the c3c registry (c3ro runs `c3c fetch`), git (c3ro runs the `git` command), path
- Rejected: Nix as a dependency source (heavy, few C3 libraries are packaged); Nix and mise remain the way to provide c3c and C libraries
- Rejected: libgit2 (large dependency for what the `git` command already does)

## Consequences

- c3ro needs `git` on `PATH` for git dependencies
- The registry protocol is not re-implemented; c3ro follows `c3c fetch`
