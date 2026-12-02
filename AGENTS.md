# c3ro — agent guide

c3ro is a project and package manager for C3, written in C3 (c3c 0.8.x). It ships cubiq, a terminal styling library grown in the same repository.

## Where things are

- Requirements: `docs/requirements/` (`REQ-{SCOPE}-{SEQ}`; start at `overview.md`)
- Plan: `docs/implementation/roadmap.md`
- Decisions: `docs/adr/`
- Session handoffs: `docs/handoff/` (never at the repository root)
- C3 agent skill and rules: `.agents/skills/c3/`, `.agents/rules/c3.md` (`.claude/` symlinks into `.agents/`; copied from ccu-lsp, keep them in sync by hand until the skill moves to its own repository)
- Source layout (ADR-0010): `src/c3ro/` (CLI), `src/cubiq/` (styling library), `vendor/lua/` (Lua 5.4 C sources)

## Rules

- **Tools and tasks** are managed with mise (`mise.toml`). Run `mise install` once, then `mise run <task>`; add new tools and repeatable commands there, not in ad hoc scripts. `c3c` is pinned there (`github:c3lang/c3c`).
- **C3 code**: read the `c3` skill before writing C3. Do not guess syntax or APIs from C or other languages; check the skill references or `lib/std` of the installed c3c. Verify with `c3c` after writing.
- **cubiq boundary**: code under `src/cubiq/` must not import anything from `src/c3ro/`, so it can be split into its own `.c3l` later.
- **Edit `.agents/`**, not `.claude/`: `.claude/` only holds symlinks.
- **Language**: everything in English (docs, code, comments, commit messages).
- **Commits**: Conventional Commits prefix, one logical unit per commit, one English line.
- **Docs consistency**: when finishing a piece of work, check whether it affects the requirements, ADRs or roadmap under `docs/`, and if it does, ask the user whether to update them.
