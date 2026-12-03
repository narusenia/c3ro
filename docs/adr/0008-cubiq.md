# ADR-0008: cubiq, an in-repository styling library with a Vite-like look

- Status: Accepted
- Date: 2026-12-03

## Context

c3ro wants modern, attractive terminal output. No such library exists for C3. Four looks were compared: Vite-like minimal, a vertical rail (clack), cargo-like right-aligned verbs, background-color badges (Astro).

## Decision

- Build cubiq in this repository (`cubiq/`, a workspace member since ADR-0013, module `cubiq`), depending only on the standard library and never on c3ro
- v0.1 builds only what c3ro uses: styles and color detection, spinners, multi-line progress, badges and boxes, prompts
- Look: Vite-like minimal (REQ-UI-006); badges only for errors and warnings
- Respect `NO_COLOR`, `FORCE_COLOR` and non-TTY output

## Consequences

- c3ro is the first user, so the API is shaped by real use
- cubiq can be split into its own `.c3l` later (REQ-FUT-003)
