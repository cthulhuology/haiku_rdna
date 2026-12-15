# Production build and repository boundaries

The production programs are SwiftForth sources, compiled by the installed `sf`.

| Program | Builder | Purpose |
| --- | --- | --- |
| `rdna35` | `build.f` | Restricted integer DSL to raw RDNA bytes or, with `--elf`, an AMDHSA ELF object |
| `rdna-run` | `build-run.f` | Load an integer-ABI ELF object, dispatch wave32 work, save uint32 output |
| `haiku-rdna` | `build-haiku.f` | Salon compiler, native ELF/HSA dispatch and raylib presentation |
| `rdna-list` | `build-list.f` | CPU-only annotated shader source, machine code and register mappings |

Run `make` or `make native`. Each builder writes a `.next` executable; Make
atomically installs it. Running processes continue using the previous image
until restarted. Make and ordinary shell utilities orchestrate the build;
compilation, ELF emission and dispatch are Forth. To invoke SwiftForth directly,
run `sf build.f`, `sf build-run.f`, `sf build-haiku.f`, or `sf build-list.f`, then rename the
corresponding `.next` file to its program name.

`make examples` packages the integer examples with `rdna35 --elf`; `make run`
uses `rdna-run`. `make forth-gpu-test` builds/runs a Forth test with 130 launches
and CPU-side result checks. None of these commands requires C, Python or LLVM.
The following verified command disables those optional build variables:

```sh
make clean
make CC=false PYTHON=false all examples run forth-gpu-test
```

## Runtime dependencies

The programs still use installed SwiftForth, the Linux AMD GPU driver and ROCr's
HSA shared runtime. The viewer uses raylib and the sibling Forth FFI/package
bindings. System libdrm is loaded before ROCr to avoid library interposition.
The current HSA library path is installation-specific under `/opt/amd`.
A host C compiler and ROCm C headers are needed only for the optional C oracle.
Direct KFD queue management, window-system replacement and removal of shared
runtime libraries have not been implemented.

This is a native compiler with restricted frontends, not a complete Forth
implementation on the GPU. Existing language, numerical, register and media
limitations still apply; see [Haiku usage](HAIKU.md) and [the roadmap](ROADMAP.md).

## Optional validation and utilities

`tests/oracles/dispatch.c` and `tests/oracles/code_object.py` retain independent
runtime/ELF implementations. `make legacy-oracles` builds the C dispatcher;
`make gpu-test` compares kernels using it. `make test`, `make oracle`,
`make native-cli-test`, the math suites and Salon audits use Python or LLVM as
explicit test tools. GLSL reference programs are image oracles only.
`tools/probe.py` reads KFD topology; `tools/render.py` runs the independent
checker-image experiment. Neither is needed to build or run production programs.

## Cleanup

- `make clean-tests`: remove generated test/oracle executables and known Python
  cache directories.
- `make clean`: additionally remove production executables and temporary `.next`
  images, ready for a fresh build.
- `make clean-results`: explicitly delete `build/`, including historical audit
  JSON/TSV, generated objects, output samples and rendered images.

Normal cleanup deliberately preserves `build/`: it contains evidence referenced
by project documentation. Source, examples, Salon symlinks and editor
swap/recovery files are preserved. The root `.hsa.f.swp` was not removed because
it may contain recoverable edits. No repository history was discarded.

The annotation tool is documented in [SHADER_DEBUGGING.md](SHADER_DEBUGGING.md).
It uses the native Forth decoder and does not load GPU/graphics shared libraries.
