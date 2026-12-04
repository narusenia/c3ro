# UI requirements (cubiq)

## REQ-UI-001: cubiq module boundary

| Item | Value |
|------|-------|
| ID | REQ-UI-001 |
| Priority | Must |
| Status | Draft |

### Description

cubiq lives in `cubiq/` (a workspace member, ADR-0013) under the `cubiq` module namespace. It depends only on the C3 standard library and imports nothing from c3ro, so it can become its own `.c3l` later (ADR-0008). Only the parts c3ro uses are built in v0.1.

### Acceptance criteria

- [x] `cubiq/` compiles on its own with its tests
- [x] No `import c3ro` in `cubiq/` (checked in CI)

### Dependencies

- None

## REQ-UI-002: Colors, styles and terminal detection

| Item | Value |
|------|-------|
| ID | REQ-UI-002 |
| Priority | Must |
| Status | Draft |

### Description

Styles: bold, dim, italic, underline, inverse; foreground and background colors. Color depth is chosen per stream (stdout and stderr separately): truecolor, 256, 16 or none, from `COLORTERM`, `TERM`, `NO_COLOR` and `FORCE_COLOR`, and whether the stream is a TTY. Without a TTY (pipes, CI) there are no escape sequences and no animation. Terminal width is read once per render.

### Acceptance criteria

- [x] `NO_COLOR=1` removes every escape sequence
- [x] Piped output has no escape sequences unless `FORCE_COLOR` is set
- [x] A truecolor color is reduced to the nearest 256 or 16 color

### Dependencies

- None

## REQ-UI-003: Spinners and multi-line progress

| Item | Value |
|------|-------|
| ID | REQ-UI-003 |
| Priority | Must |
| Status | Draft |

### Description

- Spinner: one line with a message; on completion it is replaced by `✓` or `✗` and a final message
- Multi-line progress: one line per task (parallel fetches, recipes), redrawn in place; a running recipe command's latest output line is shown dim after its task. Dependencies requested side by side are fetched at once (at most 8, never two for the same location); the final lines come in request order
- Without a TTY each task prints one line when it ends, no redraw

### Acceptance criteria

- [x] Final output in a TTY equals the non-TTY output apart from escape sequences
- [x] Output from other code during a spinner does not corrupt the screen

### Dependencies

- REQ-UI-002

## REQ-UI-004: Badges and boxes

| Item | Value |
|------|-------|
| ID | REQ-UI-004 |
| Priority | Must |
| Status | Draft |

### Description

- Badge: a short label with a background color (` ERROR `, ` WARN `)
- Box: a framed block with an optional title, wrapped to the terminal width (used after `c3ro new` and for notices)
- Source excerpt: line numbers, a gutter and a caret underline (REQ-CLI-003)

### Acceptance criteria

- [x] Wide characters (CJK) are measured as two columns
- [x] Without color, a badge falls back to `[ERROR]`

### Dependencies

- REQ-UI-002

## REQ-UI-005: Prompts

| Item | Value |
|------|-------|
| ID | REQ-UI-005 |
| Priority | Must |
| Status | Draft |

### Description

`select`, `confirm` and `text` prompts in raw terminal mode (POSIX `termios`). Arrow keys and `j`/`k` in `select`; Ctrl-C, Ctrl-D and Esc cancel and restore the terminal (`c3ro` then exits with 130); Esc alone cancels at once on macOS and Linux, while on Windows the next key is read first. Without a TTY a prompt fails with a clear error instead of waiting. A prompt ends as one line: `✓  question · answer`.

### Acceptance criteria

- [x] The terminal mode is restored after normal exit, Ctrl-C and errors
- [x] Each prompt works in the `c3ro new` flow

### Dependencies

- REQ-UI-002, REQ-OPS-002

## REQ-UI-006: Visual style

| Item | Value |
|------|-------|
| ID | REQ-UI-006 |
| Priority | Must |
| Status | Draft |

### Description

Minimal, in the style of Vite: a bold product name and version header, `➜` for steps, `✓` / `✗` for results, secondary information dimmed, two-space left margin, no frames in normal output.

```text
  C3RO v0.1.0  build • debug

  ➜  Resolving   4 deps
  ✓  raylib      6.0.0  cached
  ✓  zlib        51b7f2a  recipe 1.8s
  ✓  mylib       v0.3.0
  ➜  Compiling   hello (O0)

  ready in 2.41s
  ➜  output: build/hello
```

Colors: product name, `➜` and `✓` green; `✗` and errors red; paths cyan; secondary text dim.

### Acceptance criteria

- [x] Snapshot tests of `build`, `add`, `new` and an error in both color and `NO_COLOR` modes (REQ-OPS-003; `test/snapshots/`, refreshed with `UPDATE_SNAPSHOTS=1`)

### Dependencies

- REQ-UI-002 to REQ-UI-004
