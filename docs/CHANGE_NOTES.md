# Change notes

## 2026-12-14 — Native Haiku resolution, scaling and numeric-token fixes

This entry records the current rendering changes together with the compiler fix
found while comparing `james.forth`. The most recent update changed window
management and presentation; it retained the higher render resolutions and the
compiler corrections from the preceding update.

### Visible behavior

Previously, every native shader ran on a fixed 256x256 grid. A slideshow enlarged
that image to an 800x800 window. GLSL evaluated the shader at the window's actual
resolution, so fine patterns and sharp transitions could differ substantially.

The first resolution fix tied compute dimensions to the window and enabled
resizing. On this system's tiling window manager, that allowed the viewer to
become much larger than its requested size. The latest update separates the
render grid from the display window and restores fixed-size window hints.

| Mode | Default render grid | Requested window |
| --- | --- | --- |
| Single source file | 512x512 | 256x256 |
| Salon slideshow | 800x800 | 800x800 |
| PNG sample export | 256x256 | No window |

`--size width height` changes the render grid or exported image size, independently
of the interactive window. `DrawTexturePro` scales the rendered image to the
window. F11 fullscreen in slideshow mode also scales that image; it does not
increase the compute grid. The render grid stays fixed while the viewer runs.
Mouse inputs remain normalized to the display window.

The smaller fixed window and independent render grid are the changes in the
latest update. No Gaussian blur, new texture filter, multisample antialiasing or
supersampling/averaging pass was added. Texture filtering remains at raylib's
default nearest-neighbor setting. A higher-resolution render scaled down to a
smaller window is not an averaging antialiasing pass with this filtering mode.

### Coordinate and dispatch corrections retained

- The native prologue supports rectangular render dimensions instead of assuming
  a 256x256 grid. Coordinates use pixel centers: `(column + 0.5)/width` and
  `(row + 0.5)/height`.
- Quotient/remainder correction prevents reciprocal rounding from putting a
  row's last pixel into the following row. Refined coordinate division prevents
  exact fractions such as 0.5 from drifting across `floor` or comparison edges.
- GPU allocation and dispatch round up to complete wave32 groups. Extra lanes
  have private padded records; the host reads only the visible image pixels.
- Readback and vertical row flipping use the render width and height. The
  original 256x256 prologue remains for existing fixtures.

### `james.forth` correction retained

The source defines a word named `7`. SwiftForth's numeric recognition takes
precedence, so the GLSL path treats later `7` tokens as literals. The native
language layer previously expanded the definition instead. That changed the
expression and left two output color components where GLSL left three.

The bounded language compiler now recognizes numeric tokens before looking up
source-defined words. This corrected the major visual discrepancy independently
of the resolution change. The correction is in `shader_language.f`; it does not
execute shader text through the host interpreter.

### Validation and remaining differences

The resolution tests passed at 1x1, 31x3, 257x259, 803x601, 800x800 and 1920x1080.
At 803x601, a fine-grid shader matched GLSL exactly and a private-memory shader
matched within 1/255 per channel. A live X11 test verified scaling through
517x389 and 641x257 window sizes while compute remained 800x800, including
retaining the working kernel after an invalid source edit.

At 800x800, `james.forth` has 724 of 640,000 pixels (0.113125%) differing from
GLSL by more than 1/255. Some remaining differences reach 255. Repeated complex
powers are sensitive to float rounding and compiler FMA choices; exact parity
has not been established. The regression explicitly requires fewer than 0.2%
of pixels to differ by more than 1/255. Random hashes can also amplify tiny
cross-compiler coordinate differences, so arbitrary-resolution hash image parity
is not claimed.

The existing 40 image comparisons, slideshow integration tests, language tests
and six audit-tool tests passed. These results do not constitute a new full
Salon image audit or a performance benchmark.

### Build and use

Native viewer builds now write `haiku-rdna.next` and atomically replace
`haiku-rdna` through the Makefile. An already-running viewer keeps its old image;
restart it to use the new executable.

```sh
cd ~/forth/rdna35
make haiku-rdna
./haiku-rdna salon 1
./haiku-rdna salon/james.forth
./haiku-rdna salon/james.forth --size 800 800
```

The existing compatibility default and `--strict` flag are unchanged by these
rendering updates. See [Haiku usage and validation](HAIKU.md).

## 2026-12-14 — Forth-only production builds and cleanup

The default `make` now builds `rdna35`, `rdna-run` and `haiku-rdna` from
SwiftForth. The integer compiler adds `--elf`, using the shared `elf.f` writer;
`rdna-run` uses `hsa.f` to dispatch integer-ABI code objects. `make examples`
and `make run` no longer invoke Python packaging or the C dispatcher. Raw
`.bin` emission and the existing native Haiku CLI remain available.

The independent C dispatcher and Python ELF writer moved to `tests/oracles/`.
Topology/image utilities moved to `tools/`. Their references and test targets
were updated; these remain optional validation tools. ROCr, system GPU drivers,
SwiftForth, and raylib/bindings for the viewer remain installed dependencies.

Cleanup removes generated executables and Python caches while preserving the
historical `build/` audit evidence, sources, Salon symlink and editor recovery
files. `clean-tests` removes test artifacts only; deleting results requires the
explicit `clean-results` target. See [the build guide](BUILDING.md).

Verified a fresh build, four example ELF objects, native ramp dispatch and the
130-launch Forth test with `CC=false PYTHON=false`. Independent checks passed:
eight native CLI launches against CPU results and the Python ELF writer,
12 C-oracle GPU kernels with 4,096 outputs each, 2,000+ integer LLVM instruction
checks, 2,200+ math encodings, and 13 unchanged legacy GLSL outputs. The rebuilt
viewer also exported `james.forth` at 800x800 successfully.

## 2026-12-14 — Native annotated shader listings

Added the CPU-only SwiftForth program `rdna-list`. It preserves source lines
and adds comments showing each executed token's final code range, raw DWORDs,
RDNA assembly and resulting data/return register stacks. Inline definitions are
expanded with original body locations; setup and output code have their own
sections. `--size`, `--strict`/`--compat` and optional `--binary` output match the
native compiler's selected mode and dimensions.

The language layer now has optional before/after action observers and captures
body-token locations. Disabled observers preserve normal compilation; the
annotation wrapper restores hooks after errors. The Haiku compiler exposes
setup/body boundaries, and `rdna_disasm.f` decodes the emitted instruction subset
without LLVM at runtime. Limits and remaining debugging gaps are documented in
[SHADER_DEBUGGING.md](SHADER_DEBUGGING.md).

Validation: 11 shaders / 916 shader instructions plus 166 edge-case encodings
agree with LLVM. Tests verify exact coverage, unchanged unobserved machine code,
annotated-source replay, expansion/stack mapping, bounds/error cleanup and source
alias protection. Shared language, CPU, integer LLVM and math-encoding checks
also passed. No debugger, breakpoints or runtime value inspection was added.
