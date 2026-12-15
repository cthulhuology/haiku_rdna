#!/usr/bin/env python3
"""Run the checker kernel and save a 256x256 PGM and PNG images. No imaging libraries."""
from pathlib import Path
import struct
import zlib
import subprocess

root = Path(__file__).resolve().parents[1]
build = root / 'build'
build.mkdir(exist_ok=True)
subprocess.run(['make', 'rdna35', 'dispatch'], cwd=root, check=True)
subprocess.run([str(root / 'rdna35'), str(root / 'examples/checker.forth'), str(build / 'checker.bin')], check=True)
import importlib.util
spec = importlib.util.spec_from_file_location('code_object', root / 'tests/oracles/code_object.py')
reference = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reference)
pack = reference.pack
(build / 'checker.co').write_bytes(pack((build / 'checker.bin').read_bytes()))
subprocess.run([str(root / 'dispatch'), str(build / 'checker.co'), '65536', str(build / 'checker.u32')], check=True)
values = struct.unpack('<65536I', (build / 'checker.u32').read_bytes())
expected = tuple(255 * (((i >> 4) ^ (i >> 12)) & 1) for i in range(65536))
assert values == expected, 'GPU checker image differs from reference'
(build / 'checker.pgm').write_bytes(b'P5\n256 256\n255\n' + bytes(values))
# Encode GPU grayscale samples directly as PNG using the standard library.
def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
pixels = bytes(values)
rows = b''.join(b'\0' + pixels[y * 256:(y + 1) * 256] for y in range(256))
png = b'\x89PNG\r\n\x1a\n'
png += chunk(b'IHDR', struct.pack('>IIBBBBB', 256, 256, 8, 0, 0, 0, 0))
png += chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b'')
(build / 'checker.png').write_bytes(png)
print(build / 'checker.png')
