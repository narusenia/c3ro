# ADR-0014: Windows support

- Status: Accepted
- Date: 2026-12-04

## Context

ADR-0010 kept OS-dependent code in a few places so Windows could follow. A probe on GitHub's windows-latest runner showed that mise installs c3c 0.8.6 for Windows, that c3c compiles C sources (including the vendored Lua) with MSVC's `cl.exe`, and that c3ro then stopped only at cubiq's termios code. Windows differs in links (symlinks need developer mode), the terminal (console API), shell scripts, path separators and the cache location.

## Decision

- Windows x64 only; arm64 waits for an official c3c build
- `.c3ro/deps`: try a symlink, then a junction (directories) or a hard link (files), then a copy, so c3ro works without developer mode
- cubiq gets a Windows raw mode through `SetConsoleMode` with virtual terminal input, so key sequences match Unix and the prompts stay one implementation; colors enable virtual terminal processing
- Paths stay `/`-separated inside c3ro; paths from Windows are converted where they enter (current directory, environment)
- The cache is `%LOCALAPPDATA%\c3ro`; the cross-build compiler wrapper is a `.cmd` file and Windows has no default cross compiler
- Lua is built with `LUA_USE_POSIX` everywhere but Windows, by a guarded define in the vendored `luaconf.h` (Lua picks `LUA_USE_WINDOWS` by itself)
- Tests run in Git Bash on windows-latest, without the pseudo-terminal tests; the raylib example and the release get a Windows job; the release ships a zip built on Windows by c3ro itself
- Rejected: requiring developer mode, a separate prompt implementation, cross-building the Windows release from Linux (MSVC libraries are not available there)

## Consequences

- Projects with C sources need the Visual Studio Build Tools on Windows, as c3c does
- Copies in `.c3ro/deps` (the last fallback) go stale until the next `fetch` or build, which relinks them
- The Windows prompts are covered by hand, not by CI
