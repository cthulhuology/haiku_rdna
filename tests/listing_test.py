#!/usr/bin/env python3
"""CPU-only annotation regression suite. LLVM is an independent test oracle."""
from pathlib import Path
import re
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MODULES = ['rdna_asm.f', 'rdna_stack.f', 'rdna_kernel.f', 'shader_source.f',
           'shader_language.f', 'rdna_math.f', 'rdna_complex.f', 'rdna_control.f',
           'rdna_random.f', 'haiku_state.f', 'haiku-rdna.f']
INSTRUCTION = re.compile(r'^\\\s+([0-9A-F]{8}):\s+([0-9A-F]{8})(?:\s+([0-9A-F]{8}))?\s+(.+)$', re.M)


def run(*args, ok=True):
    p = subprocess.run(list(map(str, args)), cwd=ROOT, capture_output=True, text=True, timeout=45)
    assert (p.returncode == 0) == ok, (args, p.stdout, p.stderr)
    return p.stdout + p.stderr


def assemble(folder, name, text):
    assembly, obj, binary = [folder / (name + suffix) for suffix in ('.s', '.o', '.bin')]
    assembly.write_text(text + '\n')
    run('llvm-mc', '-triple=amdgcn-amd-amdhsa', '-mcpu=gfx1151', '-filetype=obj', assembly, '-o', obj)
    run('llvm-objcopy', '--dump-section', f'.text={binary}', obj)
    return obj, binary.read_bytes()


with tempfile.TemporaryDirectory(prefix='rdna-list-test-') as tmp:
    d = Path(tmp)
    baseline_source = d / 'baseline.f'
    baseline = d / 'baseline'
    baseline_source.write_text('empty\n' + ''.join(f'include {name}\n' for name in MODULES) + f'''
create input 65536 allot
: main
   true native-permissive !
   3 argv integer? 0= abort" width" native-width !
   4 argv integer? 0= abort" height" native-height !
   1 argv r/o open-file throw >r input 65536 r@ read-file throw r> close-file throw
   input swap compile-native-haiku
   2 argv w/o create-file throw >r code@ r@ write-file throw r> close-file throw bye ;
' main 'main ! PROGRAM {baseline} bye
''')
    run('sf', baseline_source)
    cases = {
        'aliases': 'x .5 - dup >r y swap + r> drop',
        'definitions': ': a x ; : b a y + ; : a y ; b a',
        'nested': ': sq dup * ; : f sq sq ; x f y f',
        'control': 'x .5 < if y >r x else x >r y then r> +',
        'state': 'x .5 < if y 0 ! else x 0 ! then 0 @ random',
        'complex': 'x y 2dup z* z+ abs',
        'math': 'x y atan2 sin exp log floor ceil fract 2 pow tan',
        'compat': 'unknown x ; : unfinished y',
        'empty': '\\ Only a comment, no terms.\n',
        'unicode': ': 波 x sin ; 波 y\n',
        'james': (ROOT / 'salon/james.forth').read_text(),
    }
    instruction_count = 0
    for name, text in cases.items():
        source = d / (name + '.forth'); source.write_text(text)
        listing, raw, expected, replay = [d / (name + ext) for ext in ('.annotated.forth', '.bin', '.expected', '.replay')]
        width, height = (803, 601) if name in ('control', 'state', 'math', 'james') else (256, 256)
        run(ROOT / 'rdna-list', source, listing, '--size', width, height, '--binary', raw)
        run(baseline, source, expected, width, height)
        assert raw.read_bytes() == expected.read_bytes(), name  # observer never changes code
        run(baseline, listing, replay, width, height)
        assert raw.read_bytes() == replay.read_bytes(), name  # added comments preserve shader semantics
        annotated = listing.read_text()
        matches = INSTRUCTION.findall(annotated)
        assert matches and '<unknown-' not in annotated and '<reserved-source:' not in annotated, annotated
        machine = bytearray(); native_asm = []
        for offset, first, second, assembly in matches:
            assert int(offset, 16) == len(machine), (name, offset, len(machine))
            machine += struct.pack('<I', int(first, 16))
            if second:
                machine += struct.pack('<I', int(second, 16))
            native_asm.append(assembly)
        assert machine == raw.read_bytes(), name  # exact coverage, no duplicate parent bytes
        raw_asm = '.text\n' + '\n'.join(f'.long 0x{word:08x}' for (word,) in struct.iter_unpack('<I', machine))
        obj, _ = assemble(d, 'raw', raw_asm)
        disassembly = run('llvm-objdump', '-d', '--mcpu=gfx1151', obj)
        llvm_asm = [line.split('//')[0].strip() for line in disassembly.splitlines() if '// ' in line]
        assert len(llvm_asm) == len(native_asm), (name, disassembly)
        # LLVM can canonicalize inline constants/extended literals on assembly.
        # Assemble both textual decoders and compare those canonical encodings.
        _, ours = assemble(d, 'ours', '\n'.join(native_asm))
        _, theirs = assemble(d, 'theirs', '\n'.join(llvm_asm))
        assert ours == theirs, (name, '\n'.join(native_asm), disassembly)
        instruction_count += len(matches)
        if name in ('definitions', 'nested', 'unicode'):
            assert 'definition expansion:' in annotated
        if name == 'aliases':
            assert 'no instructions' in annotated and 'return(bottom..top)=[v' in annotated
        if name == 'control':
            assert 'predicate=v' in annotated and 'branch-roots=' in annotated
    bad = d / 'bad.forth'; output = d / 'must-not-exist.forth'
    for source in ('x unknown', 'drop', 'x if y', 'x ' + 'x drop ' * 9000):
        bad.write_text(source)
        log = run(ROOT / 'rdna-list', bad, output, '--strict', ok=False)
        if len(source) > 60000:
            assert 'annotation event limit' in log, log
        assert not output.exists()
    bad.write_text('x ' * 256 + ': keep ; ' + 'keep ' * 1100)
    assert 'annotation stack snapshot limit' in run(ROOT / 'rdna-list', bad, output, ok=False)
    assert not output.exists()
    # Exercise decoder register/offset/literal extremes beyond typical shaders.
    matrix = []
    for destination, left, right in [(0, 0, 1), (255, 254, 255), (127, 64, 32)]:
        for op in [1, 3, 4, 8, 11, 15, 16, 24, 25, 27, 28, 29, 37, 38]:
            matrix.append(f'{destination} {left+256} {right} {op} vop2,')
        for op in [1, 6, 7, 32, 34, 36, 37, 39, 42, 51, 53, 54]:
            matrix.append(f'{destination} {left+256} {op} vop1,')
        for op in [17, 18, 19, 20, 22, 24, 29, 65]:
            matrix.append(f'{left+256} {right} {op} vopc,')
        for bits in [0, 1, 0xffffffff, 0x3f000000, 0x3f800000, 0xdeadbeef]:
            matrix.append(f'{destination} ${bits:08x} v-literal,')
        matrix += [f'{destination} {left} {right} 0 0 v-fma,',
                   f'{destination} {left} {right} 255 -1 v-fma,']
    for code in [0, 104, 106, 107, 124, 125, 126, 127, 128, 192, 193, 208, 240, 241, 242, 243, 244, 245, 246, 247]:
        matrix.append(f'0 {code} v-mov,')
    for destination, base, offset in [(0, 0, -1048576), (104, 104, 1048575), (2, 6, 0), (4, 0, -4)]:
        matrix += [f'{destination} {base} {offset} s-load-b32,', f'{destination} {base} {offset} s-load-b64,']
    for address, data, base, offset in [(0, 255, 104, -4096), (255, 0, 0, 4095), (127, 128, 2, 0)]:
        matrix += [f'{address} {data} {base} {offset} global-store-b32,',
                   f'{data} {address} {base} {offset} global-load-b32,']
    matrix += ['wait-scalar, wait-loads, wait-stores, save-write-exec, restore-write-exec, endpgm,']
    matrix_source, matrix_raw = d / 'matrix.f', d / 'matrix.raw'
    matrix_source.write_text('empty\ninclude rdna_asm.f\ninclude rdna_disasm.f\nreset-code\n' + '\n'.join(matrix) + f'''
: dump
   s" {matrix_raw}" w/o create-file throw >r code@ r@ write-file throw r> close-file throw
   ." ASSEMBLY-BEGIN" cr code@ begin dup while
      2dup rdna-decode >r type cr r@ /string r> drop
   repeat 2drop ." ASSEMBLY-END" cr ; dump bye
''')
    matrix_log = run('sf', matrix_source)
    matrix_asm = matrix_log.split('ASSEMBLY-BEGIN\n')[1].split('ASSEMBLY-END')[0]
    _, matrix_bytes = assemble(d, 'matrix', matrix_asm)
    raw_matrix = matrix_raw.read_bytes()
    differences = [(i, raw_matrix[i:i+8].hex(), matrix_bytes[i:i+8].hex()) for i in range(min(len(raw_matrix),len(matrix_bytes))) if raw_matrix[i] != matrix_bytes[i]]
    assert matrix_bytes == raw_matrix, (len(raw_matrix),len(matrix_bytes),differences[:12],matrix_asm)
    matrix_count = len(matrix_asm.strip().splitlines())
    # Exact path collisions must fail before touching the source or listing.
    saved = bad.read_bytes()
    run(ROOT / 'rdna-list', bad, bad, ok=False)
    run(ROOT / 'rdna-list', bad, output, '--binary', bad, ok=False)
    run(ROOT / 'rdna-list', bad, output, '--binary', output, ok=False)
    assert bad.read_bytes() == saved and not output.exists()
    alias = d / 'source-alias.forth'; alias.symlink_to(bad)
    assert 'same file' in run(ROOT / 'rdna-list', bad, alias, ok=False)
    alias.unlink()
    import os
    os.link(bad, alias)
    assert 'same file' in run(ROOT / 'rdna-list', bad, alias, ok=False)
    assert 'same file' in run(ROOT / 'rdna-list', bad, output, '--binary', alias, ok=False)
    assert bad.read_bytes() == saved
    check = d / 'check.f'
    check.write_text('empty\n' + ''.join(f'include {name}\n' for name in MODULES) + '''
include rdna_disasm.f
include shader_listing.f
create words 8 allot
: truncated words 4 rdna-decode 2drop drop ;
: check
   false native-permissive !
   s" drop" ['] compile-listing catch 0= abort" expected compile error" 2drop
   language-before @ language-after @ or abort" observers leaked after failure"
   $7e0c02ff words l! 1 words 4 + l!
   ['] truncated catch 0= abort" missing literal truncation error"
   $f4000000 words l!
   ['] truncated catch 0= abort" missing wide truncation error"
   $ffffffff words l! words 4 rdna-decode 4 <> abort" unknown length"
   s" .long 0xFFFFFFFF" compare abort" unknown instruction fallback"
; check bye
''')
    run('sf', check)
print(f'Listings: {len(cases)} shaders, {instruction_count} shader instructions and {matrix_count} edge-case encodings match LLVM; exact byte coverage,')
print('uninstrumented/recompiled-source parity, expansion mapping, stacks, strict/limit errors and observer cleanup passed')
