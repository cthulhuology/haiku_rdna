#!/usr/bin/env python3
"""Optional independent LLVM encoding/decoder/descriptor oracle for M0."""
from pathlib import Path
import struct
import subprocess
import tempfile
ROOT = Path(__file__).resolve().parents[1]
def run(*args):
    p = subprocess.run(list(map(str,args)), cwd=ROOT, capture_output=True, text=True, timeout=30)
    if p.returncode:
        raise RuntimeError(f'{args}:\n{p.stdout}\n{p.stderr}')
    return p.stdout

def assemble(d, source):
    (d/'oracle.s').write_text(source+'\n')
    run('llvm-mc','-triple=amdgcn-amd-amdhsa','-mcpu=gfx1151','-filetype=obj',d/'oracle.s','-o',d/'oracle.o')
    run('llvm-objcopy','--dump-section',f'.text={d/"llvm.bin"}',d/'oracle.o')
    return (d/'llvm.bin').read_bytes()

with tempfile.TemporaryDirectory(prefix='rdna-m0-') as tmp:
    d=Path(tmp)
    forth=[]; assembly=[]
    for dst,a,b in [(0,1,2),(105,104,208),(26,128,192)]:
        for word,name in [('s-add,','s_add_u32'),('s-sub,','s_sub_u32'),('s-shl,','s_lshl_b32')]:
            forth.append(f'{dst} {a} {b} {word}')
            def src(v): return f's{v}' if v<106 else str(v-128 if v<=192 else 192-v)
            assembly.append(f'{name} s{dst}, {src(a)}, {src(b)}')
        forth += [f'{dst} {a} s-mov,', f'{a} {b} s-cmp-eq,', f'{a} {b} s-cmp-lt,',
                  f'{dst} wave-mask,',f'{dst} wave-restore,',f'{dst} $12345678 s-literal,']
        assembly += [f's_mov_b32 s{dst}, {src(a)}',f's_cmp_eq_u32 {src(a)}, {src(b)}',
                     f's_cmp_lt_u32 {src(a)}, {src(b)}', f's_and_saveexec_b32 s{dst}, vcc_lo',
                     f's_mov_b32 exec_lo, s{dst}', f's_mov_b32 s{dst}, 0x12345678']
    for dst,a,b in [(0,256,105),(255,511,0),(128,384,192)]:
        for word,name in [('v-mul-lo,','v_mul_lo_u32'),('v-mul-hi,','v_mul_hi_u32')]:
            forth.append(f'{dst} {a} {b} {word}')
            assembly.append(f'{name} v{dst}, v{a-256}, {src(b)}')
        forth.append(f'{b if b<106 else 0} {dst} v-index-below,')
        assembly.append(f'v_cmp_gt_u32_e32 vcc_lo, s{b if b<106 else 0}, v{dst}')
    forth += ['flow-label flow-mark']
    assembly += ['.Lback:']
    for word,name in [('flow-jump,','s_branch'),('flow-scc0,','s_cbranch_scc0'),
                      ('flow-scc1,','s_cbranch_scc1'),('flow-execz,','s_cbranch_execz'),('flow-execnz,','s_cbranch_execnz')]:
        forth.append(f'flow-label dup {word} flow-mark 0 {word}')
        assembly += [f'{name} 0',f'{name} .Lback']
    forth += ['flow-resolve']
    modules=''.join(f'include {x}.f\n' for x in ['rdna_asm','rdna_scalar','rdna_flow','elf','hsa','rdna_compute','rdna_disasm'])
    def emit(text):
        (d/'emit.f').write_text('empty\n'+modules+'reset-code flow-reset\n'+text+f'''
: dump
   s" {d/'forth.bin'}" w/o create-file throw >r code@ r@ write-file throw r> close-file throw
   ." ASM-BEGIN" cr code@ begin dup while
      2dup rdna-decode >r type cr r@ /string r> drop
   repeat 2drop ." ASM-END" cr ; dump bye
''')
        log=run('sf',d/'emit.f')
        return (d/'forth.bin').read_bytes(),log.split('ASM-BEGIN\n')[1].split('ASM-END')[0]
    raw,decoded=emit('\n'.join(forth))
    assert raw==assemble(d,'\n'.join(assembly)), 'instruction/branch oracle mismatch'
    assert raw==assemble(d,decoded), decoded
    count=len(decoded.strip().splitlines())
    for kind in [0,1]:
        raw,decoded=emit(f'{kind} compute-code 2drop')
        assert '<unknown' not in decoded and '.long' not in decoded,decoded
        assert raw==assemble(d,decoded), decoded
        # Both loads and stores are textually bracketed by mask/restore, with
        # unsigned bounds; this complements canaries (which cannot detect reads).
        mask=decoded.index('s_and_saveexec_b32 s27')
        restore=decoded.index('s_mov_b32 exec_lo, s26')
        for name in ['global_load_b32','global_store_b32']:
            for line in decoded.splitlines():
                if name in line:
                    assert mask<decoded.index(line)<restore
        count+=len(decoded.strip().splitlines())
        (d/'kernel.s').write_text('.amdgcn_target "amdgcn-amd-amdhsa--gfx1151"\n.rodata\n.amdhsa_kernel experiment\n'
            '.amdhsa_user_sgpr_kernarg_segment_ptr 1\n.amdhsa_system_sgpr_workgroup_id_x 1\n'
            '.amdhsa_system_sgpr_workgroup_id_y 1\n.amdhsa_next_free_vgpr 16\n'
            '.amdhsa_next_free_sgpr 28\n.amdhsa_wavefront_size32 1\n.amdhsa_kernarg_size 128\n.end_amdhsa_kernel\n')
        run('llvm-mc','-triple=amdgcn-amd-amdhsa','-mcpu=gfx1151','-filetype=obj',d/'kernel.s','-o',d/'kd.o')
        run('llvm-objcopy','--dump-section',f'.rodata={d/"kd.bin"}',d/'kd.o')
        kd=(d/'kd.bin').read_bytes()
        assert struct.unpack_from('<I',kd,8)[0]==128
        assert struct.unpack_from('<I',kd,52)[0]==0x184
        assert struct.unpack_from('<H',kd,56)[0]==0x408
    print(f'M0 oracle: {count} instructions/branches and decoded add/scale kernels match LLVM; Y/kernarg descriptor fields match LLVM')
