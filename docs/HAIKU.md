# Native SwiftForth haiku backend

This path runs the same source files as `~/forth/haiku`, with no haiku GLSL
shader compilation. All compiler, code-object construction, host dispatch and
presentation logic is SwiftForth. It reuses the sibling `raylib.f`, `ffi.f` and
`curl.f/pkg.f` dependency bootstrap; no custom C shim or Python subprocess is
used by the executable. The installed ROCr shared library still owns GPU
allocation, code loading, queue creation and signals. Direct KFD is future work.

## Run existing haikus

```sh
cd ~/forth/haiku
make native
./haiku-rdna salon/minimal.forth
./haiku-rdna salon/simple-gradient.forth
./haiku-rdna salon/disco-redux-12.forth
./haiku-rdna salon/untitled-141.forth
./haiku-rdna salon 1                 # one second per shader
./haiku-rdna --show                 # Salon, eight seconds per shader
```

Or build directly in `~/forth/rdna35` with `make haiku-rdna` and supply a source
path. No host C compiler or Python is required by this target. `sf`/`sf64`,
`libraylib.so`, system libdrm, and `/opt/amd/lib/libhsa-runtime64.so` are used on
this machine. The HSA library path in `hsa.f` is currently installation-specific.
The sibling bindings and package manager are expected under `~/forth`.

The single-file viewer requests a fixed 256x256 window; directory slideshows
request 800x800. These restore the original native viewer sizes. Rendering stays
at 512x512 for single files and 800x800 for slideshows, scaled into the window.
The fixed-size hints prevent tiling window managers from enlarging the viewer. Both target 60 FPS
and reload the current source when its modification time changes. A compiler
error during reload keeps the previous working kernel. Modtime resolution is
one second, matching the current raylib file API.

Compatibility mode is now the viewer default (including sample export).
Use `--strict` to reject legacy substitutions; `--compat` remains an explicit
alias for the default. The compiler modules and audit tools retain their own
strict defaults. Substitutions are reported in the console; successful compilation
does not guarantee a numerical match with GLSL.

`salon` in this project is a relative symlink to `../haiku/salon`. Directory
handling is copied from Haiku: `catalog.tsv` rank order first, deduplicated by
filename, then any additional `.forth` files in raylib directory order. Missing
catalog entries are ignored. The playlist has the same 4,096-file / 512 KiB
path-pool bounds. An empty directory reports an error. Failed compiles are
reported and skipped moving forward; an entirely unplayable playlist reports
an error after one pass. Single-file errors still fail the command.

Controls match Haiku: Right/N advances, Left/P goes back, Space pauses automatic
advance (animation continues), F11 toggles fullscreen, and Q/Escape exits.
Fullscreen scales the rendered texture to the screen without changing compute dimensions. Mouse coordinates are
normalized to the current window size. Dwell must be positive and defaults to
eight seconds; `--show` defaults to the linked `salon` directory.

The historical single-file positional argument remains a frame count. For
bounded directory runs, use `--frames`:

```sh
./haiku-rdna salon/minimal.forth 100
./haiku-rdna salon 1 --frames 180
./haiku-rdna salon 1 --strict
make slideshow-test
```

`slideshow-test` exercises catalog order, deduplication, extras, wraparound,
UTF-8/spaced paths, default compatibility, strict skipping, all-invalid/empty
directories, argument errors, and existing file/sample modes on the GPU.
Keyboard controls are reused from Haiku; the automated test does not synthesize
keyboard input. URL fetching and Haiku's batch `--samples` command are not
implemented by the native viewer; `--sample` exports one deterministic image.

Save deterministic samples without opening a window:

```sh
./haiku-rdna --sample salon/minimal.forth /tmp/minimal-native.png 0.75
./haiku-rdna --sample salon/minimal.forth /tmp/minimal-800.png 0.75 --size 800 800
```

The time parameter is seconds. Interactive `t` follows the existing haiku runner:
local seconds since midnight, including fractional seconds. Sample mode uses the
supplied fixed time. Samples remain 256x256 by default; `--size width height`
sets the offscreen render dimensions independently of the interactive window size. Pixels use `(column + 0.5)/width`
and `(row + 0.5)/height`; `y=0` is the bottom of the
image. Image export and texture upload flip rows so the display matches raylib.

## Native shader contract

The compute shader runs wave32 on gfx1151, one invocation per pixel. It writes
four float32 values per pixel. Channels follow the bottom-to-top stack order
used by `haiku.f`: R, G, B, A. Missing RGB components default to zero, missing
alpha to one. The GPU clamps each channel to [0,1] and premultiplies RGB by alpha.
The host converts these samples to RGBA8 and calls raylib's `UpdateTexture`.
Raylib displays that texture with its regular renderer. Its built-in presentation
shaders still use the platform GL chain; the haiku itself runs as native RDNA.

The output buffer is host-accessible memory, followed by a CPU float-to-byte
conversion and texture upload. This is a functional adapter, not zero-copy GL/HSA
interop. It synchronizes once per frame before reading the samples. Sample PNGs
contain the raw premultiplied shader output; a window framebuffer can additionally
blend this alpha against its background, as in the existing haiku viewer.

Supported words:

- Inputs/constants: `x y t pi`; decimal float literals such as `2`, `.5`, `1e-3`.
- Stack: `dup drop swap over 2dup rot -rot`.
- Value return stack: `>r r> r@ push pop`.
- Inline definitions: `: name ... ;`, including redefinitions and primitive shadowing.
- Arithmetic: `+ - * / min max negate abs mod`.
- Complex: `z+ z*`, consuming two `(real imaginary)` pairs and returning one.
- Comparisons/logic: `= <> < <= > >= and or not` (float32 0/1 results).
- Math: `sin cos tan exp log sqrt floor ceil fract atan2 pow **`.
- Control flow: `if else then`, with matching data/return stack depths at joins.
- State: `@ ! random`; inputs `mx my dt buttons button`.
- Fixed legacy media stubs: `sample bwsample audio`.
- Line and parenthesized comments at token boundaries.

Everything on the model stack is a float32 value. `/` uses the native reciprocal
approximation followed by multiplication; sine and cosine convert radians to
cycles after a fused float32 radian remainder before issuing native instructions.
Exact GLSL/IEEE behavior
for exceptional inputs and large arguments is not promised. The tests compare
bounded finite inputs; local-midnight time can lose phase precision for very
large values, as float32 arithmetic does in the existing renderer too.

With `--strict`, unknown words, stack underflow and excess output channels
fail explicitly. Compatibility mode applies the documented substitutions;
register exhaustion is always an error. Real textures/audio, inverse sine/cosine and hyperbolic functions remain
unimplemented; media words currently match the legacy fixed stubs.
The existing GLSL backend remains the option for the full Salon corpus. In
particular `lightdrop`, `candy`, `invaders` and `torus` are not claimed to work.
Canvas dimensions are compile-time constants in the native prologue. Set
`native-width` and `native-height` before `compile-native-haiku`; reusable
compiler callers default to 256x256. The viewer sets these from its render dimensions.
Dimensions must be 1..16384, with at most 11,184,800 visible pixels to keep
the padded 96-byte-per-invocation output below the HSA adapter's 1 GiB limit.

## Implementation

- `haiku-rdna.f`: float model-stack compiler using the native assembler, with
  v3/v4/v5 reserved for x/y/t and temporaries starting at v6.
- `elf.f`: direct relocation-free AMDHSA v5 ELF writer in Forth, tested byte-for-
  byte against the independent Python writer for the integer kernel ABI.
- `hsa.f`: SwiftForth FFI bindings and allocation/loader/AQL/signal lifecycle.
  HSA eight-byte handle structs have the single-integer-register SysV ABI, so
  they pass as cells. Queue/packet layout checks use the installed HSA headers.
- `build-haiku.f`: turnkey executable, live reload, time uniform, readback,
  image export and raylib presentation using the existing struct-aware FFI.

The Haiku kernarg area is now 96 bytes: output pointer at 0; float32 time,
delta time, mouse x/y and button mask at 8..24; initial memory values at 32..95.
The descriptor enables the kernarg pointer and workgroup-ID x. Scalar s5 loads
uniforms; s6 is reserved for guarded writes. Output stride is 16 bytes without
scratch, or 96 bytes for private memory/random state.
The original integer compiler keeps its eight-byte kernarg / four-byte stride.

The single-producer packet publisher uses a naturally aligned 32-bit Forth
`L!` on x86_64 to publish header+setup together. x86 store ordering supplies the
release ordering before the HSA doorbell call; this is not a portable weak-
memory implementation. Signal readback uses ROCr's acquire operation. Sequential
launches wait for completion, and the queue ring is tested beyond wraparound.
A ten-second host deadline terminates the process on missing completion rather
than freeing memory still in use by the GPU.

SwiftForth loads foreign libraries with RTLD_GLOBAL. On this installation,
ROCr's bundled older libdrm can interpose symbols used by Mesa and force software
presentation. `hsa.f` loads system libdrm/libdrm_amdgpu first. The final viewer
was verified using both HSA gfx1151 compute and Radeon 8060S/radeonsi presentation
in the same process.

## Verification

```sh
cd ~/forth/rdna35
make test                    # CPU checks, including byte-identical Forth ELF
make oracle                  # optional LLVM instruction encoding comparisons
make forth-gpu-test          # all-Forth: 130 launches x 4096 exact integer results
make haiku-test               # optional Python/Pillow + existing GLSL oracle
```

On 2026-12-14, all four haikus above were rendered at t=0.75 and compared across
all 65536 RGBA pixels with the existing `haiku.f` compiler through raylib on the
Radeon 8060S. `minimal` and `simple-gradient` matched exactly; the other two
had a maximum per-channel error of 1/255. The integration test also checks pixel
centers, row orientation, default channels and rejected source. The source and
sample outputs remain under `build/haiku/` for inspection. Python, Pillow, GLSL
and LLVM occur only in tests or legacy tools, not the native viewer path.

A 100-frame animated run and a 240-frame live-edit run passed. The latter tested
an invalid word (last good kernel retained), a corrected source (reloaded), and
continued hardware presentation. These checks establish functional compatibility
for this subset, not full Salon coverage or performance parity.

The reusable-library split, new operation semantics, and updated 316-source
baseline coverage measurement and the new 397-source compile result are documented in [REUSABLE_BACKENDS.md](REUSABLE_BACKENDS.md).


The next math slice adds `exp log tan atan2 pow **`, implemented in the reusable
RDNA math module. `log` keeps Salon's `log(abs(x))` convention, and `pow`/`**`
use `pow(abs(base),exponent)`. Atan2 consumes `( y x -- angle )`, in radians.
Use `make transcendental-test` for raw numeric GPU/LLVM checks. `make haiku-test`
also compares six new math fixtures to GLSL, including input-alias preservation.
See REUSABLE_BACKENDS.md for domains, register requirements and precision limits.


Two runnable native math examples are included:

```sh
./haiku-rdna examples/haiku/polar.forth
./haiku-rdna examples/haiku/exponential.forth
```

They combine atan2/radius and exp/pow/log respectively, and are also checked by
`make haiku-test` against the existing GLSL frontend.


Current trig and Forth semantics, expansion limits, measured numerical regressions
and 1,770-source compile coverage are in [TRIG_FORTH.md](TRIG_FORTH.md).
Try `./haiku-rdna examples/haiku/definitions.forth` for inline words and saved
return-stack values.


Complex `z+ z*` support raises compile coverage to 2,098 Salon shaders.
Try `./haiku-rdna examples/haiku/complex.forth`. See [COMPLEX.md](COMPLEX.md) for
pair order, numerical limitations and validation.


Control flow, per-pixel scratch, random state and viewer inputs are implemented.
Strict mode compiles **2,314/2,499** sources; explicit `--compat` compiles all
**2,499**, including reported zero/stack/grammar fallbacks. Media support remains
the legacy fixed stubs. The new 96-byte argument layout, dynamic readback stride,
CLI options, tests and numerical limitations are in [CONTROL_STATE.md](CONTROL_STATE.md).
The original integer ABI remains unchanged.

## Render-resolution and scaling validation

`make resolution-test` checks pixel centers and row boundaries at 1x1, 31x3,
257x259, 803x601, 800x800 and 1920x1080. Fine-grid output matches GLSL exactly
at 803x601; private-memory output matches within 1/255. Native random output is
deterministic, but hash colors can amplify tiny coordinate/compiler differences;
arbitrary-resolution random/GLSL image equality is not claimed.

The host rounds dispatch/allocation up to complete wave32 groups and reads only
visible pixels. Tail lanes have private padded output records. No partial-wave
write can escape the allocation. Coordinate splitting corrects reciprocal
quotient estimates at row boundaries and refines pixel-center division.
The original 256x256 prologue is retained for existing oracle fixtures.

A live X11 test changes the test window through rectangular dimensions and
verifies that compute dimensions stay fixed while the image scales. A broken
source edit retains the working shader. This test isolates only its own window from the
tiling window manager. Fullscreen also scales the existing texture.
Texture filtering remains unchanged; no Gaussian blur, supersampling or MSAA
was added. Larger render dimensions increase dispatch, CPU readback and upload work;
60 FPS is a target, not a measured performance guarantee.

`james.forth` also exposed numeric-token precedence: SwiftForth recognizes `7`
as a literal even when the source defines a word named `7`. The bounded language
compiler now follows that behavior. At 800x800, 724 of 640,000 pixels still differ
from GLSL by more than 1/255, with a maximum difference of 255 in those pixels.
Repeated complex powers amplify float/FMA boundary differences. The regression
test explicitly permits fewer than 0.2% differing pixels; this is not exact parity.
