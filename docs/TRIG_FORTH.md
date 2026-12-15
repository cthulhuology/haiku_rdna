# Trig reduction and Forth language support

The native SwiftForth frontend now supports `: name ... ;`, `rot -rot`, `ceil`,
`>r r> r@` and Salon's `push pop` aliases. Production compilation remains native
Forth-to-RDNA; no GLSL/HIP/LLVM compiler is invoked.

## Shared radian reduction

`rdna-wrap-radians, ( dst a work -- )` in `rdna_math.f` emits:

```
q = floor(float32(x * float32(1/(2*pi))))
r = fma(-q, float32(2*pi), x)
```

Sine/cosine convert r to cycles and call the hardware instruction directly.
Tangent shares those helpers. There is no final FRACT operation. Keeping the
subtraction fused avoids discarding the radian remainder before conversion.
The destination/work registers must be distinct from the input and each other.
This models the existing GLSL helper's float32 period, rather than claiming a
correctly rounded mathematical sin/cos for arbitrary float32 radians. A rounded
2*pi period accumulates phase differences relative to real-number 2*pi at large
inputs. NaN/infinite inputs follow the underlying instructions.

`make trig-test` passed **84 GPU kernels**. Remainder bits match an independent
CPU `libm.fmaf` oracle at positive/negative large values, adjacent float32 wrap
boundaries, signed zero and magnitudes through 1e20. Cycle sin/cos are checked
numerically too. `make transcendental-test` passed all 288 existing numeric
kernels after this change. Four new large-angle Haiku fixtures match GLSL within
one channel level.

The full pre-language corpus audit is preserved in `build/salon-trig/`:

- All 397 shaders ran at t=0.75 and t=12345.5.
- **339** match at both times, compared with 322 previously.
- **23** newly match; **6** previously matching shaders now exceed tolerance.
- There are 716 matching and 78 mismatching frames out of 794; no dispatch errors.

The six image regressions are `2-2`, `4spire`, `disco-redux-16`, `disco-redux-2`,
`frozen-lake` and `wiggle-2`. Several involve isolated pixels near comparisons
or wrap boundaries; two disco cases reach 3 channel levels over larger regions.
The installed Mesa compiler can reassociate constants and fuse arithmetic across
source words. Inspection of `disco-redux-2` shows it folds the angle's multiplier
into the quotient constant, rounds q*2*pi separately, then fuses t*scale with the
subtraction. The native backend preserves source-order arithmetic and fuses the
reduction itself. Thus matching the reduction primitive does not reproduce all
whole-expression optimization choices. Further expression-level optimization
or a deliberately strict GLSL reference is separate work. These regressions are
retained in the audit, not hidden by a looser tolerance.

## Reusable definition layer

Load `shader_source.f` and `shader_language.f`; neither requires RDNA, Haiku,
a shader stage, HSA or raylib. Call:

```forth
compile-shader-language ( source-a source-u resolver-xt -- )
```

The resolver callback receives `( token-a token-u -- parameter action-xt )`.
Executing an action consumes its parameter and emits backend code. Haiku resolves
primitives to stored execution tokens and numbers to float32 literal bits.
Definitions capture these actions plus immutable references to earlier word
versions. Calls expand inline: there are no GPU call/return instructions or GPU
call stack. Redefining a word does not change references in existing definitions;
a definition shadowing a primitive can still use that primitive in its own body.
Names are ASCII case-insensitive.

The source buffer must remain stable until compilation returns. Definitions are
local to that compilation/reload. Unknown words, including in unused bodies,
fail explicitly. Source never passes to host EVALUATE and cannot invoke arbitrary
host words. Forward references, recursion, nested definitions, immediate words,
POSTPONE and general host Forth semantics are not implemented.

Bounds are explicit: 512 definition versions, 16,384 captured actions, 64 nested
expansions, and 100,000 expanded actions. Existing 64-KiB code and 32-VGPR limits
still apply. Limit failures leave the compile unsuccessful; the viewer keeps its
last working kernel. The next compile resets all language/model state.

## Model stacks

`rdna_stack.f` now exposes `rpush rpop rpeek reset-stacks`. The return model holds
VGPR aliases with checked underflow/overflow, just like the data model. Liveness
checks both models, so arithmetic cannot overwrite a value saved with `>r`.
This is Salon's value stack, not a GPU return-address stack. Both model stacks
are reset at compilation start. `rot` and `-rot` only permute model entries;
`ceil` uses the reusable `rdna-ceil,` hardware emitter.

## Validation and coverage

`make language-test` checks the language layer independently of any GPU backend:
binding/redefinition, primitive-independent resolution, case folding, empty
bodies, comments, malformed/unknown/recursive source, all expansion limits,
per-compilation reset and return-stack register liveness. `make math-test`,
`make test`, `make oracle` and the original 12 GPU kernels pass. The image suite
adds definitions, shadowing, redefinition, stack permutations, ceil, return-stack
aliases and saved values across definition expansion.

The complete 2,499-source compile audit is in `build/salon-forth/`:
**1,770 compile**, **1,373 newly compiling**, **zero compile regressions** relative
to the trig-only slice. 717 reject unsupported words; 8 report data-stack
underflow and 4 leave more than RGBA. Newly compiling does not mean numerically
compatible. A separate 80-shader rendering sample is under
`build/salon-forth-sample/`, with its deterministic selection recorded in
`build/salon-forth-sample-selection.json`. The sample includes the newly enabled
single-gap rotation/ceil cases, the three largest new kernels and seeded random
new cases. All 80 dispatched at both times; **52** match at both, with **122**
matching and **38** mismatching frames out of 160. The remaining 28 sample
shaders require numerical follow-up. This does not establish render coverage
for all 1,770 shaders.

The largest remaining language/math groups are complex operations (369 sources),
extra inputs (78), random (70), memory (67), control flow (59) and media (25).
Counts overlap. `z+ z*` are the next concentrated arithmetic gap; 328 sources
have no other missing feature group after this language slice.


The existing 397 shaders were also compiled with the pre-language frontend/stack
and the installed language frontend/stack, using the same fixed trig/math library.
All emitted bytes were identical (aggregate length-prefixed SHA-256
`d232b6d2bc27c6470db46a90836144da30a73fa2796873d028581b440f2f45c3`).
Thus the trig-only image measurements still describe those kernels after the
language change. The image fixture suite now includes 32 cases, including the
runnable `examples/haiku/definitions.forth` example.
