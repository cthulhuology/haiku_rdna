# Forth → RDNA 3.5

A native SwiftForth assembler, compiler and compute-shader laboratory for
AMD RDNA 3.5 GPUs (verified on Ryzen AI Max+ 395 / Radeon 8060S, gfx1151).
Forth source compiles directly to RDNA machine code, is packaged into ELF and
dispatched through the ROCr/HSA runtime — no C, Python, LLVM, GLSL or HIP
compiler is used on the build or shader path.

## Requirements

- SwiftForth (`sf` on your `PATH`, or set `SF=`)
- Linux with the amdgpu/KFD driver and an RDNA GPU (for dispatch)
- ROCr/HSA runtime at `/opt/amd/lib/libhsa-runtime64.so`
- libdrm
- raylib plus the sibling `ffi.f` / `raylib.f` bindings (for the `haiku-rdna` viewer only)

A GPU is required to *run* kernels, but not to compile source to code.

## Build

```sh
cd ~/forth/rdna35
make            # builds rdna35, rdna-run, haiku-rdna, rdna-list
```

Individual targets: `make rdna35`, `make rdna-run`, `make haiku-rdna`,
`make rdna-list`. `make clean` removes the executables (audit evidence and
images under `build/` are preserved).

## Run

Compile a Forth kernel to an ELF and dispatch it on the GPU:

```sh
make examples                                        # package the sample kernels
./rdna35 --elf examples/gradient.forth build/gradient.co
./rdna-run build/gradient.co 256 build/gradient.u32  # 256 threads -> uint32 output
```

Or use the convenience target, which compiles and runs `ramp.forth`:

```sh
make run
```

Raw machine code (no ELF) instead of a `.co`:

```sh
./rdna35 examples/gradient.forth build/gradient.bin
```

### Haiku shader viewer

The all-Forth haiku backend builds ELF, dispatches through ROCr and presents
with raylib:

```sh
make haiku-rdna
./haiku-rdna ../haiku/salon/minimal.forth     # a single shader
./haiku-rdna salon 1                          # the Salon catalog, 1s per shader
```

Add `--size <w> <h>` for render dimensions, or `--strict` to reject legacy
compatibility substitutions.

### Inspect generated code

```sh
./rdna-list salon/james.forth build/james.annotated.forth --size 800 800
```

## Tests

The production build pulls in no test tooling; these targets are explicit
opt-ins (Python/LLVM/GPU as noted):

```sh
make forth-gpu-test   # Forth-only GPU readback test
make m0-test          # M0 compute foundation (GPU)
make test             # Python CPU/golden/ELF checks
make haiku-test       # native vs GLSL image comparison
```

## Documentation

- [docs/BUILDING.md](docs/BUILDING.md) — build dependencies and cleanup policy
- [docs/ABI.md](docs/ABI.md) — ABI and instruction encodings
- [docs/HAIKU.md](docs/HAIKU.md) — native haiku backend usage and supported words
- [docs/M0_COMPUTE.md](docs/M0_COMPUTE.md) — M0 compute APIs and kernels
- [docs/ROADMAP.md](docs/ROADMAP.md) — incremental roadmap
- [docs/planning.md](docs/planning.md) — full project status, scope and history
