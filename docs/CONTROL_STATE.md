# Control flow, invocation state and legacy compatibility

Native SwiftForth now supports `if else then`, `@ !`, `mx my dt buttons button`,
`random`, and the existing GLSL runner's fixed `sample bwsample audio` stubs.
No GLSL/HIP compiler is used in native compilation or dispatch.

The full 2,499-source audit compiles **2,314 in strict mode** and **2,499 with
explicit legacy compatibility**, with zero compile regressions from 2,098.
Compilation is measured separately from numerical image compatibility.

## Per-lane control flow

`rdna_control.f` depends on the reusable stack/math/assembler modules. It exposes
`reset-control`, `branch-if`, `branch-else`, `branch-then`, `finish-control` and
`active-predicate`. Reset the stacks and control context before compilation;
finish-control rejects unclosed conditionals. A nonzero float condition is true,
including NaN, matching the language's `!=0.0` condition.

Both expression arms emit instructions. Entry and then-arm snapshots hold both
data and value-return stacks. At the join, depths must agree; differing register
values are merged with `rdna-select, ( dst condition false-value true-value -- )`.
Saved snapshot values are explicit allocator roots, preventing branch temporaries
from overwriting them. Nested conditionals are supported to depth 16. Strict
model stacks allow 64 entries; compatibility stacks allow 256. Root storage and
expansion/code limits remain checked. GPU branch/call instructions and spilling
are not implemented.

A float32 0/1 `active-predicate` VGPR identifies lanes allowed to produce side
effects; -1 means all lanes. Memory and seed stores temporarily intersect EXEC
with that predicate, store/wait, then restore the incoming EXEC. This wave32
adapter reserves s6 for the saved EXEC; callers must not use s6 simultaneously.
Expression arms can compute unused NaNs/Infs, but those values are not selected
or allowed to update state. Loads always use a bounded per-invocation address.

This reconciles the value return stack as well as the data stack. The legacy
GLSL compiler does not snapshot its return model across branches, so some such
programs can differ from it. A CPU pixel oracle checks native return-stack joins
independently rather than inheriting that legacy behavior.

## Private invocation memory and random state

`haiku_state.f` is an optional Haiku ABI adapter. Generic instruction encoders
remain in `rdna_asm.f`; another project can choose its own addresses/layout.
Haiku reserves an output record per invocation:

| Byte offset | Contents |
|---|---|
| 0..15 | RGBA float32 output |
| 16..79 | Sixteen private memory floats |
| 80..83 | Private random seed |
| 84..95 | Padding |

`@` consumes an address and returns a float; `!` consumes `( value address )`.
Indices use floor and modulo 16, including negative/wrapped addresses. Integer
masking guarantees an address stays inside the record even for nonfinite float
conversions, whose language-level results are otherwise unspecified. Memory
starts from the 16 host uniform values for each invocation on each dispatch.
Writes are visible to later loads in the same invocation. There is no cross-pixel
sharing, atomic operation or implicit persistence to subsequent frames.

Random starts at zero on each invocation and advances only on executed calls,
including inside branches. Its register-level hash step lives in `rdna_random.f`:

```forth
rdna-random, ( dst seed time x y constant-work term-work -- )
```

Inputs are preserved; destination and scratch must be distinct from inputs and
each other. It implements Salon's existing mod/sin/fract hash, including fused
seed accumulation. This is deterministic shader noise, not a statistical or
cryptographic random generator. GLSL contraction/reassociation can change hash
bits, particularly in conditional contexts; those differences can become large
after FRACT and are retained in the rendering reports.

Scratch initialization is emitted only when memory/random is actually used.
Other shaders retain the original 16-byte output stride and byte-identical
machine code. The host allocates enough output storage for either layout and
commits the active readback stride only after a successful load. A failed reload
therefore keeps both the old kernel and its old output layout.

## Extended host inputs and ABI

The native Haiku kernarg block is 96 bytes:

| Offset | Field |
|---|---|
| 0 | Output pointer (u64) |
| 8 | Time (f32) |
| 12 | Delta time (f32) |
| 16, 20 | Normalized mouse x/y (f32) |
| 24 | Button mask (f32) |
| 28 | Reserved |
| 32..95 | Sixteen initial memory floats |

Interactive input follows the existing viewer: x is normalized left-to-right,
y is normalized bottom-to-top, dt comes from raylib's frame timer and the left
mouse button supplies mask bit zero. `buttons` returns that float mask; `button`
consumes a bit index and tests it using Salon's floor/power/mod convention.
Sample mode defaults optional inputs and initial memory to zero. Override them:

```sh
./haiku-rdna --sample file.forth frame.png 0.75 --mx .2 --my .7 --dt .016 --buttons 5
./haiku-rdna --sample file.forth frame.png 0.75 --memory 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15
```

The HSA adapter now allocates a 96-byte argument area; older integer kernels
still use their original prefix. `elf-vgprs` controls checked wave32 allocations
in eight-register blocks. Native compilation tracks the highest temporary and
packs the actual rounded allocation. Strict native compilation permits up to 64
VGPRs, compatibility up to the architectural 256; the original integer compiler
retains its 32-register budget. LLVM independently confirmed the descriptor's
64-register field, and the larger allocation ran on gfx1151. Large allocations
reduce occupancy; no performance parity or register spilling is claimed.

## Compatibility mode

The viewer now enables compatibility by default; pass `--strict` to disable it.
The audit/compiler defaults and the historical counts below remain strict.
`--compat` remains accepted for explicit scripts.

For explicit mode selection:

```sh
./haiku-rdna --sample file.forth frame.png 0.75 --compat
./haiku-rdna file.forth 120 --strict
python3 tools/salon_audit.py --compat --output build/my-compat-audit
```

This mode matches the existing runner's permissive output conventions:

- Unknown tokens resolve to numeric zero, including names in definition bodies.
- Missing data/return values become zero; excess final values are discarded from
  the top, preserving the first four output channels.
- Stray semicolons are ignored, unfinished definition bodies are discarded and
  nested colon tokens resolve through the unknown-token fallback. No runtime
  defining word or host interpreter is invoked.

These are compatibility substitutions, not implementations of those unknown
words or a repair of the original shader's intent. CLI diagnostics and audit
JSON/TSV report unknown resolutions, media-stub uses and grammar fallbacks.
Source always stays in the bounded whitelist/action compiler; even `bye` in a
shader cannot execute the host word. Strict mode still rejects the corresponding
errors. Branch-depth mismatch and other resource/grammar bounds remain errors.

The five final malformed sources were reviewed against actual GLSL output:
`signs-of-life-redux-2`, `untitled-205`, `untitled-68`, `untitled-redux-3`, and
`陳智祺`. Their opt-in fallback images match at both sampled times; no original
Salon files were edited. Attached delimiters/missing definition headers remain
source-quality issues even when the fallback image can be reproduced.

Media words reproduce the current GLSL stubs: `sample` returns (0,.9,.7),
`bwsample` returns .608, and `audio` consumes one value without producing one.
The CLI reports stub use. No camera, texture sampling or audio capture is added.

## Validation

`make features-test` checks 403 instructions against LLVM and compares feature
images against the GLSL renderer at t=.75 and t=12345.5. It also checks malformed
strict source, per-lane return-stack joins against CPU pixels, repeatable random
reset and guarded seed advancement against independent first/second dispatches.
Contextual hash differences are explicitly printed, not accepted by increasing
the one-channel tolerance. Existing 40 image fixtures, language/math/ELF golden
tests, 13 unchanged legacy GLSL outputs and the 130-launch HSA test pass.

A 180-frame interactive test switched memory output to invalid source and then
to plain output. The old kernel remained active across failure, followed by a
successful reload and layout change. All 2,098 pre-existing kernels emit exactly
the same machine code (length-prefixed aggregate SHA-256
`363ac103a15d990b2dcde1ad8e76edbc5945e22ff4cb7a99007ed279817019cc`).
Their known numerical discrepancies are not claimed fixed by this feature slice.

Full strict and compatibility compile results are in `build/salon-last-strict/`
and `build/salon-last-compat/`. The full newly enabled rendering deltas are in
`build/salon-last-new-strict-render/`, `build/salon-last-new-compat-render/` and
`build/salon-last-final-five/`. These cover every newly compiling source, not a
new complete rendering audit of all 2,499. Earlier rendering evidence for the
unchanged 2,098 kernels remains applicable. Compile success, use of fallbacks,
and pixel agreement are separate measurements.


Final rendering measurements for the complete feature delta:

| Delta | Sources | Match at both times | Matching / mismatching frames |
|---|---:|---:|---:|
| Newly strict | 216 | 112 | 261 / 171 |
| Additional compatibility (properly delimited) | 180 | 101 | 259 / 101 |
| Reviewed malformed compatibility sources | 5 | 5 | 10 / 0 |

All **401** newly compiling kernels dispatched successfully at both times. The
combined delta has **530 matching / 272 mismatching frames** out of **802**.
These are image differences, not hidden build or dispatch failures. The focused
suite now has **56/58** GLSL image matches; its two mismatches are the explicitly
reported conditional hash cases. Native seed advancement in those cases agrees
exactly with separate first/second-call dispatches. There is still no complete
all-input or all-time numerical compatibility claim.


The compatibility audit reports 173 sources with unknown-token substitutions,
25 using fixed media stubs and five using malformed-definition fallbacks. These
categories overlap and are not additional compile failures. All substitutions
are opt-in except the explicitly documented media stubs.
