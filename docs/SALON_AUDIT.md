# Salon corpus audit and next implementation priorities

This is the **initial baseline**, retained for comparison. The first reusable-math
slice now compiles 316 shaders, adds comparisons/logic/mod and fixes Salon sqrt
semantics. See [the implemented slice and updated results](REUSABLE_BACKENDS.md).

Measured on 2026-12-14 against the current gfx1151 native haiku backend.
The corpus has **2,499 distinct source files** (all different byte hashes),
referenced by 2,686 catalog rows. Counts below are by source file.

## Measured baseline

| Stage | Result |
|---|---:|
| Compiled by the actual SwiftForth native compiler | 168 / 2499 (6.7%) |
| Stopped at an unsupported word | 2327 |
| Stopped on stack underflow or more than four outputs | 4 |
| Compiled shaders rendered at both test times | 168 / 168 |
| GPU frames compared | 336 |
| Matched within one channel level at t=0.75 | 163 / 168 |
| Matched within one channel level at t=12345.5 | 147 / 168 |
| Matched at both sampled times | 147 / 168 |

All 168 compiled shaders executed successfully at both times. There were 310
matching frame comparisons and 26 comparisons exceeding tolerance, affecting
21 shaders. A match means every RGBA pixel differs by at most 1/255 per channel;
it does not establish behavior for all times or inputs.

The reference uses the existing `haiku.f` compiler on Radeon 8060S, rendering to
an offscreen RGBA8 texture with blending disabled. This preserves raw shader
alpha and avoids mistaking window compositing for a compiler difference. Both
outputs use the same 256x256 pixel-center coordinates and row orientation.

## Largest missing features

These counts overlap: most shaders need several additions together. They count
all source dependencies, beyond the first error, including definition bodies.

| Feature | Shaders using it | Only missing feature group |
|---|---:|---:|
| Local `:` / `;` definitions and redefinitions | 1936 | 125 |
| Comparisons and boolean logic | 1228 | 103 |
| `mod` | 867 | 36 |
| `atan2`, `tan`, `log`, `exp`, `ceil` | 851 | 34 |
| `pow` / `**` | 684 | 14 |
| Return stack (`>r r> r@ push pop`) | 665 | 1 |
| `rot` / `-rot` | 548 | 8 |
| Complex arithmetic (`z* z+`) | 369 | 15 |
| Tokens also absent from the GLSL vocabulary | 167 | 15 |
| Additional input words | 78 | 4 |
| `random` | 70 | 11 |
| Per-invocation memory (`@ !`) | 67 | 0 |
| `if else then` | 59 | 0 |
| Media words (stubbed in the existing backend) | 25 | 2 |

“Only missing feature group” is a lexical estimate, not promised runnable
coverage. Scope/binding, stack semantics, register pressure and numerical
behavior still need testing. In particular, `atan2` alone appears in 632 files;
`<` appears in 972 and `>` in 776. Implementing definitions without expression
coverage would leave most definition-heavy shaders blocked elsewhere.

## Confirmed behavioral gaps

1. **Square-root semantics differ.** The existing haiku backend deliberately
   computes `sqrt(abs(value))`; native currently issues plain sqrt. Diagnostic
   source `-0.25 sqrt` produces red 128 in the GLSL output and red 0 natively.
   This explains the large differences in `sea-change.forth` and
   `sea-change-redux.forth`, which take roots of expressions that become negative.
   Existing `log` and `pow` also apply abs and should preserve that convention
   when they are added. This is a language semantic choice, not an ISA defect.
2. **Sine/cosine range reduction loses compatibility for large arguments.**
   Native multiplies radians by reciprocal 2*pi, takes fract, then issues the
   cycle-based native instruction. GLSL first performs mod in radians.
   `10000000 sin .5 * .5 +` produces red 218 natively versus 243 in the reference.
   `interferences1.forth` shows this even at t=0.75 because its coordinate
   expression already creates large angles. Large-time cases such as
   `cracker-packs-by-anonymous.forth`, `rave.forth`, and `muzic-of-time.forth`
   also diverge. Wrapping the time uniform alone cannot fix coordinate-derived
   angles or arbitrary time arithmetic.
3. **Small arithmetic differences can be amplified by sensitive expressions.**
   `mbm00001.forth` and its redux exceed tolerance on a small number of pixels
   even at t=0.75. They combine division near zeros with subsequent sin/cos.
   Reciprocal approximation and range reduction are plausible contributors;
   the audit has not isolated every contributing operation. Record these as
   regression cases rather than declaring a particular fix sufficient.
4. **Strict stack/output rules differ from the legacy compatibility behavior.**
   `pink.forth` and `untitled-56.forth` leave more than four values; legacy output
   uses the first four, while native rejects them. `untitled-186.forth` starts
   with an empty-stack swap; legacy pops zero, while native rejects underflow.
   `rotating-sphere-redux-4.forth` begins with `/` before its later missing
   definitions, so underflow is its first measured failure. Decide explicitly
   whether to add a Salon compatibility mode or retain strict diagnostics.
5. **The corpus includes legacy fallback/stub behavior.** 167 files contain
   nonlocal tokens absent from the GLSL vocabulary, where the old backend emits
   zero. For example `untitled-71.forth` uses undefined `z`. Another 25 use media
   words which the GLSL backend stubs. These deserve explicit compatibility
   decisions; they should not be counted as implemented real media/shader features.

The raw report includes every mismatch, source hash, time, maximum/mean channel
error, number of pixels exceeding tolerance, and paths to native/reference PNGs.
The two diagnostic probes are retained under `build/salon-audit/probes/`.

## Recommended implementation order

1. Fix and regress the known sqrt semantics and large-angle trig behavior. Keep
   the 168 current compilations as the initial behavioral regression suite.
2. Implement local definitions with per-shader scope, inlining, and redefinition
   binding compatible with haiku (`: x x .5 - ;` must capture the older x).
   Add `rot`/`-rot` and a compile-time return stack. Values held only on that
   return stack must count as live in the register allocator.
3. Add comparisons/boolean results and GLSL-style `mod` together. They unlock
   many branch-free expressions without requiring divergent execution. Salon
   booleans are float 0/1; integer bitwise AND/OR are not equivalent. GLSL mod is
   `a - b*floor(a/b)`, not truncating integer remainder.
4. Add `atan2`, abs-based power, and the remaining math. Expand `z+`/`z*` as
   model-stack operations using existing arithmetic; this needs no new hardware
   complex instruction. Prioritize functions by whole-shader coverage, not just
   their total token count.
5. Add control flow, per-invocation memory, random and additional uniforms.
   Branches require model-stack merging and execution-mask handling; dynamic
   memory needs indexing plus a deliberate register/spill strategy. These are
   separate design steps even though the corpus counts are smaller.

Useful small source fixtures: `basic-gauss-map.forth` (definitions),
`trivial.forth` / `signal-flags-oboe.forth` (comparisons), `6-words.forth` (mod),
`untitled-43.forth` (rotations), `6-words-2.forth` (complex), and `tu-ra.forth`
(return stack). Existing large examples such as `lightdrop`, `candy`, `invaders`
and `torus` remain integration targets once their combined dependencies land.

As an illustration only, word-presence coverage would be 1,402 sources after
adding definitions, mod, rotations, power, complex operations, return stack and
comparisons; adding the remaining math after control flow raises that to 2,142.
These are **not** compile/render forecasts. Actual compilation and frame
comparison must be repeated after each implementation step.

## Reproduce and compare

```sh
cd ~/forth/rdna35
make salon-audit               # all 2499 actual compilations + static inventory
make salon-audit-render        # all compilation successes, two GPU/reference times
```

Python orchestrates this development audit; the compiler and production viewer
remain SwiftForth. CPU inventory uses stdlib only. Render comparison additionally
requires Pillow, HSA GPU access and an X11 display for the hidden reference
context. LLVM is not involved in this audit. Each renderer runs in its own
process with a timeout; no unsupported source is executed by the native host
interpreter. The GLSL oracle only receives native compilation successes, whose
source words have already passed the whitelist compiler.

Outputs: `build/salon-audit/report.md`, `audit.json`, `shaders.tsv`, compilation
log, manifest, and per-frame images/logs. To preserve a baseline before changing
features, choose a separate output directory:

```sh
make salon-audit SALON_AUDIT_FLAGS="--output build/salon-before"
# ... implement a feature ...
make salon-audit SALON_AUDIT_FLAGS="--output build/salon-after --baseline build/salon-before/audit.json"
```

`baseline-delta.json` lists newly compiling sources, compile regressions, and
added/removed/changed source files. Render mode also accepts `--times` and
`--workers`; the default two times are a near-zero case and local daytime
seconds. Source and backend hashes identify the measured baseline. Keep this
report as the initial snapshot; regenerated raw reports follow the current tree.
