# Annotated native shaders

`rdna-list` is a CPU-only SwiftForth debugging tool for the native Haiku frontend.
It compiles a source file and inserts Forth line comments after each original
source line to explain the terms on that line. It needs no GPU access, ROCr,
raylib, C/Python compiler, or LLVM at runtime. LLVM is an optional test oracle.

```sh
cd ~/forth/rdna35
make rdna-list
./rdna-list salon/james.forth build/james.annotated.forth --size 800 800
./rdna-list examples/haiku/definitions.forth build/definitions.annotated.forth
./rdna-list salon/james.forth build/james.annotated.forth --size 800 800 --binary build/james.bin
```

The default render dimensions are 256x256, matching deterministic sample export.
Use `--size` to match the render grid being debugged: the current viewer defaults
to 512x512 for individual files and 800x800 for slideshows. Compatibility is the
default; `--strict` rejects the same legacy substitutions as the native viewer.
`--compat` is also accepted. Generated comments report the mode, dimensions,
VGPR count, output stride and compatibility/media/grammar fallback counts.

## Reading a listing

For a source line `x 0.5 -`, the listing contains annotations of this form:

```forth
x 0.5 -
\ term x @1:1 bytes[0000005C,0000005C)
\ no instructions (compile-time stack/register operation or empty definition)
\ after: data(bottom..top)=[v3 ] return(bottom..top)=[] predicate=all branch-roots=0
\ term 0.5 @1:3 bytes[0000005C,00000064)
\ 0000005C: 7E0C02FF 3F000000  v_mov_b32_e32 v6, lit(0x3F000000)
\ after: data(bottom..top)=[v3 v6 ] return(bottom..top)=[] predicate=all branch-roots=0
\ term - @1:7 bytes[00000064,00000068)
\ 00000064: 080C0D03           v_sub_f32_e32 v6, v3, v6
\ after: data(bottom..top)=[v6 ] return(bottom..top)=[] predicate=all branch-roots=0
```

Offsets are hexadecimal byte offsets in the **final machine-code buffer**, not
ELF file offsets. Byte ranges are half-open: `[start,end)`. Source locations are
one-based line/byte-column coordinates in the original UTF-8 source, so tabs
and multibyte characters need not match editor display columns. `lit(...)`
explicitly retains an extended literal DWORD rather than hiding its byte cost
behind an inline-constant spelling. Raw DWORDs are authoritative.

Stack snapshots are compiler register aliases, not runtime float values. The
value return stack is shown separately. `predicate=all` means unconditional
side effects; `predicate=vN` identifies the active per-lane predicate register.
`branch-roots` counts additional live aliases held by branch reconciliation;
it does not enumerate those saved models.

`dup`, `swap`, inputs such as `x`, and other model operations often emit no
instructions. Math words can emit many. Inline definition calls are expansion
trees: the parent shows its full byte range, children retain their original
body-token locations, and the parent's final stack is shown after its children.
Captured earlier definition versions remain distinguishable by source location.
Parent ranges summarize children; instruction lines never duplicate their bytes.

Kernel setup/private-state initialization appears before the original source.
Output clamping, alpha multiplication, RGBA stores and completion appear after
it. Definition capture and comments do not execute shader actions, so an unused
definition has no instruction annotations until it is called.

## Preservation and limits

The tool inserts only line comments and a final line break. Original source
lines, including comments and definition bodies, are retained. Recompiling the
annotated source with the same dimensions/mode produces the same machine code.
The observer does not allocate shader registers or alter emitted instructions.
It restores previous observer callbacks after success or failure.

The decoder supports the emitted gfx1151 VOP1/VOP2/VOPC/FMA, scalar-load,
global-load/store, wait, predicate-save/restore and completion forms. This is not
a general RDNA binary disassembler. Unknown forms are explicit raw/unknown
entries, never silently presented as known instructions. Known truncated forms
throw rather than reading beyond the supplied buffer.

Annotations are bounded to 16,384 executed term events, 262,144 total saved
stack entries and expansion depths 0..64, in addition to existing source/code
limits. Exceeding a bound fails compilation before creating the listing. A
compiler error likewise produces no new listing; a pre-existing output remains
unchanged. Later file-write failures may leave a partial output. Input/output
identities are checked, including source symlink/hard-link aliases, before
writing. Output directories must already exist. The tool cannot recover a
listing for an invalid kernel in this first version and does not provide runtime
register values, GPU breakpoints or instruction stepping.

## Validation

`make listing-test` uses Python/LLVM only as independent test tools. It verifies
11 shaders with 916 instructions and a separate 166-instruction edge matrix.
Checks cover exact byte coverage/order, unchanged unobserved output, annotated
source replay, nested/captured definitions, Unicode source, control/memory/hash
paths, stack mappings, strict errors, observation limits, callback restoration,
truncation errors, unknown raw fallback and output/source alias protection.
The edge matrix reassembles the native decoder's assembly to the exact original
bytes. Shader assembly also agrees with LLVM's independent disassembly.

Reusable pieces are `rdna_disasm.f` (`rdna-decode`), `shader_listing.f`
(`compile-listing`, `write-listing`), the optional `language-before` /
`language-after` observers in `shader_language.f`, and the final-code boundary
metadata `native-prologue-bytes` / `native-term-bytes` in `haiku-rdna.f`.
Observer callbacks receive `(token-address token-length expansion-depth)` and
must consume those arguments without mutating compiler/source state.
