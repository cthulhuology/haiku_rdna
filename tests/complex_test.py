#!/usr/bin/env python3
"""Independent encoding and raw GPU tests for reusable complex emitters."""
import math
from pathlib import Path
import random
import struct
import tempfile
from math_test import ROOT, co, f32, run


def encodings(d):
    rng=random.Random(351)
    forth,assembly=[],[]
    for _ in range(100):
        r,i,a,b,c,e,w=rng.sample(range(256),7)
        forth += [f'{r} {i} {a} {b} {c} {e} rdna-cadd,',f'{r} {i} {a} {b} {c} {e} {w} rdna-cmul,']
        assembly += [f'v_add_f32_e32 v{r}, v{a}, v{c}',f'v_add_f32_e32 v{i}, v{b}, v{e}',
                     f'v_mul_f32_e32 v{r}, v{a}, v{c}',f'v_mul_f32_e32 v{w}, v{b}, v{e}',
                     f'v_sub_f32_e32 v{r}, v{r}, v{w}',f'v_mul_f32_e32 v{i}, v{a}, v{e}',
                     f'v_mul_f32_e32 v{w}, v{b}, v{c}',f'v_add_f32_e32 v{i}, v{i}, v{w}']
    source=d/'oracle.f';binary=d/'forth.bin'
    source.write_text('include rdna_asm.f\ninclude rdna_math.f\ninclude rdna_complex.f\nreset-code\n'
                      +'\n'.join(forth)+f'\n: save s" {binary}" w/o create-file throw >r code@ r@ write-file throw r> close-file throw ; save bye\n')
    run('sf',str(source));(d/'oracle.s').write_text('\n'.join(assembly))
    run('llvm-mc','-triple=amdgcn-amd-amdhsa','-mcpu=gfx1151','-filetype=obj',str(d/'oracle.s'),'-o',str(d/'oracle.o'))
    run('llvm-objcopy','--dump-section',f'.text={d/"llvm.bin"}',str(d/'oracle.o'))
    assert binary.read_bytes()==(d/'llvm.bin').read_bytes()
    print('Complex encodings: 800 instructions matched LLVM',flush=True)


def gpu(d):
    run('sf','tests/complex-kernel.f')
    count=0
    def check(op,component,inputs,expected,n=32):
        nonlocal count
        def arg(x):return f'${struct.unpack("<I",struct.pack("<f",x))[0]:08x}'
        binary,obj,output=d/'complex.bin',d/'complex.co',d/'complex.u32'
        run(str(ROOT/'complex-kernel'),str(op),str(component),*[arg(v) for v in inputs],str(binary))
        obj.write_bytes(co.pack(binary.read_bytes()))
        run(str(ROOT/'dispatch'),str(obj),str(n),str(output))
        for lane,word in enumerate(struct.unpack(f'<{n}I',output.read_bytes())):
            target=expected(lane) if callable(expected) else expected
            actual=struct.unpack('<f',struct.pack('<I',word))[0]
            if math.isnan(target):assert math.isnan(actual),(op,component,inputs,lane,actual,target)
            else:
                target_bits=struct.unpack('<I',struct.pack('<f',target))[0]
                assert word==target_bits,(op,component,inputs,lane,hex(word),hex(target_bits))
        count+=1
    def multiply(a,b,c,e):return f32(f32(a*c)-f32(b*e)),f32(f32(a*e)+f32(b*c))
    cases=[(1.,2.,3.,4.),(0.,1.,0.,1.),(-2.,.5,.25,-3.),(0.,-0.,-0.,0.),
           (1e10,1e-10,-1e-10,1e10),(1.,1.,1.,1.),(.5,-.5,.5,.5)]
    rng=random.Random(1151)
    cases += [tuple(f32(rng.uniform(-8,8)) for _ in range(4)) for _ in range(24)]
    for values in cases:
        a,b,c,e=values
        for op,result in [(0,(f32(a+c),f32(b+e))),(1,multiply(a,b,c,e))]:
            for component,target in enumerate(result):check(op,component,values,target)
    for values in [(1.,2.,3.,4.),(-2.,.5,.25,-3.)]:
        for op in [0,1]:
            for component,target in enumerate(values,2):check(op,component,values,target)
    for op in [3,4]:
        values=(.25,-.75,5.,6.);a,b,_,_=values
        result=multiply(a,b,a,b) if op==3 else multiply(a,b,b,a)
        for component,target in enumerate(result):check(op,component,values,target)
    values=(0.,.25,.5,-.5)
    for component in [0,1]:check(2,component,values,lambda lane:multiply(float(lane),.25,.5,-.5)[component],4096)
    for values in [(math.inf,1.,2.,0.),(math.nan,1.,2.,3.)]:
        a,b,c,e=values
        for op,result in [(0,(f32(a+c),f32(b+e))),(1,multiply(a,b,c,e))]:
            for component,target in enumerate(result):check(op,component,values,target)
    print(f'Complex GPU: {count} kernels passed; exact float32 results, signed zeros, input preservation, aliases and lane-varying inputs',flush=True)


if __name__=='__main__':
    with tempfile.TemporaryDirectory(prefix='rdna-complex-') as tmp:
        d=Path(tmp)
        output=run('sf','tests/complex_model_test.f')
        assert 'alias reservation passed' in output,output
        print(output.strip(),flush=True)
        encodings(d);gpu(d)
