#!/usr/bin/env python3
"""Focused control/state/uniform/compatibility checks against GLSL and CPU."""
from pathlib import Path
import math
import struct
import subprocess
import tempfile
from PIL import Image
from math_test import ROOT, run

CASES={
 'compat-stray-semicolon':('x ; y',['--compat']),
 'compat-open-body':(': incomplete x',['--compat']),
 'compat-attached-semicolon':(': incomplete 2; incomplete x y',['--compat']),
 'if-else':('x 0.5 < if y else 1 y - then',[]),
 'if-only':('x x 0.5 < if 1 swap - then',[]),
 'nested':('x 0.5 < if y 0.5 < if 0.2 else 0.4 then else 0.8 then',[]),
 'branch-alias':('x y over 0.5 < if swap 0.1 + swap else 0.2 + then',[]),
 'branch-definition':(': choose if y else x then ; x 0.5 > choose',[]),
 'memory':('x 0 ! y 1 ! 0 @ 1 @',[]),
 'memory-wrap':('0.2 -1 ! 0.4 17 ! 15 @ 1 @',[]),
 'memory-dynamic':('x 16 * floor dup y swap ! @',[]),
 'memory-branch':('0.2 0 ! x 0.5 < if y 0 ! else 0.8 0 ! then 0 @',[]),
 'memory-nested':('0.1 0 ! x 0.5 < if y 0.5 < if 0.4 0 ! then else 0.8 0 ! then 0 @',[]),
 'memory-branch-load':('x 0 ! x 0.5 > if 0.8 0 ! else 0 @ 0.5 * 0 ! then 0 @',[]),
 'memory-initial':('0 @ 15 @',['--memory']+[str(i/20) for i in range(16)]),
 'uniforms':('mx my dt',['--mx','.2','--my','.7','--dt','.1']),
 'buttons':('buttons 8 / 0 button 2 button',['--buttons','5']),
 'random':('random random random',[]),
 'random-conditional':('x 0.5 < if random drop then random',[]),
 'random-memory':('random 0 ! 0 @ random',[]),
 'sample-stub':('x y sample',[]),
 'bw-stub':('x y bwsample',[]),
 'audio-stub':('x audio y',[]),
 'compat-underflow':('x +',['--compat']),
 'compat-empty':('+',['--compat']),
 'compat-excess':('x y 0.3 0.8 0.2',['--compat']),
 'compat-unknown':('unknown-salon-token x',['--compat']),
 'compat-whitelist':(': harmless bye ; harmless x',['--compat']),
 'compat-return':('r> x r@',['--compat']),
}


def encodings(d):
    import random
    rng=random.Random(1151)
    forth=[];assembly=[]
    for _ in range(100):
        target,address=[rng.randrange(256) for _ in range(2)]
        base=rng.randrange(53)*2;offset=rng.randrange(-4096,4096)
        forth.append(f'{target} {address} {base} {offset} global-load-b32,')
        assembly.append(f'global_load_b32 v{target}, v{address}, s[{base}:{base+1}] offset:{offset}')
        sgpr=rng.randrange(106);offset=rng.randrange(-1048576,1048576)
        forth.append(f'{sgpr} {base} {offset} s-load-b32,')
        assembly.append(f's_load_b32 s{sgpr}, s[{base}:{base+1}], {offset}')
        no,yes=[rng.randrange(256) for _ in range(2)]
        forth.append(f'{target} {address} {no} {yes} rdna-select,')
        assembly += [f'v_cmp_neq_f32_e32 vcc_lo, 0, v{address}',f'v_cndmask_b32_e32 v{target}, v{no}, v{yes}, vcc_lo']
    forth += ['save-write-exec,','restore-write-exec,','wait-loads,']
    assembly += ['s_and_saveexec_b32 s6, vcc_lo','s_mov_b32 exec_lo, s6','s_waitcnt vmcnt(0)']
    binary=d/'forth.bin';source=d/'oracle.f'
    source.write_text('include rdna_asm.f\ninclude rdna_math.f\nreset-code\n'+'\n'.join(forth)
                      +f'\n: save s" {binary}" w/o create-file throw >r code@ r@ write-file throw r> close-file throw ; save bye\n')
    run('sf',str(source));(d/'oracle.s').write_text('\n'.join(assembly))
    run('llvm-mc','-triple=amdgcn-amd-amdhsa','-mcpu=gfx1151','-filetype=obj',str(d/'oracle.s'),'-o',str(d/'oracle.o'))
    run('llvm-objcopy','--dump-section',f'.text={d/"llvm.bin"}',str(d/'oracle.o'))
    assert binary.read_bytes()==(d/'llvm.bin').read_bytes()
    print('Feature encodings: 403 instructions matched LLVM',flush=True)


def main():
    output=run('sf','tests/feature-encodings.f')
    assert 'Control CPU reset' in output,output
    with tempfile.TemporaryDirectory(prefix='rdna-features-') as tmp:
        d=Path(tmp);encodings(d);count=0;numeric_differences=[]
        for name,(text,options) in CASES.items():
            source=d/(name+'.forth');source.write_text(text+'\n')
            for time in ['0.75','12345.5']:
                native=d/'native.png';reference=d/'reference.png'
                run(str(ROOT/'haiku-rdna'),'--sample',str(source),str(native),time,*options)
                log=run(str(ROOT/'salon-reference'),str(source),str(reference),time,*options)
                assert 'AMD Radeon 8060S' in log
                a=Image.open(native).convert('RGBA').tobytes();b=Image.open(reference).convert('RGBA').tobytes()
                error=max(abs(x-y) for x,y in zip(a,b))
                if name == 'random-conditional' and error>1:
                    numeric_differences.append((name,time,error))
                else:
                    assert error<=1,(name,time,error)
                count+=1
        # Return-stack branches have correct per-lane merges independently of the
        # legacy GLSL compiler, whose return-model is not snapshotted per branch.
        source=d/'return-phi.forth';source.write_text('x >r y 0.5 < if r> 0.1 + >r else r> 0.2 + >r then r>')
        native=d/'return.png';run(str(ROOT/'haiku-rdna'),'--sample',str(source),str(native),'.75')
        image=Image.open(native).convert('RGBA')
        for row in range(256):
            y=(255-row+.5)/256
            for x in [0,63,127,191,255]:
                expected=min(1,(x+.5)/256+(.1 if y<.5 else .2))*255
                assert abs(image.getpixel((x,row))[0]-expected)<=.51,(x,row,image.getpixel((x,row)),expected)
        for text in ['else','then','x if x','x if 1 else 1 else 2 then','x if 1 then',
                     'x if 1 >r then','@','!','random unknown-salon-token','x y 1 1 1']:
            source=d/'bad.forth';source.write_text(text)
            p=subprocess.run([str(ROOT/'haiku-rdna'),'--sample',str(source),str(d/'bad.png'),'.75','--strict'],cwd=ROOT,capture_output=True,text=True,timeout=10)
            assert p.returncode!=0,(text,p.stdout)
        # A conditional hash must advance only the selected lanes. Compare its
        # state progression with independent first/second dispatches. GLSL may
        # contract the same hash differently in conditional contexts.
        progression={}
        for name,text in [('first','random'),('second','random drop random'),
                          ('conditional','x 0.5 < if random drop then random')]:
            source=d/(name+'.forth');source.write_text(text)
            output=d/(name+'.png')
            run(str(ROOT/'haiku-rdna'),'--sample',str(source),str(output),'.75')
            progression[name]=Image.open(output).convert('RGBA')
        for row in range(256):
            for column in range(256):
                expected=progression['second' if column<128 else 'first'].getpixel((column,row))
                assert progression['conditional'].getpixel((column,row))==expected
        # Identical source/arguments must reset per-invocation random state.
        source=d/'repeat.forth';source.write_text('random random random')
        run(str(ROOT/'haiku-rdna'),'--sample',str(source),str(d/'one.png'),'.75')
        run(str(ROOT/'haiku-rdna'),'--sample',str(source),str(d/'two.png'),'.75')
        assert (d/'one.png').read_bytes()==(d/'two.png').read_bytes()
    print(f'Features: {count-len(numeric_differences)}/{count} GLSL images matched; return-stack phi, strict errors, guarded random advancement and deterministic reset passed')
    print('Recorded contextual random/GLSL differences:',numeric_differences)

if __name__=='__main__':main()
