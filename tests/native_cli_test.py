#!/usr/bin/env python3
"""Optional CPU/Python oracles for the production all-Forth integer CLI."""
import importlib.util
from pathlib import Path
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('code_object', ROOT / 'tests/oracles/code_object.py')
oracle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(oracle)


def run(program, *args, ok=True):
    p = subprocess.run([str(ROOT / program), *map(str, args)], cwd=ROOT,
                       capture_output=True, text=True, timeout=20)
    assert (p.returncode == 0) == ok, (program, args, p.stdout, p.stderr)
    return p


with tempfile.TemporaryDirectory(prefix='forth-native-cli-') as tmp:
    d = Path(tmp)
    source, raw, elf, output = [d / name for name in ('kernel.forth', 'kernel.bin', 'kernel.co', 'output.u32')]
    cases = [('gid 42 +', lambda i: i + 42), ('42', lambda i: 42),
             ('gid dup +', lambda i: i * 2), ('gid 7 xor', lambda i: i ^ 7)]
    for text, expected in cases:
        source.write_text(text + '\n')
        run('rdna35', source, raw)
        run('rdna35', '--elf', source, elf)
        assert elf.read_bytes() == oracle.pack(raw.read_bytes()), text
        for count in (32, 256):
            run('rdna-run', elf, count, output)
            assert output.read_bytes() == struct.pack(f'<{count}I', *(expected(i) for i in range(count))), (text, count)
    for count in ('0', '-32', '33', 'nonsense', '268435488'):
        run('rdna-run', elf, count, output, ok=False)
    invalid = d / 'invalid.co'
    invalid.write_bytes(b'not ELF')
    run('rdna-run', invalid, 32, output, ok=False)
    source.write_text('unknown-word\n')
    missing = d / 'must-not-exist.co'
    run('rdna35', '--elf', source, missing, ok=False)
    assert not missing.exists()
    run('rdna35', '--bad', source, missing, ok=False)
print('Native integer CLI: ELF matches independent Python writer; 8 GPU launches match CPU; invalid inputs rejected')
