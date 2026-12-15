# Reusable complex arithmetic

Native Haiku supports `z+` and `z*`, matching its existing GLSL pair convention:

```forth
( ar ai br bi -- real imaginary )
```

The topmost input is the second operand's imaginary component. The resulting
imaginary component is topmost too. This order supports the common `2dup z*`
complex-square idiom, inline definitions and saved value-return-stack aliases.
No GPU stack or GPU calls are introduced.

## Register-level library

Load `rdna_asm.f`, `rdna_math.f`, then `rdna_complex.f`. The last module owns no
allocator, language, ABI, code-object writer or runtime. Other projects can use
it without loading Haiku:

| Emitter | Host register stack effect |
|---|---|
| `rdna-cadd,` | `( dst-real dst-imag ar ai br bi -- )` |
| `rdna-cmul,` | `( dst-real dst-imag ar ai br bi work -- )` |

All arguments are plain VGPR indices. Both outputs and any scratch register must
be distinct from each other and all inputs. Inputs may alias each other, allowing
squaring or shared real/imaginary components. The caller must obey this register
contract and declare sufficient resources in its kernel descriptor. Inputs are
preserved. Neither helper changes EXEC or VCC.

Addition emits `(ar+br, ai+bi)`. Multiplication emits:

```
real = float32(float32(ar*br) - float32(ai*bi))
imag = float32(float32(ar*bi) + float32(ai*br))
```

It reuses one work VGPR for the second product of each component. The six
instructions are separate MUL/SUB/ADD operations with explicit float32 rounding;
there is no implicit FMA contraction. Finite normal inputs, signed zeros and
ordinary instruction-level NaN/Inf behavior are tested. NaN payload propagation,
signaling exceptions and denormal-mode behavior are not specified here. There is
no scaled-overflow/underflow algorithm or special repair of complex infinities.
These helpers do not implement complex division, logarithm or transcendental
functions.

## Paired-stack lowering

`rdna_stack.f` adds `lower-pair-binary ( scratch-count emitter-xt -- )`. It requires
four model values, reserves 0..6 scratch registers and both outputs while all
inputs remain live, then invokes the emitter with:

```forth
( dst-real dst-imag ar ai br bi scratch... -- )
```

Finally it replaces the four inputs with the two result registers. Values below
the inputs and on the value return stack remain protected by the existing
liveness scan. Haiku uses zero scratch registers for `z+` and one for `z*`.
Underflow and register exhaustion fail explicitly. The 32-VGPR and 64-KiB code
limits remain unchanged; no spill mechanism is added.

## Try an example

```sh
cd ~/forth/rdna35
make haiku-rdna
./haiku-rdna examples/haiku/complex.forth
```

The example uses inline words, complex squaring/addition and three unrolled
Julia-style steps, then maps the squared magnitude to color. It also runs through
the existing GLSL frontend for test comparison.

## Validation

`make complex-test` runs a CPU model-liveness check, compares 800 emitted
instructions with LLVM, then dispatches **154 raw GPU kernels**. The numeric
oracle independently rounds every component product/sum to float32 and checks
result bits exactly (NaNs by classification). Cases include random signed
operands, i*i, squaring/shared-component register aliases, cancellation, signed
zero, input preservation and 4096 lane-varying results. The kernels load no
Haiku frontend or stack allocator.

`make haiku-test` now covers 40 fixtures/examples. Seven new fixtures specifically
exercise complex component order, multiplication, squaring, live aliases,
return-stack values and nested definition expansion. The new complex example
also matches GLSL within one channel level. Malformed sources with too few
complex operands fail explicitly. Existing independent math/language tests and
13 legacy GLSL output goldens pass.

The 2,499-source compile audit under `build/salon-complex/` reports **2,098
compiling**, **328 newly compiling** and **zero compile regressions** relative to
`build/salon-forth/`. The 389 unsupported sources, 8 stack-underflow cases and
4 excess-RGBA cases remain explicitly reported.

All 1,770 previously compiling shaders emit byte-identical machine code after
the complex library/adapter addition. Aggregate length-prefixed code SHA-256:
`9341b0089d6e5a20efc854f84a212787fbdbcd2ed834dce5072664666d356196`.
This preserves the applicability of their earlier numerical audits; it does not
turn their known mismatches into passes.

All **328** newly compiling shaders ran at t=0.75 and t=12345.5 under
`build/salon-complex-new-render/`, with no dispatch or reference-render failures.
**194** match GLSL within one channel level at both times. There are **465**
matching and **191** mismatching frames out of **656**; the remaining **134**
shaders need numerical follow-up. This is the complete 328-source delta, rather
than a claim of full render validation for all 2,098 compiling shaders. Mesa can
fuse/reassociate multiplication expressions while this library preserves
intermediate rounding. Long complex iterations and threshold comparisons can
amplify small differences, alongside previously documented trig/division gaps.
Passing the sampled frames does not prove agreement for every input or time.
