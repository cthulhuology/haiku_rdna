#!/usr/bin/env python3
"""Test-only CPU/LLVM/GPU oracles for native transcendental emitters."""
import math
from pathlib import Path
import random
import struct
import tempfile

from math_test import ROOT, co, f32, run


def encodings(d):
    rng = random.Random(3512)
    forth, asm = [], []
    for _ in range(100):
        dst, a, b = [rng.randrange(256) for _ in range(3)]
        for word, instruction in [('exp2', 'exp'), ('log2', 'log')]:
            forth.append(f'{dst} {a} rdna-{word},')
            asm.append(f'v_{instruction}_f32_e32 v{dst}, v{a}')
        for op, name in [(65, 'lt_i32'), (24, 'u_f32')]:
            forth.append(f'{a+256} {b} {op} vopc,')
            asm.append(f'v_cmp_{name}_e32 vcc_lo, v{a}, v{b}')
    source, binary = d/'oracle.f', d/'forth.bin'
    source.write_text('include rdna_asm.f\ninclude rdna_math.f\nreset-code\n'
                      + '\n'.join(forth) + f'\n: save s" {binary}" w/o create-file throw >r code@ r@ write-file throw r> close-file throw ; save bye\n')
    run('sf', str(source))
    (d/'oracle.s').write_text('\n'.join(asm))
    run('llvm-mc', '-triple=amdgcn-amd-amdhsa', '-mcpu=gfx1151', '-filetype=obj',
        str(d/'oracle.s'), '-o', str(d/'oracle.o'))
    run('llvm-objcopy', '--dump-section', f'.text={d/"llvm.bin"}', str(d/'oracle.o'))
    assert binary.read_bytes() == (d/'llvm.bin').read_bytes()
    print('400 EXP/LOG/quadrant/NaN instructions matched LLVM', flush=True)


def gpu(d):
    run('sf', 'tests/math-kernel.f')
    count = 0
    worst = {}

    def check(mode, a, b, expected, tolerance=3e-6):
        nonlocal count
        def arg(x):
            return x if isinstance(x, str) else f'${struct.unpack("<I", struct.pack("<f", x))[0]:08x}'
        binary, obj, output = d/'math.bin', d/'math.co', d/'math.u32'
        run(str(ROOT/'math-kernel'), str(mode), arg(a), arg(b), str(binary))
        obj.write_bytes(co.pack(binary.read_bytes()))
        try:
            run(str(ROOT/'dispatch'), str(obj), '32', str(output))
        except RuntimeError as error:
            raise AssertionError((mode, a, b)) from error
        values = struct.unpack('<32f', output.read_bytes())
        for value in values:
            if math.isnan(expected):
                assert math.isnan(value), (mode, a, b, value, expected)
            elif math.isinf(expected):
                assert value == expected, (mode, a, b, value, expected)
            else:
                assert math.isfinite(value), (mode, a, b, value, expected)
                error = abs(value-expected)
                assert error <= tolerance * max(1., abs(expected)), (mode, a, b, value, expected, error)
                worst[mode] = max(worst.get(mode, 0), error)
                if expected == 0 and mode == 31:
                    assert math.copysign(1, value) == math.copysign(1, expected), (a, b, value, expected)
        count += 1

    for a in [-80., -10., -1., -0., 0., .125, 1., 2., 10., 80.]:
        check(23, a, 0., 2**f32(a))
        check(25, a, 0., math.exp(f32(a)), 8e-6)
    for a in [1e-20, .001, .125, .5, 1., 2., 10., 1e20]:
        check(24, a, 0., math.log2(f32(a)))
        check(26, a, 0., math.log(f32(a)))
    for a in [.125, .5, 1., 2., 10.]:
        for b in [-3., -.5, 0., .5, 3.]:
            check(27, a, b, a**b)
    for a in [-100., -7., -math.pi, -1., -.01, -0., 0., .01, 1., math.pi, 7., 100.]:
        a=f32(a)
        check(28, a, 0., math.sin(a), 2e-5)
        check(29, a, 0., math.cos(a), 2e-5)
        check(30, a, 0., math.tan(a), 3e-5)
    for y in [-10., -1., -0., 0., .125, 1., 10.]:
        for x in [-10., -1., -0., 0., .125, 1., 10.]:
            check(31, y, x, math.atan2(y,x), 6e-7)
    rng=random.Random(1151)
    for _ in range(48):
        y,x=[f32(rng.uniform(-100,100)) for _ in range(2)]
        check(31,y,x,math.atan2(y,x),6e-7)
        check(32,y,0.,math.atan(y),6e-7)
    for x in [-math.inf, -1., -0., 0., 1., math.inf]:
        for y in [-math.inf, math.inf]:
            check(31, y, x, math.atan2(y,x),6e-7)
            check(31, x, y, math.atan2(x,y),6e-7)
    for mode in [23,24,25,26,28,29,30,32]:
        check(mode,'$7fc12345',0.,math.nan)
    for mode in [24,26]:
        check(mode,-1.,0.,math.nan)
        check(mode,0.,0.,-math.inf)
        check(mode,'$80000000',0.,-math.inf)
        check(mode,'$7f800000',0.,math.inf)
    for mode in [23,25]:
        check(mode,'$7f800000',0.,math.inf)
        check(mode,'$ff800000',0.,0.)
    check(31,'$7fc12345',1.,math.nan)
    check(31,1.,'$ffc12345',math.nan)
    print(f'Transcendental GPU: {count} kernels passed; worst atan2 absolute error {worst[31]:.3g}', flush=True)


if __name__ == '__main__':
    with tempfile.TemporaryDirectory(prefix='rdna-transcendental-') as tmp:
        d=Path(tmp)
        encodings(d)
        gpu(d)
