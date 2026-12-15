# Reusable backend layers

Haiku is the proof-of-concept frontend, not the owner of RDNA arithmetic or GLSL
text generation. The first extraction separates these concerns without requiring
a shared IR or imposing a shader stage on other projects.

| Module | Responsibility | Requires |
|---|---|---|
| `rdna_asm.f` | Byte buffer and instruction encoders: VOP1/VOP2/VOPC, register FMA, scalar pair loads, global stores, waits/end | SwiftForth |
| `rdna_control.f` | Per-lane branch stack reconciliation and active side-effect predicate | Stack/math/assembler |
| `rdna_random.f` | Register-level deterministic Salon hash step | Math/assembler |
| `haiku_state.f` | Optional private invocation scratch/seed ABI and guarded stores | Control/assembler |
| `rdna_complex.f` | Register-level complex add/multiply, preserving input pairs | `rdna_asm.f`, `rdna_math.f` |
| `rdna_math.f` | Register-level float arithmetic, predicates, boolean conversion, mod and initial trig | `rdna_asm.f` |
| `rdna_stack.f` | VGPR model stack, alias liveness, allocation and generic emitter invocation | `rdna_asm.f` |
| `shader_language.f` | Bounded inline definitions, immutable bindings and callback-driven token actions | `shader_source.f` |
| `shader_source.f` | Whitespace scanner, comments and decimal/hex integer parsing | SwiftForth |
| `rdna_kernel.f` | Optional fixed output-buffer ABI used by the initial experiments | `rdna_asm.f` |
| `rdna35.f` | Compatibility entry point and original integer kernel language | Core modules above |
| `haiku-rdna.f` | Salon float literals/words, pixel/time inputs, RGBA output and Salon-specific math conventions | Core modules, language layer and math |
| `../haiku/glsl_emit.f` | GLSL text/expression buffers, temporary names, expression/return stacks and expression-emission helpers | SwiftForth |
| `../haiku/haiku.f` | Salon language, definitions/control flow, GLSL stage/uniform declarations and output conventions | GLSL emitter |
| `build-haiku.f` | Native haiku application: ELF, HSA, time, reload, readback and raylib display | Native frontend plus host libraries |

The core math module never parses words, allocates VGPRs, assumes x/y/time inputs,
loads a runtime, writes an ELF, or chooses output layout. The assembler does not
choose workgroup geometry or kernel arguments; those live in the optional ABI
preset and frontend. The native haiku build loads the libraries directly rather
than pulling in the integer DSL as a dependency.

## Use native math from another project

Load `rdna_asm.f` followed by `rdna_math.f`, using full include paths or the
existing sibling package manager (`need cthulhuology/rdna35/rdna_asm.f`, then
`need cthulhuology/rdna35/rdna_math.f`). No haiku or GLSL dependency is involved.
For a simple instruction fragment:

```forth
reset-code
6 3 4 rdna-flt,             \ v6 = float(v3 < v4), writes float32 0 or 1
7 3 4 8 9 rdna-mod,         \ v7 = mod(v3,v4); scratch v8,v9
code@                      \ emitted address and byte count
```

The fragment assumes its input registers have already been initialized; it is
not a complete dispatchable kernel. The caller provides entry code, an ABI,
resource metadata and dispatch. `rdna_kernel.f` is an optional preset, not a
requirement for using math. Assemblers can encode all valid register fields;
callers must declare sufficient VGPR/SGPR resources in their kernel descriptors.

Math arguments are **plain VGPR numbers**, not 256+ source encodings:

| Words | Register stack effect |
|---|---|
| `rdna-fadd, rdna-fsub, rdna-fmul,` | `( dst a b -- )` |
| `rdna-fdiv,` | `( dst a b work -- )` |
| `rdna-fabs, rdna-fnegate, rdna-sqrt, rdna-floor, rdna-fract,` | `( dst a -- )` |
| `rdna-sin, rdna-cos,` | `( dst a work -- )` |
| `rdna-flt, rdna-feq, rdna-fle, rdna-fgt, rdna-fge, rdna-fne,` | `( dst a b -- )` |
| `rdna-truth, rdna-not,` | `( dst a -- )` |
| `rdna-and, rdna-or,` | `( dst a b work -- )` |
| `rdna-mod,` | `( dst a b reciprocal residual -- )` |

Keep destination and scratch registers distinct from live inputs and each other
unless the specific helper documents an alias exception. Comparisons can write
back over an input after the compare has consumed it. Other input registers are
preserved. Predicate helpers clobber VCC_LO but do not alter EXEC, so these are
branch-free per-lane expressions. They do not implement divergent control flow.

A stack-language frontend may separately load `rdna_stack.f`. Its `lower-unary`,
`lower-binary` and `*-work`/`*-work2` helpers take emitter execution tokens and
reserve result/scratch registers while input aliases remain live. The math
library itself has no knowledge of that allocator. The initial buffer, stack
and allocator have single-compilation mutable state; concurrent compiler contexts
are not implemented. This is an explicit boundary for future context objects.

## Use the GLSL emitter independently

`glsl_emit.f` is an include body rather than a singleton package: include it
inside your own package to get independent buffers and temporary numbering.
It does not load haiku, raylib, HSA, an RDNA backend or a graphics context.

```forth
package my-expression-compiler
include /home/dave/forth/haiku/glsl_emit.f
public
: example
   glsl-reset
   s" lhs" vpush  s" rhs" vpush  s" +" 2op
   glsl-text@ ;
end-package
```

This returns `float t0 = (lhs + rhs);` followed by a newline. The caller decides
whether that expression belongs in compute, fragment or other shader source.
`g,`/`nl` append source, `vpush`/`vpop` manage expression strings, `newtmp` names a
temporary, and `2op`, `2cmp`, `2logic`, `1fn`, `1fnabs`, `2fn` emit common forms.
Include it before defining words which shadow host arithmetic or stack words.
The existing expression-stack empty-pop policy returns `0.0`; bounds remain
checked. This extraction preserves the established GLSL behavior rather than
introducing a new typed language or making the native frontend use GLSL strings.

Complex-word scratch, colon-definition handling, recognizers, stage declarations,
uniform names and final RGBA assembly remain in `haiku.f`. The GLSL and RDNA
frontends still have different representations; a common typed IR is future
work if another concrete frontend needs it. It is not required for either core
library to be reused today.

## First implemented feature slice

Native haiku now binds `= <> < <= > >= and or not mod`, with float32 boolean
results, and implements Salon `sqrt` as `abs` followed by hardware sqrt. The
shared `rdna-sqrt,` retains ordinary hardware semantics, so that Salon-specific
policy is not forced on other compute projects.

Logical operands are tested for nonzero before combination; both signed zeros
are false and NaNs are nonzero. `<>` uses unordered-aware NEQ. Native boolean
values are float32 0/1, not integer masks or Forth's host -1. Ordered comparisons
`= < <= > >=` return false if either input is NaN; `<>` returns true. Equal
infinities compare equal, and +0 equals -0. Logical operations evaluate both
operands; they do not introduce short-circuiting or change EXEC. Each comparison
materializes VCC into a VGPR before the next comparison can replace that mask.
Consequently separate lanes can produce different boolean results without
branching. Signaling NaNs, denormal modes and divergent `if/else` control flow
remain outside this validation slice.

`mod` uses floor-based GLSL semantics. Its quotient has an FMA residual correction
before flooring, avoiding a common reciprocal rounding error at integer quotient
boundaries. Tests cover signed operands and adjacent float32 boundary values.
It is not a full IEEE division implementation: zero divisors, nonfinite inputs,
subnormals, overflow and extreme magnitudes need separate policy/validation.
Standalone division remains the original reciprocal approximation.

Definitions/redefinitions and return-stack words are now implemented; control
flow remains a language gap. See [the trig/Forth update](TRIG_FORTH.md). Power and atan2 are now implemented (see below). Large-angle trig reduction is still a known compatibility gap.
The module split gives future math improvements a single implementation location.

## Validation and corpus measurement

- `make math-test`: 2200+ new CMP/select/FMA/bit-math/memory encodings against LLVM;
  independent GLSL emission; byte-identical GLSL for 13 pre-extraction fixtures.
- `make math-gpu-test`: the above plus 1254 raw register-level kernels, including
  NaNs, signed zero, aliases, per-lane predicates and signed modulo boundaries.
  These kernels load no haiku frontend or model stack.
- `make comparison-test`: CPU/oracle checks followed by 1121 comparison/logic
  GPU kernels. The 10-by-10 float32 operand matrix covers finite values, both
  signed zeros, infinities and positive/negative quiet NaNs on either side.
  Results must have the exact `0x00000000` or `0x3f800000` bit pattern. Additional
  cases cover destination/input aliasing, VCC preservation and chained lane masks
  crossing wave boundaries. Raw-bit test literals bypass host float parsing.
- `make haiku-test`: four existing image fixtures, six comparison/logic
  shaders, and six transcendental math shaders covering live stack aliases and
  chained predicates.
- Existing integer CPU/oracle/GPU tests remain in place.
- Full Salon audit: **316 compile**, up from 168; **148 newly compiling**, zero
  compile regressions. All 316 execute at both sampled times; **274 match** GLSL
  within one channel level at both times, up from 147 in the initial baseline.
  There are 572 matching and 60 mismatching frame comparisons out of 632.

Measurements use t=0.75 and t=12345.5 on gfx1151. These sampled passes do not
establish all-input compatibility. Complete results and source/backend hashes
are in `build/salon-math-phase1/`, with the original baseline preserved under
`build/salon-audit/`. Use the existing audit delta mechanism for each next slice.


## Exponential, logarithm and trig slice

`rdna_math.f` now also exposes these register-level emitters:

| Words | Register stack effect | Implementation/domain |
|---|---|---|
| `rdna-exp2, rdna-log2,` | `( dst a -- )` | Hardware V_EXP_F32 / V_LOG_F32; log2 requires a nonnegative input |
| `rdna-exp, rdna-log,` | `( dst a work -- )` | Base conversion with float32 log2(e) / ln(2) constants |
| `rdna-pow,` | `( dst a b -- )` | exp2(b*log2(a)); positive finite base |
| `rdna-tan,` | `( dst a work cosine -- )` | Existing radian sin/cos plus reciprocal division |
| `rdna-atan2,` | `( dst y x ax ay r work z -- )` | atan2(y,x), five scratch VGPRs |
| `rdna-atan,` | `( dst a w0 w1 w2 w3 w4 one -- )` | atan2(a,1), six scratch VGPRs |

All destination/scratch VGPRs must be distinct from inputs and each other.
Inputs are preserved. Atan2 clobbers VCC_LO, with no changes to EXEC. It reduces
the magnitude ratio to [0,1], then applies q=r/(1+sqrt(1+r*r)); an odd polynomial
through q^17 evaluates 2*atan(q). Per-lane conditional selects reconstruct the
quadrant, integer sign testing handles negative-zero x, and bitwise sign copying
preserves signed-zero results from y. Zero pairs, infinite axes/diagonals and
quiet NaNs have explicit handling. This is a compact shader approximation, not a
correctly rounded libm implementation. Signaling NaNs and denormal/extreme-ratio
behavior are not exhaustively validated.

`rdna_stack.f` provides `lower-unary-works` and `lower-binary-works`, taking
`( scratch-count emitter-xt -- )`, for 0..6 scratch registers. Allocation keeps
all input/stack aliases and reserved scratch VGPRs live until it reserves the
result. Existing fixed-scratch adapters remain compatible. Native kernels now declare their rounded measured VGPR allocation; strict
mode permits 64 registers and explicit compatibility mode permits 256. The
original integer compiler retains its 32-register budget.

Native Haiku adds `exp log tan atan2 pow **`. Its existing GLSL frontend has
these same words. The Haiku adapter retains `log(abs(x))` and `pow(abs(x),y)`;
the reusable math module does not silently apply abs. The independent reusable
`exp2`, `log2` and unary `atan` helpers have no new Salon language bindings.

The ISA guide lists 1-ULP accuracy for the base-2 EXP/LOG instructions and flushed
denormals; composed exp/log/pow add float32 rounding. Power does not repair
negative bases, 0^0, or all IEEE exceptional combinations. Natural exponential
can overflow/underflow. Tangent is poorly conditioned near odd multiples of
pi/2. Sin/cos now use fused float32 radian reduction; see TRIG_FORTH.md for the
updated accuracy scope and recorded image regressions. No production
GLSL/HIP/LLVM dependency is introduced.

`make transcendental-test` checks 400 instruction encodings against LLVM and
**288** numeric GPU kernel results against Python math, using exact float32 input bit patterns.
Tests cover bounded exp/log/pow, radian sin/cos/tan, all atan2 quadrants, signed
zero axes, infinity/NaN cases and random finite atan/atan2 inputs. Atan2's numeric
tolerance is 6e-7 * max(1,abs(reference)); it is independent of pixel quantization.
The measured maximum atan2 absolute error on this suite was **2.25e-7 radians**.
The six new Haiku fixtures compare exp, abs-log, both power spellings, tan,
atan2 and a live input alias against the existing GLSL implementation. Two
runnable examples under `examples/haiku/` add polar and exponential compositions
to that image suite. Asin/acos and hyperbolic functions are not implemented.

The compile-only corpus sweep now finds **397 compiling shaders**, **81 newly
compiling** relative to the first math slice, and **zero compile regressions**.
The current audit and per-shader evidence are under `build/salon-transcendental/`.
Earlier 316/274 compilation/image counts above describe the preserved first
math slice, not the current backend's render coverage.


The completed render audit dispatched all **397** shaders at t=0.75 and
12345.5 on gfx1151. **322** match GLSL within one channel level at both times;
all **274** earlier matching shaders remain matching, and **48** newly compiling
shaders now match. There are **690** matching and **104** mismatching frame
comparisons out of **794**, with no render/dispatch failures. The remaining
**33** newly compiling shaders have pixel differences requiring further numerical
investigation; compile success is not counted as visual compatibility. Per-frame
images, logs and error measures are in `build/salon-transcendental/audit.json`
and `report.md`. This audit does not establish correctness at all input values.


The next slice adds reusable definition expansion and return-model liveness,
plus improved radian reduction. Current compile coverage is **1,770/2,499**.
Detailed semantics, numerical tradeoffs and validation are in [TRIG_FORTH.md](TRIG_FORTH.md).


Complex arithmetic adds `rdna-cadd,` / `rdna-cmul,`, paired-result lowering and
Haiku `z+ z*`. Current compile coverage is **2,098/2,499**, with 328 newly
compiling shaders and no compile regressions. See [COMPLEX.md](COMPLEX.md) for
register contracts, rounding policy and rendering measurements.


The control/state slice adds per-lane branch joins, invocation-local memory,
random hash state, extended inputs and explicit safe legacy compatibility. See
[CONTROL_STATE.md](CONTROL_STATE.md) for APIs and ABI changes. Native VGPR
allocation is now measured/rounded into the descriptor rather than fixed at 32.
All 2,499 sources compile under explicit compatibility; strict mode compiles 2,314.
This does not mean all images match or that texture/audio sources are implemented.
