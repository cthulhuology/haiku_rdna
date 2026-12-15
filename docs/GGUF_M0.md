# GGUF backend review and M0 implementation plan

Reviewed 2026-12-15 against `~/forth/gguf/plan.md`, the current SwiftForth sources
in both projects, the supplied RDNA 3.5 ISA, installed HSA headers, and local
`~/Code/llama.cpp`. This is a reviewed implementation plan; the extensions below
are not implemented by this document.

## Implementation status — 2026-12-15

The core runtime/flow/index/add-scale path is now implemented and tested.
See [M0_COMPUTE.md](M0_COMPUTE.md) for the actual APIs, ABI v1 (offset 96 is the
grid stride), register contracts, tests and limitations. The design below is
retained as the reviewed plan, not a claim that every proposed API or gate was
implemented verbatim. `rdna_compute.f` contains only M0 direct-emission probes;
`rdna_tensor.f` remains M1/M2. Read-only file mmap registration now has a passing
hardware probe; validated GGUF-to-GPU handoff is still outstanding.

## Scope and target

Follow Claude's M0: establish a reusable tensor-kernel ABI, multiple buffers,
bounded indexing, real loops and safe dispatch. Finish with vector add, scale
and a looped kernel compared against Forth CPU references. Do not fold GEMV,
softmax, normalization, quantization, model execution or training into M0.
Those depend on this foundation and have their own acceptance gates below.

KFD topology still reports target version 110501 (`gfx1151`) and wave32 on the
Radeon 8060S. Initial kernels use one 32-lane wave per workgroup, serial dispatch,
FP32 arithmetic, no scratch and no LDS. Retain ROCr for allocation/loading/queues
and Forth for host orchestration, machine-code generation and ELF packaging.
LLVM remains an encoding/descriptor/disassembly oracle, never a production
compiler. Existing Haiku/integer ABIs must keep working.

The GGUF reader's `make test` passed on the current checkout: known single/empty
fixtures and three type-size checks. This is not malformed-file coverage or a
new verification of every model claim in Claude's plan. Model shapes, tokenizer,
RoPE details, adapter layout and pooling must be checked again when their
respective inference milestones begin.

## Review of the six gaps

| Gap in Claude's plan | Current evidence | Disposition |
| --- | --- | --- |
| 1. Multiple buffers / kernargs | `hsa.f` owns one output, a fixed 96-byte argument allocation, one kernel and one queue. Raw 64-bit pointer loads already exist. | M0: separate buffer ownership, kernel arguments and dispatch. Merely enlarging the argument block does not solve binding or lifetime. Three pointers and scalars could already fit in 96 bytes; the missing part is a general host/kernel contract. |
| 2. Arbitrary grids / tails | `gpu-open` requires a multiple of 32; `gpu-launch` writes 32x1x1 workgroups and a 1-D grid. Haiku rounds allocations up and computes padded pixels. | M0: distinguish logical bounds from physical dispatch, mask input loads as well as stores, and support native 2-D dispatch after 1-D. Padding output is not general tensor bounds handling. |
| 3. Loops / SALU | Current structured control emits both expression arms and selects values. It does not change the program counter. | M0: SALU, labels/fixups, forward/backward branches and uniform counted loops. Do not substitute the Haiku branch reconciler for a loop implementation. |
| 4. Integer multiply / conversions | `u24*` exists, but full-width low/high multiply helpers do not. `vop1,` can encode conversion instructions, but no tested F16/BF16 API exists. | Full-width index multiply and unsigned comparisons in M0; F16/BF16 conversion in M1. Integer indices must never go through the shader's approximate float coordinate path. |
| 5. Reductions / cross-lane / LDS | No reusable lane-exchange, DS-memory/barrier or reduction kernels. `elf.f` and dispatch declare zero LDS. | After M0: one-wave reductions first; explicit LDS plus multi-wave workgroups later. A semantic dot product can begin with FMA plus reduction; a packed hardware dot opcode is not required for Q8-weight x FP32-activation GEMV. |
| 6. Q8_0 dequantization | Parser traits correctly identify 32 elements / 34 bytes. GPU byte/halfword loads, signed conversion and dequant kernels are absent. | M1 after conversions and typed I/O. Keep Q8_0 separate from other GGML formats; parsing a type does not implement its arithmetic. |

### Additional integration gaps

1. **Descriptor generation is part of the work.** `elf.f` currently hardcodes
   resource/control fields, enables only workgroup ID X and uses zero
   group/private memory. AQL setup alone does not enable incoming Y IDs. Derive
   the descriptor and packet from one kernel configuration. LDS later requires
   descriptor and packet changes together. See the official
   [AMDGPU kernel descriptor and execution ABI](https://llvm.org/docs/AMDGPUUsage.html#kernel-descriptor).
2. **The fixed EXEC-save register is not a tensor ABI.** `save-write-exec,`
   reserves s6, which could overlap an input-pointer pair or loop counter.
   Parameterize mask save/restore and document an SGPR/VGPR allocation ledger;
   keep the existing s6 wrapper for Haiku compatibility.
3. **CPU pointer and GPU address are distinct values.** The installed
   `hsa_amd_memory_lock` API returns `agent_ptr`, which may differ from the host
   address, and documents coarse-grained access. Its agent list grants access
   for that registration. `hsa_amd_agents_allow_access` is documented for
   runtime memory-pool allocations; do not mechanically call it on a locked
   file pointer as a second registration step.
4. **GPU input needs validated tensor spans.** The parser currently advances
   unchecked cursors, accepts unchecked tensor rank/counts and does not validate
   tensor spans against the mapping. `type-nbytes` multiplies/divides total
   elements without rejecting removed types, zero block size, overflow or
   invalid row block divisibility. Add bounded parsing and a validated tensor
   view before GPU handoff; do not rely on post-parse checks after an invalid
   rank could already overwrite a tensor record.

## Architecture and compatibility

Keep four layers separate:

- `rdna_asm.f` / a small new `rdna_scalar.f`: checked encoders only.
- `rdna_flow.f`: code labels and branch fixups; no model/tokenizer policy.
- `rdna_tensor.f`: optional tensor ABI, input registers, index/tail helpers and
  direct-emission kernel builders. Do not add tensor semantics to the Salon DSL.
- `hsa.f` plus an optional buffer module: runtime context, registered/owned
  buffers, kernel arguments and dispatch. A thin `gguf-gpu.f` bridge in the GGUF
  project borrows validated spans without making the assembler depend on GGUF.

A new kernel configuration describes ABI kind, kernarg byte size/alignment,
wave size, workgroup shape, enabled system IDs, register usage, LDS and private
bytes. For M0, LDS/private bytes must remain zero. Existing descriptor defaults
remain byte-identical; new options are opt-in. Existing `gpu-open`,
`gpu-arguments`, `gpu-output` and `gpu-launch` remain compatibility wrappers.

Proposed runtime concepts (names provisional): context open/close; buffer
allocate/free; host-span lock/unlock; buffer view; argument allocation/binding;
kernel load; dispatch with explicit logical/physical geometry. Start with one
context/queue and synchronous completion, not a concurrent scheduler.

Each buffer record retains host address, GPU address, byte capacity, owned vs
registered vs borrowed status, access mode and owner/lifetime. A view retains an
owner and checked byte offset/length. Reject stale views, overflow, out-of-range
binding and incompatible aliasing. Initially accept exact in-place elementwise
aliasing only where kernel semantics allow it; reject partial overlaps.

Allocate argument storage to the kernel's declared size/alignment; do not impose
an arbitrary fixed-size global argument block on every future kernel. An
initial **128-byte, versioned tensor ABI** is sufficient for the M0 kernels.
The following is a proposal to freeze with M0-A, not an existing public ABI:

| Byte offset | Field |
| --- | --- |
| 0, 8, 16 | A, B, output GPU base pointers (u64) |
| 24, 32, 40 | A, B, output view capacities in bytes (u64) |
| 48, 52 | Logical columns and rows (u32) |
| 56, 60 | Logical element count and uniform loop iterations (u32) |
| 64, 68, 72 | A, B, output row strides in bytes (u32) |
| 76, 80, 84 | A, B, output element strides in bytes (u32) |
| 88, 92 | Scale (f32), flags (u32) |
| 96..127 | Reserved, zero |

ABI version is part of the host kernel configuration; this layout is not the
Haiku 96-byte ABI. Each kernel states which fields/buffers it requires. Validate
FP32 alignment, dimensions, row/element strides and maximum accessed byte span
before dispatch. Negative strides are outside M0. Check all products/additions
on the 64-bit host before narrowing to device fields.

All GPU pointers are 64-bit. M0 may constrain each kernel's byte offset from a
bound base to unsigned 32 bits, matching the existing GLOBAL form, with explicit
host rejection of larger spans. A GGUF file over 4 GiB is not itself a reason to
truncate its address: bind per-tensor 64-bit base pointers. General 64-bit offset
kernels/high-product-and-carry addressing are a separately validated extension;
never silently wrap large offsets or use 24-bit multiply as a substitute.

## Ordered M0 implementation slices

### M0-A — Freeze contracts and preserve baselines

- Capture the existing raw/ELF outputs and Haiku comparison baseline.
- Add the opt-in kernel configuration and generalized kernarg allocation.
- Separate context lifetime from owned output allocation; add three-buffer
  allocation/binding and checked views.
- Extend `elf.f` with checked resource/system-ID fields. Preserve legacy defaults
  and the current `experiment.kd` naming; multiple symbols per ELF are unnecessary
  for M0.
- Keep system fence publication, completion acquire, serial queue behavior and
  timeout ownership rules. Rebinding arguments/freeing buffers while work is in
  flight remains forbidden.

**Gate:** Allocate two independent inputs and one output, bind/rebind arguments
and clean up repeatedly; generated legacy descriptors stay identical. Reject
undersized/misaligned args, incompatible buffer views and layout mismatches.

### M0-B — Checked index and flow instructions

- Add typed SALU MOV, ADD/SUB, relevant shifts and unsigned CMP helpers; add
  add-with-carry where required by the chosen address path.
- Add `s_branch`, SCC0/SCC1 and EXECZ/EXECNZ branch forms, checked labels/fixups.
  Branch displacement is signed DWORDs relative to the following instruction;
  reject unresolved, misaligned and out-of-range targets.
- Add full-width `v_mul_lo_u32` and `v_mul_hi_u32`, unsigned index comparisons,
  and parameterized wave32 EXEC save/intersect/restore. Define which instructions
  overwrite SCC/VCC so helpers cannot invalidate a pending branch condition.
- Use explicit fixed-register ledgers for these direct-emission kernels, with
  SGPR/VGPR usage passed to the descriptor. No runtime GPU call stack or spilling.
- Extend `rdna_disasm.f` and generate per-kernel assembly listings alongside each
  encoder. Current `rdna-list` is a Haiku source observer, not an automatic
  tracer of arbitrary host-Forth emitter definitions; reuse its decoder, not its
  model-stack assumptions, for tensor-kernel diagnostics.

**Gate:** LLVM byte oracles plus GPU arithmetic/branch tests: taken/not-taken,
zero/one/many iterations, backward branches, nested labels, comparison boundaries
and multiply inputs beyond 24 bits. Verify SCC/VCC/EXEC preservation contracts.

### M0-C — Multi-buffer 1-D kernels and true tails

- Implement `out[i]=A[i]+B[i]`, `out[i]=alpha*A[i]` and optionally AXPY using
  direct emitters and the new argument layout.
- Logical N is independent of the rounded physical wave32 grid. Intersect EXEC
  with unsigned `i<N` before **every potentially invalid input load or output
  store**; restore it at the documented boundary.
- Add a real uniform grid-stride/counting loop so a small dispatch covers a
  larger vector without source unrolling. Use a uniform trip count and per-step
  lane masks; exercise zero-trip/all-inactive iterations. The host treats N=0 as
  a checked no-op without submitting a zero-sized AQL packet.
- Compare against Forth CPU loops on deterministic finite FP32 inputs. Use
  explicit absolute/relative tolerance, and exact equality for cases whose
  operations/results are exactly representable. Round CPU intermediates through
  FP32 storage where needed; SwiftForth host floating arithmetic alone is not a
  promise of GPU FP32 intermediate semantics. Freeze a bounded normal-input suite
  first, and record separate policies for NaNs, infinities and denormals.

**Gate:** N=0,1,2,31,32,33,63,64,65,257,4097; loop trip counts 0,1,2,17; input
views, non-unit strides, safe in-place aliases and rejected partial overlaps.
Output/padding canaries must remain unchanged. Inspect generated code to ensure
input loads are masked too; output canaries alone cannot prove absence of
out-of-bounds reads. At least 130 repeated launches must survive queue wrap.

### M0-D — Native 2-D grids and pitched rows

- Add explicit dispatch dimensions and grid X/Y. Keep workgroups 32x1x1 for
  the first 2-D implementation; enable workgroup ID Y in the descriptor and save
  incoming system IDs before pointer loads overwrite their SGPRs.
- Compute row/column and byte addresses with integer operations. Mask
  `column<columns AND row<rows`, including padded rows/columns and stride gaps.
- Distinguish native AQL 2-D execution from a flattened 1-D logical matrix in
  tests and documentation. Multi-wave or 2-D local workgroups are later work.

**Gate:** shapes 1x1,31x3,33x5,65x7 and 257x3, with unequal per-buffer row strides
and nonzero view offsets. Validate row gaps, tails and all written elements
against Forth CPU results. Descriptor/system-register mapping gets an LLVM ABI
oracle in addition to packet-field tests.

### M0-E — GGUF handoff gate (separate from core M0)

This gate is required before claiming safe GGUF-to-GPU loading, but it must not
block proving the core A-D runtime with synthetic owned buffers. Treat parser
hardening as a focused follow-on, not a model-inference project.

- Add checked cursor reads, supported version, rank 1..4, counts/allocations,
  positive dimensions, valid type/block traits, row block divisibility,
  power-of-two alignment, overflow and tensor/file span checks. Provide borrowed
  mapping/tensor-span APIs so the bridge need not depend on parser internals.
- Establish correct staging first: copy a tiny validated FP32 tensor into an
  owned GPU buffer, run add/scale and compare the result.
- Probe registration on that same read-only file mapping with
  `hsa_amd_memory_lock`, retaining the returned GPU alias. Derive a tensor GPU
  address only as a checked offset from its registered owner. Register an owner
  once rather than creating overlapping registrations with potentially different
  aliases. Unlock the original host pointer after all work completes and before
  `gguf-close`/unmap. Make partial-open/registration cleanup safe and prevent
  closing a mapping while borrowed GPU views remain live. Keep one active GGUF
  mapping for this gate; simultaneous base/adapter contexts are later work.
- If registration/read-only mapping fails on this runtime, retain staging and
  report which path was used. Do not make 3.4 GB pinning or a zero-copy claim an
  M0 correctness prerequisite. Test larger registrations separately before
  selecting a production policy.

**Gate:** known FP32 GGUF fixture -> validated span -> staging -> tensor kernel
-> Forth CPU match. Record whether registered access also works on the APU, with
repeat lock/dispatch/unlock, offset-view and failure-cleanup tests. Unsupported
or malformed input must fail before GPU access or a parser out-of-bounds read.

### M0-F — Regression gate and handoff

- Keep the normal build SwiftForth-only. New runtime/tensor modules are reusable
  independently of GGUF, Salon, tokenization and llama.cpp.
- Run legacy integer/ELF/HSA, language/listing and all 40 Haiku image checks.
- Add Forth-only M0 GPU tests with odd shapes, CPU references, canaries and
  repeated resource lifetimes. Python/LLVM remain optional independent oracles.
- Record ABI/register contracts, annotated kernel output, memory-registration
  results and supported bounds in the repository.

**Core M0 is done when:** independent input buffers can drive add/scale and
looped kernels through the new ABI on 1-D and native 2-D odd-sized grids, results
match Forth references, memory ownership/tail checks pass, and existing shader
programs still pass. Run this regression gate after A-D rather than waiting for
the GGUF integration work.

**The GGUF handoff is done when:** a validated tiny GGUF FP32 tensor can enter
that path through staging, and the registration probe has a recorded outcome. A
working full model, reduction or quantized GEMV is not part of either claim.

## Dependency path after M0

| Next layer | Needed primitives / algorithm | Boundary |
| --- | --- | --- |
| Typed I/O and conversions | U8/I8/U16 loads and stores as needed; signed int-to-float; F16->F32; BF16 expansion by bits; FP32->F16/BF16 with an explicit rounding/NaN policy when needed | M1. Reuse generic encoders, but validate each typed wrapper and unaligned/block-edge behavior. |
| Elementwise activation | ReLU = max(x,0); sigmoid/SiLU and multiply for SwiGLU | Exp/min/max/FMA already exist. ReLU is useful generally; Llama's critical FFN activation is SiLU/SwiGLU. No shader `abs` domain conventions in tensor math. |
| Dot and wave reductions | FP32 per-lane accumulation, lane exchange/DS permute, sum/max, waits, neutral inactive-lane values | One-wave correctness first. Packed dot instructions and WMMA are optimizations, not prerequisites. |
| RMSNorm and softmax | rsqrt + sum-of-squares; stable softmax uses max subtraction, exp and sum | Reductions, masking and numerical tolerances must come first. Define empty/all-masked and nonfinite behavior, not just the happy-path formulas. |
| Multi-wave reductions | LDS load/store, barriers, descriptor/group byte allocation and packet agreement | Extend local workgroups beyond one wave only with dedicated tests. Tail lanes contribute neutral values and reach required synchronization; do not copy an elementwise early-exit strategy into these kernels blindly. |
| Q8_0 dequant | Read F16 scale and 32 signed int8 values from each 34-byte block; produce FP32 or fuse with FP32 FMA | First compare standalone dequant with Forth and local ggml references, including -128/127, sign extension and block boundaries. No padded/32-byte block assumption. |
| GEMV -> gather/embedding, attention, inference | Tiled/looped weight reads, dequant, reductions, RoPE and stable primitives | Claude M1-M5, one sequence and CPU/logit references before tuning. |
| LoRA / training | Validated adapter orientation/scales; then gradients, optimizer/master weights, precision and memory budgeting for training | Adapter inference and adapter training are different milestones. Preserve the compressed-base option; defer merge vs runtime-apply until GEMV/layout is validated. |

M0 does not validate barriers or reductions: Claude's statement that M0 derisks
all loop/reduction/barrier work is too broad. It derisks the ABI, loops, integer
indexing and memory handoff; the reduction/barrier gates above remain necessary.

## Reviewed sources

- Original proposal: `~/forth/gguf/plan.md` (left untouched, including its editor
  recovery file).
- Current assembler/runtime: `rdna_asm.f`, `rdna_control.f`, `rdna_math.f`,
  `elf.f`, `hsa.f`, `haiku-rdna.f`, `rdna_disasm.f`.
- Supplied AMD RDNA3.5 ISA: branching/dependencies, SOPP/SALU, VOP1/VOP3,
  GLOBAL and DS chapters. Numeric encodings must be verified during each slice,
  not inferred from mnemonics in this plan.
- Installed `/opt/amd/include/hsa/hsa_ext_amd.h`: memory lock/unlock and memory
  pool access contracts; `amd_hsa_kernel_code.h`: system-ID resource bits.
- [LLVM AMDGPU ABI documentation](https://llvm.org/docs/AMDGPUUsage.html): kernel
  descriptor, system SGPR/VGPR entry state and workgroup configuration.
- Local `~/Code/llama.cpp/ggml/src/ggml-common.h`: Q8_0 block layout;
  `ggml-quants.c`: `dequantize_row_q8_0`; `ggml.c`: row-size block divisibility.

No production source, model file or llama.cpp checkout was changed for this
review. The stray control-character-named file in the rdna35 root and all editor
recovery files were left alone; they are unrelated to the M0 design review.
