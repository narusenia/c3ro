# ADR-0011: Cross builds

- Status: Accepted
- Date: 2026-12-03

## Context

c3c compiles C3 for any target with `--target`, but C sources in projects and libraries, the final link, and libraries built by Lua recipes need a C compiler for that target. c3ro's own release needs macOS and Linux binaries for two architectures each (REQ-OPS-004), and c3c is released for macOS arm64 and Linux x86_64 only.

## Decision

- `c3ro build --target <os-arch>` passes `--target` to c3c and writes the output to `<output>/<os-arch>/`, so it never replaces the host build
- The C compiler for a target comes from `"cc": { "<os-arch>": "<command>" }` in c3ro.json; without it, c3ro uses `cc -arch <arch>` between macOS targets and `<arch>-linux-gnu-gcc` between Linux targets. The command goes into a wrapper script `.c3ro/cc/<os-arch>`, passed to c3c as `--cc` with `--linker=cc`, so the target's C runtime is found
- Recipes see the target in `c3ro.target` and the compiler in `c3ro.cc`; their libraries are cached per target
- Only `build` takes `--target`: a cross-built program cannot run on the host
- c3ro's release archives are made by c3ro itself with `--target`
- Rejected: shipping toolchains or sysroots (zig, osxcross); the `cc` setting lets users plug them in

## Consequences

- Cross builds between architectures of the host OS work with the system compiler (Linux needs the `gcc-<arch>-linux-gnu` package); other OSes need a configured compiler such as `zig cc -target ...`
- `.c3ro/deps` links follow the last build's target
