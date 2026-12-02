# ADR-0007: Write dependency keys into project.json by partial text edit

- Status: Accepted
- Date: 2026-12-03

## Context

c3c and editors (ccu-lsp) find libraries through `dependency-search-paths` and `dependencies` in `project.json`. Passing `--libdir` / `--lib` on the command line would leave plain `c3c build` and editors without dependencies. `project.json` allows comments and trailing commas, which a parse-and-rewrite would lose.

## Decision

- c3ro writes `dependency-search-paths` (adds `.c3ro/deps`) and `dependencies` (resolved names)
- Only the text of those two values is replaced; the rest of the file stays byte-identical
- Rejected: command-line flags only (breaks editors and plain c3c)

## Consequences

- `c3c build` and ccu-lsp work after `c3ro fetch`
- c3ro needs a small JSON scanner that keeps byte offsets
- `dependencies` in `project.json` is owned by c3ro; manual edits there are overwritten
