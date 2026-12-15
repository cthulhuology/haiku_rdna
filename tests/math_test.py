#!/usr/bin/env python3
"""Reusable backend tests: no haiku/model stack in the math GPU test kernels."""
import importlib.util
import math
import json
from pathlib import Path
import random
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('code_object', ROOT / 'tests/oracles/code_object.py')
co = importlib.util.module_from_spec(spec)
spec.loader.exec_module(co)


def run(*args):
    p = subprocess.run(args, cwd=ROOT, capture_output=True, text=True, timeout=20)
    if p.returncode:
        raise RuntimeError(f'{args}:\n{p.stdout}\n{p.stderr}')
    return p.stdout


def oracle(d):
    rng = random.Random(3501)
    forth, assembly = [], []
    for _ in range(100):
        a, b, c, dst = [rng.randrange(256) for _ in range(4)]
        for predicate, name in [(17, 'lt'), (18, 'eq'), (19, 'le'), (20, 'gt'), (22, 'ge'), (29, 'neq')]:
            forth += [f'{a + 256} {b} {predicate} vopc,', f'{dst} rdna-bool,']
            assembly += [f'v_cmp_{name}_f32_e32 vcc_lo, v{a}, v{b}',
                         f'v_mov_b32_e32 v{dst}, 1.0',
                         f'v_cndmask_b32_e32 v{dst}, 0, v{dst}, vcc_lo']
        for neg in [0, 1]:
            forth += [f'{dst} {a} {b} {c} {neg} v-fma,']
            assembly += [f'v_fma_f32 v{dst}, {"-" if neg else ""}v{a}, v{b}, v{c}']
        forth += [f'{dst} {a} rdna-fabs,', f'{dst} {a} rdna-fnegate,', f'{dst} {a} rdna-ceil,']
        assembly += [f'v_and_b32_e32 v{dst}, 0x7fffffff, v{a}',
                     f'v_xor_b32_e32 v{dst}, 0x80000000, v{a}',
                     f'v_ceil_f32_e32 v{dst}, v{a}']
    for target,base,offset in [(2,0,0),(104,104,-1048576),(4,6,1048575),(0,102,-4)]:
        forth.append(f'{target} {base} {offset} s-load-b64,')
        assembly.append(f's_load_b64 s[{target}:{target+1}], s[{base}:{base+1}], {offset}')
    for address,data,base,offset in [(0,1,2,0),(255,254,104,-4096),(127,0,0,4095)]:
        forth.append(f'{address} {data} {base} {offset} global-store-b32,')
        assembly.append(f'global_store_b32 v{address}, v{data}, s[{base}:{base+1}] offset:{offset}')
    src = d / 'oracle.f'
    output = d / 'forth.bin'
    src.write_text('include rdna_asm.f\ninclude rdna_math.f\nreset-code\n' + '\n'.join(forth)
                   + f'\n: save s" {output}" w/o create-file throw >r code@ r@ write-file throw r> close-file throw ; save bye\n')
    run('sf', str(src))
    (d / 'oracle.s').write_text('\n'.join(assembly))
    run('llvm-mc', '-triple=amdgcn-amd-amdhsa', '-mcpu=gfx1151', '-filetype=obj',
        str(d / 'oracle.s'), '-o', str(d / 'oracle.o'))
    run('llvm-objcopy', '--dump-section', f'.text={d / "llvm.bin"}', str(d / 'oracle.o'))
    assert output.read_bytes() == (d / 'llvm.bin').read_bytes()
    print('Math encodings: 2200+ CMP/select/FMA/math/memory instructions matched LLVM')


def glsl_emitter(d):
    # This include works in another namespace without loading haiku.f or any GPU backend.
    emitter = ROOT.parent / 'haiku/glsl_emit.f'
    src = d / 'emitter.f'
    output = d / 'expression.glsl'
    src.write_text(f'''package independent-expression
include {emitter}
public
: expression glsl-reset s" lhs" vpush s" rhs" vpush s" +" 2op glsl-text@ ;
end-package
: save s" {output}" w/o create-file throw >r expression r@ write-file throw r> close-file throw ; save bye
''')
    run('sf', str(src))
    assert output.read_text() == 'float t0 = (lhs + rhs);\n'
    print('GLSL emitter: independent expression generation passed')


def glsl_golden(d):
    run('sf', 'tests/glsl-dump.f')
    baseline=json.loads((ROOT/'tests/glsl_emit_golden.json').read_text())
    import hashlib
    for fixture in baseline['fixtures']:
        source=ROOT.parent/'haiku'/fixture['file']
        assert hashlib.sha256(source.read_bytes()).hexdigest()==fixture['source_sha256'], ('fixture source changed',fixture['file'])
        output=d/'golden.glsl'
        run(str(ROOT/'glsl-dump'),str(source),str(output))
        assert hashlib.sha256(output.read_bytes()).hexdigest()==fixture['glsl_sha256'], fixture['file']
    print('GLSL refactor: 13 legacy shader outputs remain byte-identical')


def f32(value):
    return struct.unpack('<f', struct.pack('<f', value))[0]


def gpu(d, comparisons_only=False):
    run('sf', 'tests/math-kernel.f')
    count = 0

    def check(mode, a, b, expected, n=32, exact=False):
        nonlocal count
        binary, obj, output = [d / p for p in ['math.bin', 'math.co', 'math.u32']]
        run(str(ROOT / 'math-kernel'), str(mode), a if isinstance(a, str) else repr(a),
            b if isinstance(b, str) else repr(b), str(binary))
        obj.write_bytes(co.pack(binary.read_bytes()))
        run(str(ROOT / 'dispatch'), str(obj), str(n), str(output))
        raw = output.read_bytes()
        values = struct.unpack(f'<{n}f', raw)
        words = struct.unpack(f'<{n}I', raw)
        for i, value in enumerate(values):
            target = expected(i) if callable(expected) else expected
            if exact:
                assert words[i] == (0x3f800000 if target else 0), (mode, a, b, i, hex(words[i]), target)
            assert abs(value - target) <= max(1e-7, abs(target) * 2e-6), (mode, a, b, i, value, target)
        count += 1

    functions = [lambda a,b:a<b, lambda a,b:a==b, lambda a,b:a<=b,
                 lambda a,b:a>b, lambda a,b:a>=b, lambda a,b:a!=b,
                 lambda a,b:a!=0 and b!=0, lambda a,b:a!=0 or b!=0]
    # Raw bit patterns avoid host parser/canonicalization differences. Check both
    # operand positions for all predicates, with +0/-0, infinities and two NaNs.
    patterns = [0xff800000, 0xc0000000, 0xbf800000, 0x80000000, 0,
                0x3f800000, 0x40000000, 0x7f800000, 0x7fc00001, 0xffc12345]
    for abits in patterns:
        a = struct.unpack('<f', struct.pack('<I', abits))[0]
        ar = f'${abits:08x}'
        check(8, ar, 0., float(a == 0), exact=True)
        check(20, ar, 0., float(a != 0), exact=True)
        for bbits in patterns:
            b = struct.unpack('<f', struct.pack('<I', bbits))[0]
            br = f'${bbits:08x}'
            for mode, fn in enumerate(functions):
                check(mode, ar, br, float(fn(a,b)), exact=True)
            check(18, ar, br, float(a < b), exact=True)
            check(19, ar, br, float(a < b), exact=True)
            check(22, ar, br, float(a < b), exact=True)
    check(21, 17., 47., lambda i: float(i < 47 and i != 17), 128, exact=True)
    print(f'Comparison/logic GPU: {count} kernels passed; exact float32 0/1, special values, aliases and chained lane masks')
    if comparisons_only:
        return
    for a,b in [(-2., -1.), (0., -0.), (3., 3.), (.25, -.5), (-.25, 0.)]:
        for mode, fn in enumerate(functions):
            check(mode, a, b, float(fn(a,b)))
        check(8, a, b, float(a==0))
    for mode, expected in [(12,1.), (13,0.), (14,1.), (15,0.)]:
        check(mode, 0., 1., expected)
    check(18, -2., 1., 1.)
    check(16, 0., 2048., lambda i: float(i<2048), 4096)
    check(17, 0., 7., lambda i: float(i%7), 4096)
    for a,b in [(-2.5,1.), (2.5,-1.), (-2.5,-1.), (2.5,1.), (0.,.3), (-0.,-.3), (1.,3.)]:
        a,b=f32(a),f32(b)
        expected=f32(a-f32(b*math.floor(f32(a/b))))
        check(9,a,b,expected)
    # Exact and adjacent float32 quotient boundaries, including negative dividends/divisors.
    for divisor in [.1, .3, .7, 1.5]:
        b=f32(divisor)
        for multiplier in [1,3,7]:
            value=f32(b*multiplier)
            bits=struct.unpack('<I',struct.pack('<f',value))[0]
            for offset in [-1,0,1]:
                a=struct.unpack('<f',struct.pack('<I',bits+offset))[0]
                for sign in [1,-1]:
                    x=a*sign
                    expected=f32(x-f32(b*math.floor(f32(x/b))))
                    check(9,x,b,expected)
    check(10,4.,0.,2.)
    check(11,-.25,0.,.25)
    print(f'Register-level math GPU: {count} kernels passed (comparisons, NaNs, aliases, signed modulo boundaries)')


if __name__ == '__main__':
    import argparse
    parser=argparse.ArgumentParser()
    parser.add_argument('--gpu',action='store_true')
    parser.add_argument('--comparisons-only', action='store_true',
                        help='run only the comparison/logic GPU matrix after CPU checks')
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='rdna-math-') as tmp:
        d=Path(tmp)
        oracle(d)
        glsl_emitter(d)
        glsl_golden(d)
        if args.gpu or args.comparisons_only:
            gpu(d, args.comparisons_only)
