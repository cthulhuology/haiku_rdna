# Validation

Recorded on 2026-12-14, Ryzen AI Max+ 395 / Radeon 8060S, ROCr 1.21,
gfx1151, wave32. LLVM oracle version: 22.1.8. SwiftForth is the same installed
runtime used by the sibling haiku project.

- `make test`: exact ramp DWORDs; line and block comments; stack aliases;
  1000-operation register reuse; negative and max uint32 literals; malformed
  input, underflow, leftover values, register exhaustion and host-word rejection;
  code-object headers, descriptor and invalid buffer-size rejection.
- `make oracle`: CPU suite plus more than 2000 emitted instructions compared
  byte-for-byte with llvm-mc / llvm-objcopy across deterministic random register
  fields. Covers all exposed arithmetic opcode families, conversion, move,
  extended literal, offset shift, load/wait, store, completion and the full ramp
  prologue/epilogue. LLVM chooses inline small constants; the ramp comparison
  accounts explicitly for the compiler's always-extended literal form.
- `make gpu-test`: CPU suite plus exact readback of every element for 12 kernels,
  4096 invocations each. Constants, multiple workgroups, local/global IDs,
  arithmetic and wraparound, subtraction order, aliases, bit operations, shifts,
  u24 multiplication, float conversion and float arithmetic.
- `python3 tools/render.py`: 65536 GPU-produced checker pixels checked against an
  independent CPU expression, then saved as portable PGM and PNG grayscale images.

GPU tests must run outside environments that hide `/dev/kfd` and render devices.
They do not silently skip. Build and encoding tests run without GPU access.
No LLVM component is called by the compiler, ELF writer, dispatch harness or demo.

Known validation limits: no race/synchronization stress, recovery after GPU
reset, IEEE exceptional-value float suite, alternate ROCr release, alternate GPU,
performance benchmark, scratch spilling, arbitrary workgroup sizes or Vulkan/
graphics interoperability. This is a functional bring-up, not a tuned backend.

The all-SwiftForth runtime and native haiku renderer have additional checks and
pixel comparison results documented in [HAIKU.md](HAIKU.md).

## Forth production build checks

`make CC=false PYTHON=false all examples run forth-gpu-test` passed after
`make clean`: all three production programs compiled from Forth, all four
integer examples were packaged by the Forth ELF writer, the ramp dispatched
through `rdna-run`, and 130 launches of 4,096 outputs passed the Forth readback
check. The compiler keeps raw binary output and adds `--elf` output.

`make native-cli-test` cross-checks four kernels at 32/256 invocations (eight
GPU launches) against CPU results. Native ELF bytes match the independent
Python writer in `tests/oracles/`; malformed counts/objects/source and invalid
compiler options fail. Existing CPU and 2,000+ LLVM encoding checks also passed.

C and Python remain useful independent oracles. Their presence does not add a
production dependency. Cleanup preserves historical `build/` reports/images.
