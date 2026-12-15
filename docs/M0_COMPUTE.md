# M0 native compute foundation

Implemented and tested on 2026-12-15 with SwiftForth, gfx1151, wave32. KFD reports
`gfx_target_version=110501`, `wave_front_size=32`, device ID 5510 (0x1586).
This implements the core buffer/ABI, indexing/flow and add/scale work from
[the reviewed M0 plan](GGUF_M0.md). The GGUF parser handoff remains separate.

## Build and inspect

```sh
cd ~/forth/rdna35
make m0-test                    # Forth-only host/compiler/GPU tests
make m0-examples                # Forth emits .bin, .co and decoded .s files
make m0-oracle                  # optional Python + LLVM verification
```

`build/m0-add.s` and `build/m0-scale.s` describe the register ledger and list
all emitted instructions, including input loads inside the EXEC mask and real
backward branches. Adjacent `.bin` and `.co` files contain raw code and native
ELF. Neither emission nor GPU execution invokes LLVM, HIP or GLSL compilers.

## Module boundaries

| File | Responsibility |
| --- | --- |
| `rdna_scalar.f` | Checked SGPR MOV/literal/ADD/SUB/shift/unsigned CMP, parameterized EXEC save/restore, full-width low/high u32 multiply and unsigned index predicate |
| `rdna_flow.f` | Compilation-local labels, forward/backward fixups, SCC/EXEC branches, signed DWORD displacement checks |
| `hsa.f` | Serial context, owned/registered buffers, checked retained views/bindings, argument allocation, kernel load and physical dispatch |
| `elf.f` | Checked kernarg size/VGPR allocation; opt-in workgroup Y system SGPR, legacy descriptor defaults |
| `rdna_compute.f` | ABI v1 and simple direct-emission FP32 add/scale probes, layout/span/alias checks and grid-stride loop |
| `rdna_disasm.f` | Shared native decoder, extended for every new emitted instruction |

The probe layer is deliberately small. `rdna_tensor.f` remains M1/M2: typed
tensor operations, conversion, reductions, quantization and matrix operations.
The encoders, flow helpers and runtime are independent of Salon, GGUF and llama.cpp.

## Runtime contract

`gpu-context-open ( kernarg-bytes -- )` opens the existing ROCr-backed serial
queue with an independent 8..65536-byte, at least 16-byte-aligned argument area.
`gpu-argument-bytes` reports its allocation size; `gpu-arguments` borrows its
address. The current loader accepts this project's fixed-layout gfx1151 ELF,
requires the declared kernargs to fit, and rejects unsupported system IDs,
wave configuration and nonzero LDS/private memory. It is not an arbitrary ELF
validator. Retain the default `experiment.kd` symbol.

| Word | Stack/use |
| --- | --- |
| `gpu-buffer` | `( bytes -- handle )`, owned host-visible ROCr allocation |
| `gpu-lock` | `( host bytes -- handle )`, borrowed existing span, returned GPU alias retained separately |
| `gpu-view` | `( parent offset bytes -- handle )`, checked subrange retaining its parent; nesting allowed |
| `gpu-host` / `gpu-address` | `( handle -- address bytes )`, CPU / GPU view respectively |
| `gpu-bind` | `( handle kernarg-offset -- )`, checked aligned pointer slot and retained binding |
| `gpu-unbind` | `( kernarg-offset -- )`, clear slot and release binding |
| `gpu-free` | `( handle -- )`, refuses bound handles or parents with live views |
| `gpu-dispatch` | `( physical-x physical-y -- )`, synchronous; X multiple 32, zero dimension no-op |
| `gpu-close` | Release views before owners, unlock original host pointers, free owned resources |

There are 32 live buffer/view records per context. Monotonically increasing
handles reject stale references even after a slot/context is reused. Rebinding a
slot releases its previous binding. Overlapping host registrations are rejected;
register the owning span once and derive views. A borrowed mapping must stay
mapped until its handle is released or the context is closed. Registered spans declare GPU read-only access, inherited by views; owned
buffers declare read/write. `gpu-access` reports these bits, and `compute-run`
rejects a registered span used as output. Raw dispatch/argument writes do not
infer access intent. Mapping lifetime remains the caller's responsibility:
the runtime cannot prevent an external `munmap`. Registered memory uses ROCr's coarse-grained contract:
CPU access occurs between synchronous launches, never while GPU work is pending.
Raw pointers written directly into arguments bypass handle lifetime checks.

The original `gpu-open`, `gpu-output`, `gpu-arguments`, `gpu-kernel`, `gpu-launch`
and `gpu-close` calls remain available. `gpu-open` presets 96-byte arguments and
one output; its original item-count multiple-of-32 rule still applies. The new
compute layer keeps logical bounds separate from physical geometry. Packet
publication retains SYSTEM fences, one atomic aligned header/setup store and
completion acquire. A timeout still prevents teardown of potentially live memory.
On a partial open/load failure call `gpu-close`; a timeout requires process exit.

## Compute ABI v1

The version is the host module's `compute-abi-version=1`, not a field in the ELF
or an automatic type tag. Only pair these arguments with a matching kernel.
The descriptor declares 128 bytes, independently of Haiku's 96-byte layout.

| Byte offset | Field |
| --- | --- |
| 0 / 8 / 16 | A / B / output GPU pointers, u64 |
| 24 / 32 / 40 | A / B / output view capacities, u64, host metadata |
| 48 / 52 | Logical columns / rows, u32 |
| 56 / 60 | Logical element count / uniform loop trips, u32 |
| 64 / 68 / 72 | A / B / output row pitches in bytes, u32 |
| 76 / 80 / 84 | A / B / output element strides in bytes, u32 |
| 88 / 92 | Scale FP32 / reserved flags (zero) |
| 96 | Physical-X grid stride, u32; set by `compute-run` |
| 100..127 | Reserved, zero |

`compute-code ( kind -- elf-address elf-size )` emits add (0) or scale (1).
`compute-buffers ( a b output -- )` retains pointer bindings and capacities.
`compute-layout ( cols rows a-row b-row out-row a-step b-step out-step -- )`
sets dimensions/byte strides. `compute-scale! ( F: alpha -- )` stores FP32 alpha.
`compute-run ( physical-x physical-y trips -- )` checks coverage, layouts,
capacities, u32 address/index overflow and aliases, then dispatches. N=0 or
trips=0 is a host no-op; rows must be positive. Both probes currently bind/check
all three buffers, including unused B in scale. Reserved fields start zero.

Pointers stay 64-bit; each view's maximum device byte offset is u32. Host checks
reject wrapping offsets, index wrap, undersized or misaligned views, overlapping
rows and partial input/output overlap. Exact in-place elementwise aliases require
the same row/element strides. Positive strides must be multiples of four, with
element stride at least four. A per-tensor base may address a tensor inside a
mapping larger than 4 GiB; this does not enable 64-bit per-element offsets.

Workgroups are 32x1x1. Enabling Y changes descriptor RSRC2 from 0x84 to 0x184 and
adds incoming s3, verified against LLVM's kernel descriptor. The AQL setup is 2
for these kernels even when Y=1. s2/s3 are preserved before loading pointers.
The compute kernel uses s0..s27 and v0..v9, with a 16-VGPR allocation. Every loop
iteration intersects EXEC with unsigned `row<rows` and `column<columns` before
any data loads/stores, restores EXEC, advances by physical X and branches on a
uniform counter. Extra loop trips and padded rows are safe inactive iterations.

Example inside a SwiftForth definition, after loading the modules above:

```forth
: add-33
   128 gpu-context-open
   132 gpu-buffer 132 gpu-buffer 132 gpu-buffer {: a b output :}
   a gpu-host drop 33 0 do i s>f dup i 4 * + sf! loop drop
   b gpu-host drop 33 0 do 1e0 dup i 4 * + sf! loop drop
   a b output compute-buffers
   33 1 132 132 132 4 4 4 compute-layout
   0 compute-code gpu-kernel
   64 1 1 compute-run
   output gpu-host drop 33 0 do dup i 4 * + sf@ f. loop drop
   gpu-close ;
```

The buffers hold exactly 33 values; the padded wave must mask input reads too.
For a smaller grid covering a larger row, use e.g. X=32 and ceiling(columns/32)
trips; the loop is emitted once rather than unrolled on the host.

## Recorded verification

- `make m0-test`: 130 native 2-D three-buffer additions across queue wrap,
  rebinding, nested views, stale handles, bound/parent release rejection,
  argument/view/grid errors and repeated cleanup.
- Registration: three allocated-host lock/read/unlock cycles; also a 4096-byte
  **read-only file mmap**, offset view, GPU input loads, CPU comparison, unlock
  before unmap. This succeeds on this gfx1151/ROCr installation. It is not a
  claim about pinning an entire multi-gigabyte model or its performance.
- 62 add/scale shape/loop cases: N=0,1,2,31,32,33,63,64,65,257,4097; trips
  0,1,2,17 and 129 where appropriate; native 2-D 1x1,31x3,33x5,65x7,257x3;
  unequal row pitches, non-unit element strides, offset views, padded rows,
  output/padding canaries and deterministic exactly representable FP32 results.
- Additional cases: exact in-place add/scale, real device zero-trip branch,
  insufficient coverage, overflow, short views, invalid strides, partial aliases,
  mismatched in-place strides, registered read-only outputs; GPU low/high multiplies beyond 24 bits and near
  u32 limits; taken/untaken EXEC branches with zero/one/all active lanes;
  malformed/unresolved/duplicate labels and unsupported encodings.
- `make m0-oracle`: 138 matrix/kernel instructions, forward/backward fixups and
  decoded complete kernels match LLVM, including masks surrounding input loads.
  Y/kernarg/wave descriptor fields match LLVM. Code dumps are produced in Forth.
- Legacy regressions: native default build, compiler/ELF golden tests, listing
  tests (11 shaders/916 instructions +166 edge encodings), language tests,
  integer CLI (8 GPU runs), HSA (130x4096), all 40 Haiku images (<=1/255).

FP32 acceptance here uses finite integers with exactly representable results;
this is not a NaN/Inf/denormal or general numerical tolerance policy. No LDS,
barriers, multi-wave groups, reductions, F16/BF16 conversion, quantized math,
concurrent contexts/dispatches, scratch/spills, general ELF metadata, direct KFD,
GGUF parser validation or model execution is implemented by this milestone.

Next: a validated GGUF span -> tiny staged/registered FP32 input handoff, then
M1 typed I/O/conversion and tensor primitives in `rdna_tensor.f`. Reuse SwiftForth's
existing mmap; do not add another mapping subsystem.
