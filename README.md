# Forth -> RDNA 3.5

Initial native SwiftForth assembler/compiler and compute shader laboratory for
Ryzen AI Max+ 395 / Radeon 8060S. Hardware verification on 2026-12-14:
**gfx1151**, PCI `1002:1586`, KFD target version `110501`, 40 CUs, wave32.
The target comes from KFD topology and ROCr agent enumeration, not a CPU-name guess.

For the **all-SwiftForth haiku backend**, use `make haiku-rdna` and run
`./haiku-rdna ../haiku/salon/minimal.forth`. It constructs ELF, dispatches through
ROCr and presents through the existing raylib bindings entirely in Forth.
The linked Salon directory supports `./haiku-rdna salon 1` (one second per
shader), catalog ordering and Haiku keyboard controls. Compatibility is the
viewer default; use `--strict` to reject legacy substitutions. The original
fixed window sizes are restored, with independent offscreen rendering scaled to
fit. `--size width height` controls render dimensions; samples default to 256x256.
See [native haiku usage, supported words and validation](docs/HAIKU.md).
The [2026-12-14 change note](docs/CHANGE_NOTES.md) records the resolution,
window-scaling and `james.forth` fixes, with validation and remaining differences.

The **M0 compute foundation** now provides independent/registered input buffers,
checked views, a 128-byte compute ABI, native 2-D grids, masked FP32 add/scale and
real grid-stride loops. Run `make m0-test` and `make m0-examples`; see
[APIs, ABI, generated kernels and limitations](docs/M0_COMPUTE.md). The read-only
file-mapping registration probe works on this system. GGUF validation/handoff
and M1/M2 `rdna_tensor.f` remain separate follow-on work.

## Build and try

The default build produces **rdna35**, **rdna-run**, **haiku-rdna** and **rdna-list** from
SwiftForth source. No C compiler, Python, LLVM, GLSL compiler or HIP compiler is
called by the production build or shader compilation path. Make and the shell
only orchestrate SwiftForth and atomic executable replacement.

Existing binary dependencies remain: SwiftForth, Linux amdgpu/KFD, the installed
ROCr/HSA shared runtime, system libdrm, and raylib for the viewer. The viewer
also uses the sibling `ffi.f`, `raylib.f` and `curl.f/pkg.f` bindings/bootstrap.
The HSA shared-library path is currently `/opt/amd/lib/libhsa-runtime64.so`.
Direct KFD dispatch and elimination of those shared runtimes are future work.

```sh
cd ~/forth/rdna35
make clean                   # executables/caches only; audit results retained
make                         # SwiftForth builds all three production programs
make examples                # native Forth ELF packaging
make run                     # Forth compiler + ELF writer + HSA runner
make forth-gpu-test           # Forth-only 130-launch readback test
./haiku-rdna salon 1
```

The integer-kernel path is now:

```text
source.forth -> rdna35 --elf -> kernel.co -> rdna-run -> output.u32
```

```sh
./rdna35 examples/gradient.forth build/gradient.bin  # raw machine code
./rdna35 --elf examples/gradient.forth build/gradient.co
./rdna-run build/gradient.co 256 build/gradient.u32
```

`rdna-run` implements the existing experimental uint32 output ABI, not the
Haiku RGBA/state ABI. Use `haiku-rdna` for Salon sources.

Independent C/Python reference implementations are retained under
`tests/oracles/`. Python/LLVM/GLSL test targets are explicit opt-ins:

```sh
make test                    # Python CPU/golden/ELF checks
make oracle                  # independent LLVM instruction checks
make native-cli-test         # Python/CPU checks of Forth CLI and actual GPU
make gpu-test                # original independent C dispatcher comparison
make haiku-test              # native vs GLSL image comparisons
```

`make clean-tests` removes generated oracle/test executables and Python caches.
`make clean` also removes production executables. Both preserve `build/`, which
contains recorded audit evidence and images. `make clean-results` explicitly
deletes that directory; editor swap/recovery files are never cleaned.
See [build dependencies and cleanup policy](docs/BUILDING.md).

For CPU-only shader debugging, generate a source/assembly listing with stack and
register mappings:

```sh
./rdna-list salon/james.forth build/james.annotated.forth --size 800 800
```

See [annotated shader usage and limits](docs/SHADER_DEBUGGING.md).

Use a fresh process per compilation. A failed compile exits nonzero and does not
write a new binary. An existing output file is not removed on failure; shell
pipelines should stop on errors. GPU dispatch has a ten-second completion
deadline. Device access is required for dispatch, not for generating code.

## Kernel language

Each invocation leaves **exactly one 32-bit value**, which the compiler stores to
`output[gid]`. The harness chooses one-dimensional groups of exactly 32 threads.
Count must be a positive multiple of 32, at most 268435456; no tail masking.

| Words | Meaning |
|---|---|
| `gid`, `lid` | Global ID, local ID (0..31) |
| `dup drop swap over` | Compile-time stack manipulation, no GPU stack |
| `+ -` | uint32 wraparound arithmetic |
| `and or xor` | Bitwise operations |
| `lshift rshift` | `(value count -- value')`, logical, count modulo 32 |
| `u24*` | Product of low unsigned 24 bits of both operands, low 32 result bits |
| `u>f` | uint32 to float32 |
| `f+ f- f*` | float32 arithmetic on raw float bit patterns |
| decimal / `$hex` | Signed decimal or hex 32-bit bit pattern; no floating literal parser |
| `\` / `( ... )` | Line / parenthesized comments, at token boundaries |

Numbers range from -2147483648 through 4294967295. For example `$3f800000`
represents float32 1.0, and `$3b800000` represents 1/256. Types are explicit in
word names but are not tracked or checked by the compiler. Integer `+` on float
bits adds integers. Float modes currently follow the fixed descriptor defaults;
full IEEE edge-case behavior has not been validated.

Examples:

```forth
42                                \ constant output
 gid 42 +                         \ uint32 ramp
 gid dup +                        \ double the index (dup emits no move)
 gid u>f $3b800000 f*              \ float ramp for a 256-element launch
 gid 4 rshift gid 12 rshift xor 1 and 255 u24*  \ 256-wide checker image
```

The parser recognizes only a whitelist of kernel words and literals; it never
executes source with the host interpreter. Unknown words, underflow, leftover
values, source/code overflow, and register exhaustion fail compilation.
Source size is at most 64 KiB. No branches, loops, user definitions, return stack,
loads from arbitrary buffers, atomics, LDS, textures, trigonometry, barriers,
spilling, or graphics-stage linkage yet. The integer compiler does not accept haiku float semantics. The separate native
haiku backend runs a documented subset of existing Salon programs.

## Implementation and reuse

`rdna35.f` follows `../asm/x86_64.f`: a package with explicit byte/DWORD emitters
and operand encoders. Like `../haiku/haiku.f`, shader values live in a compile-time
model stack. Stack entries alias VGPRs; a small liveness scan reuses registers
that are absent from the model stack. There is no GPU stack traffic. Unlike the
haiku compiler, source is tokenized through a whitelist rather than host
`EVALUATE`, and bad words fail rather than becoming zero.

The assembler API includes `reset-code`, `code@`, `d,`, `vop1,`, `vop2,`,
`v-mov,`, `v-literal,`, and the load/wait/store/end helpers. `vop2,` takes
`(destination src0 vsrc1 opcode)`; encode a vector src0 as `256+VGPR`. The
literal source code 255 must be followed by a literal DWORD. These are raw
instruction-building tools; callers are responsible for legal opcode-specific
operands. See `tests/test.py` for executable assembler examples.

See [ABI and encodings](docs/ABI.md), [test results](docs/TESTING.md), and
[incremental roadmap](docs/ROADMAP.md).

## Current focus: GGUF tensor-kernel foundation

The reviewed [GGUF M0 plan](docs/GGUF_M0.md) compares `../gguf/plan.md` with the
current assembler, descriptor writer and HSA runtime. Core M0 adds multi-buffer
binding, safe 1-D/2-D dispatch, integer indexing and real loops, then proves
add/scale against Forth CPU references. Reductions, conversions and quantized
inference follow separate gates; none is claimed implemented by the plan.

## Salon corpus gap audit

The 2,499 source files now serve as a repeatable compiler and rendering audit.
See [the measured gaps and implementation priorities](docs/SALON_AUDIT.md).
Run `make salon-audit` for actual SwiftForth compilation of every source, or
`make salon-audit-render` to compare every compilation success against the
existing haiku GLSL backend at two times. Results include per-shader JSON/TSV,
missing-word counts, compiler failures, and pixel mismatch evidence under
`build/salon-audit/`. This is test tooling; it adds no production dependency.

## Reusable compiler libraries

The proof-of-concept haiku language is separated from `rdna_asm.f`,
`rdna_math.f`, `rdna_stack.f` and `shader_source.f`. Other projects can use the
register-level math and instruction emitters without loading a language frontend
or GPU runtime. `rdna_kernel.f` holds the optional experimental output ABI.
The existing GLSL backend now uses a standalone `../haiku/glsl_emit.f` include.
See [module APIs and reuse examples](docs/REUSABLE_BACKENDS.md).

The first math slice adds native float comparisons, boolean logic, floor-based
`mod` and corrects Salon's abs-before-sqrt convention. Run `make math-test` or
`make math-gpu-test` for the standalone library tests. Corpus compilation coverage
was 316/2499 after that slice. The next slice adds `exp log tan atan2 pow **`
to native Haiku, plus independent exp2/log2/atan helpers. Compilation coverage is
now **397/2499**, with 81 newly compiling shaders and no regressions relative to
the first math slice. Run `make transcendental-test` for numeric GPU/LLVM checks.
Try `./haiku-rdna examples/haiku/polar.forth` or
`./haiku-rdna examples/haiku/exponential.forth`. Precision/domain limits are in
the reusable backend documentation. All 397 shaders ran at both audit times;
322 match GLSL within one channel level at both times, retaining all 274 earlier
matches. See `build/salon-transcendental/report.md` for remaining differences.


The trig/Forth slice now compiles **1,770/2,499** Salon sources, with **1,373**
newly compiling and no compile regressions. It adds reusable inline definitions,
return-stack liveness, `rot -rot ceil`, and fused radian reduction. The trig-only
image audit improved 322 to 339 matching shaders, while recording six image
regressions. See [scope and validation](docs/TRIG_FORTH.md); compile coverage is
reported separately from rendering compatibility.


The complex-math slice adds native `z+ z*` and reusable register-level pair
emitters in `rdna_complex.f`. **2,098/2,499** Salon sources now compile, up 328
with zero compile regressions. Try `./haiku-rdna examples/haiku/complex.forth`
and run `make complex-test`. See [complex APIs and validation](docs/COMPLEX.md).


The control/state/input slice now compiles **2,314/2,499 in strict mode**, or
**all 2,499 with explicit `--compat`**. It adds `if else then`, private `@ !`
memory, stateful deterministic `random`, live mouse/buttons/delta-time, and the
existing media stubs. Compatibility substitutions and numerical image differences
are recorded separately. See [APIs, extended ABI and validation](docs/CONTROL_STATE.md),
run `make features-test`, or try `examples/haiku/state-branches.forth`.
