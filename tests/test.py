#!/usr/bin/env python3
"""CPU compiler checks; optional LLVM byte oracle and actual GPU readback."""
import argparse
import importlib.util
from pathlib import Path
import random
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('code_object', ROOT / 'tests/oracles/code_object.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def run(*args):
    return subprocess.run(args, cwd=ROOT, check=True, capture_output=True, text=True).stdout


def compile_source(directory, source):
    src, binary = directory / 'kernel.forth', directory / 'kernel.bin'
    src.write_text(source)
    run(str(ROOT / 'rdna35'), str(src), str(binary))
    return binary.read_bytes()


def cpu_tests(d):
    ramp = compile_source(d, 'gid 42 +')
    expected = [0x84048502, 0xf4040080, 0xf8000000, 0xbf89fc07, 0x4a020004,
                0x30040282, 0x7e0602ff, 42, 0x4a060701, 0xdc6a0000,
                0x00020302, 0xbc7c0000, 0xbfb00000]
    assert ramp == struct.pack('<13I', *expected), ramp.hex()
    assert compile_source(d, '\\ header\n  ( inline comment )  gid\n 42 + \\ trailing\n') == ramp
    assert compile_source(d, 'gid dup +') == compile_source(d, 'gid gid +')
    assert compile_source(d, 'gid 42 swap -') != compile_source(d, 'gid 42 -')
    # Register reuse keeps a 1000-operation expression within 32 VGPRs.
    compile_source(d, 'gid' + ' 1 +' * 1000)
    compile_source(d, '-2147483648')
    compile_source(d, '$ffffffff')
    for source in ['drop', 'gid +', '', 'gid gid', 'bye', 'include /etc/passwd',
                   '( unclosed', '4294967296', '-2147483649', '$100000000',
                   '1.0', 'gid' + ' 1' * 31]:
        (d / 'bad.forth').write_text(source)
        result = subprocess.run([str(ROOT / 'rdna35'), str(d / 'bad.forth'), str(d / 'bad.bin')],
                                cwd=ROOT, capture_output=True, text=True)
        assert result.returncode != 0, (source, result.stdout)
    elf = module.pack(ramp)
    assert elf[:9] == b'\x7fELF\x02\x01\x01\x40\x03'
    assert elf[4096:4096 + len(ramp)] == ramp
    assert struct.unpack_from('<q', elf, 448 + 16)[0] == 4096 - 448
    assert struct.unpack_from('<IIH', elf, 448 + 48) == (0xe0ac0003, 0x84, 0x408)
    # The all-Forth writer must match the independent Python ELF implementation.
    run('sf', 'tests/elf-test.f')
    forth_elf = d / 'forth.co'
    run(str(ROOT / 'elf-test'), str(forth_elf))
    assert forth_elf.read_bytes() == elf
    for bad in [b'', b'abc', bytes(65540)]:
        try:
            module.pack(bad)
        except ValueError:
            pass
        else:
            raise AssertionError('invalid code accepted')
    print('CPU: golden bytes, comments, aliases, register reuse, errors, ELF layout passed')


def oracle_tests(d):
    rng = random.Random(1151)
    forth, asm = [], []
    for _ in range(100):
        dst, left, right = [rng.randrange(256) for _ in range(3)]
        for op, name in [(37, 'v_add_nc_u32'), (38, 'v_sub_nc_u32'), (27, 'v_and_b32'),
                         (28, 'v_or_b32'), (29, 'v_xor_b32'), (3, 'v_add_f32'),
                         (4, 'v_sub_f32'), (8, 'v_mul_f32'), (11, 'v_mul_u32_u24'),
                         (15, 'v_min_f32'), (16, 'v_max_f32')]:
            forth.append(f'{dst} {left + 256} {right} {op} vop2,')
            asm.append(f'{name}_e32 v{dst}, v{left}, v{right}')
        forth += [f'{dst} {left + 256} v-mov,', f'{dst} {left + 256} 6 vop1,',
                  f'{dst} $deadbeef v-literal,']
        asm += [f'v_mov_b32_e32 v{dst}, v{left}', f'v_cvt_f32_u32_e32 v{dst}, v{left}',
                f'v_mov_b32_e32 v{dst}, 0xdeadbeef']
        for op, name in [(32, 'v_fract_f32'), (36, 'v_floor_f32'), (42, 'v_rcp_f32'),
                         (51, 'v_sqrt_f32'), (53, 'v_sin_f32'), (54, 'v_cos_f32')]:
            forth.append(f'{dst} {left + 256} {op} vop1,')
            asm.append(f'{name}_e32 v{dst}, v{left}')
    forth += ['2 130 1 24 vop2,', 's-load-output, wait-scalar,', '3 store-output, wait-stores, endpgm,']
    asm += ['v_lshlrev_b32_e32 v2, 2, v1', 's_load_b64 s[2:3], s[0:1], 0',
            's_waitcnt lgkmcnt(0)', 'global_store_b32 v2, v3, s[2:3]',
            's_waitcnt_vscnt null, 0', 's_endpgm']
    output = d / 'forth.bin'
    test = d / 'oracle.f'
    test.write_text(f'include {ROOT / "rdna35.f"}\nreset-code\n' + '\n'.join(forth)
                    + f'\ns" {output}" w/o create-file throw >r code@ r@ write-file throw r> close-file throw bye\n')
    # Top-level >r cannot span interpreted lines on SwiftForth; save in a colon word.
    text = test.read_text().replace(f's" {output}"', f': save s" {output}"').replace('close-file throw bye', 'close-file throw ; save bye')
    test.write_text(text)
    run('sf', str(test))
    assembly = d / 'oracle.s'
    assembly.write_text('\n'.join(asm))
    obj = d / 'oracle.o'
    run('llvm-mc', '-triple=amdgcn-amd-amdhsa', '-mcpu=gfx1151', '-filetype=obj', str(assembly), '-o', str(obj))
    native = d / 'llvm.bin'
    run('llvm-objcopy', '--dump-section', f'.text={native}', str(obj))
    assert native.read_bytes() == output.read_bytes()
    # Compare the complete compiler sequence too, including ABI prologue.
    assembly.write_text('''s_lshl_b32 s4,s2,5
s_load_b64 s[2:3],s[0:1],0
s_waitcnt lgkmcnt(0)
v_add_nc_u32_e32 v1,s4,v0
v_lshlrev_b32_e32 v2,2,v1
v_mov_b32_e32 v3,42
v_add_nc_u32_e32 v3,v1,v3
global_store_b32 v2,v3,s[2:3]
s_waitcnt_vscnt null,0
s_endpgm
''')
    run('llvm-mc', '-triple=amdgcn-amd-amdhsa', '-mcpu=gfx1151', '-filetype=obj', str(assembly), '-o', str(obj))
    run('llvm-objcopy', '--dump-section', f'.text={native}', str(obj))
    # Forth intentionally always uses the literal DWORD form, including small integers.
    oracle = native.read_bytes().replace(bytes.fromhex('aa02067e'), bytes.fromhex('ff02067e2a000000'))
    assert compile_source(d, 'gid 42 +') == oracle
    print('LLVM oracle: 2000+ instruction encodings and complete ramp sequence matched')


def gpu_tests(d):
    n = 4096
    cases = [('42', lambda i: 42), ('gid 42 +', lambda i: i + 42),
             ('gid 3 lshift 1 rshift', lambda i: i * 4),
             ('gid 13 u24*', lambda i: i * 13),
             ('lid', lambda i: i % 32), ('gid dup +', lambda i: 2 * i),
             ('gid 42 swap -', lambda i: (42 - i) & 0xffffffff),
             ('gid 15 and 128 or 7 xor', lambda i: ((i & 15) | 128) ^ 7),
             ('gid 7 over + swap -', lambda i: 7),
             ('gid -1 +', lambda i: (i - 1) & 0xffffffff),
             ('gid u>f $3b800000 f*', lambda i: struct.unpack('<I', struct.pack('<f', i / 256))[0]),
             ('$3f800000 $40000000 f+ $3f800000 f- $40000000 f*', lambda i: 0x40800000)]
    for source, expected in cases:
        co, out = d / 'kernel.co', d / 'output.u32'
        co.write_bytes(module.pack(compile_source(d, source)))
        run(str(ROOT / 'dispatch'), str(co), str(n), str(out))
        values = struct.unpack(f'<{n}I', out.read_bytes())
        assert values == tuple(expected(i) for i in range(n)), source
    print(f'GPU: {len(cases)} native kernels, {n} outputs each, exact readback passed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--oracle', action='store_true')
    parser.add_argument('--gpu', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='rdna35-test-') as temp:
        d = Path(temp)
        cpu_tests(d)
        if args.oracle:
            oracle_tests(d)
        if args.gpu:
            gpu_tests(d)
