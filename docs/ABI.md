# Fixed prototype ABI and encoding sources

Authoritative ISA input: AMD **RDNA3.5 Instruction Set Architecture Reference
Guide**, dated 23 July 2024, supplied with the prior conversation. The attachment
was recovered from the chat attachment cache; the requested `/mnt/data` path was
absent on this desktop. The PDF is not redistributed in this project. SHA-256:
`bc42e0f4a1e183521bd419914a0f28d99cdb6363d8c0384e16bd3e44f48e50b8`.

Relevant printed sections: chapter 8 SMEM; 15.1 scalar control and SOP2;
15.3.1 VOP2, tables 77-78; 15.3.2 VOP1, tables 79-80; 15.9.1 FLAT and
15.9.2 GLOBAL, tables 107 and 109. Encoding pages were inspected visually as well
as extracted. The official [AMDGPU ABI documentation](https://llvm.org/docs/AMDGPUUsage.html)
supplies ELF flags and kernel descriptor layout (ISA encodings alone do not
specify the OS dispatch ABI).

## Register contract

| Register | Meaning |
|---|---|
| entry s[0:1] | 64-bit kernarg pointer (one 64-bit output pointer) |
| entry s2 | workgroup ID x |
| s4 | saved workgroup ID multiplied by 32, before s2 is overwritten |
| s[2:3] | output pointer after scalar memory load |
| v0 | workitem ID x |
| v1 | `s4 + v0`, global invocation ID |
| v2 | global invocation ID times 4, byte offset |
| v3..v31 | temporary expression values, allocated by model-stack liveness |

First save s2 into s4 with the shift, then load s[2:3] and wait for LGKM=0.
Every output uses GLOBAL_STORE_B32 with scalar base s[2:3] and byte offset v2.
Wait for VSCNT=0 before S_ENDPGM. No scratch or LDS; no runtime calls.

VOP1: base 0x7e000000, dst<<17, opcode<<9, src[8:0].
VOP2: opcode<<25, dst<<17, vsrc1<<9, src0[8:0].
GLOBAL_STORE_B32: first DWORD 0xdc6a0000; second DWORD holds VGPR offset,
data VGPR<<8, scalar base SGPR<<16. All fields and DWORDs are little endian.

## Code object

`elf.f` and the independent `tests/oracles/code_object.py` write an AMDHSA ELF64 ET_DYN code object v5 (OSABI 64,
ABI version 3, EM_AMDGPU 224, e_flags 0x4a for gfx1151). It constructs headers,
sections, dynamic/static symbols, SysV hash, and the descriptor directly;
there is no compiled template, relocation, assembler or linker invocation.
The static symbol table is needed by the installed ROCr loader.

Descriptor: 8 kernarg bytes; zero group/private bytes; entry offset relative to
64-byte-aligned descriptor; COMPUTE_PGM_RSRC1=0xe0ac0003,
COMPUTE_PGM_RSRC2=0x84, kernel properties=0x408. These reserve 32 VGPRs,
2 user SGPRs for the kernarg pointer, enable workgroup ID x and wave32, and
use the default float modes. SGPRs through s4 are used by the shader.

The HSA host looks up `experiment.kd` and supplies this descriptor's kernel
object in an AQL packet. It allocates host fine-grained memory from a CPU
kernarg-capable region, explicitly grants GPU access, publishes the packet with
a release atomic store, rings the doorbell, and reads completion with acquire
ordering. Packet acquire/release fence scopes are SYSTEM. This memory strategy
is for experiments, not bandwidth tuning.

No AMDGPU metadata note, hidden arguments, HIP registration, debugger records,
or generic runtime argument reflection are provided. Loading through ROCr/HSA
is tested; compatibility with HIP or other consumers is not claimed. The fixed
host knows the argument size, group size, and zero scratch/LDS contract. Do not
use its launch contract with unrelated code objects. The harness rejects agents
other than gfx1151; this is not a multi-target compiler.
