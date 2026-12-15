#!/usr/bin/env python3
"""Wrap native Forth bytes in a relocation-free AMDHSA v5 ELF; stdlib only.

No assembler, linker, LLVM bindings, HIP compiler, or generated template.
Layout/descriptor: https://llvm.org/docs/AMDGPUUsage.html
The fixed ABI reserves 32 VGPRs, 5 SGPRs, wave32, one pointer kernarg.
"""
import argparse
import struct
from pathlib import Path


def pack(code):
    if not code or len(code) % 4 or len(code) > 65536:
        raise ValueError('code must contain 1..16384 DWORDs')
    align = lambda n, a: (n + a - 1) & -a
    text = 4096
    dynamic = align(text + len(code), 4096)
    names = ['', '.dynstr', '.dynsym', '.hash', '.rodata', '.text', '.dynamic', '.shstrtab', '.symtab']
    strings = b'\0experiment\0experiment.kd\0'
    shstrings = b'\0'
    name_offsets = [0]
    for name in names[1:]:
        name_offsets.append(len(shstrings))
        shstrings += name.encode() + b'\0'
    # Offset == virtual address; three page-aligned load segments.
    str_off, sym_off, hash_off, kd_off = 288, 320, 392, 448
    sym = bytes(24) + struct.pack('<IBBHQQ', 1, 0x12, 3, 5, text, len(code))
    sym += struct.pack('<IBBHQQ', 12, 0x11, 0, 4, kd_off, 64)
    # One SysV hash bucket: symbol 1 -> symbol 2 -> end.
    hash_table = struct.pack('<6I', 1, 3, 1, 0, 2, 0)
    kd = bytearray(64)
    struct.pack_into('<I', kd, 8, 8)  # kernarg_size
    struct.pack_into('<q', kd, 16, text - kd_off)
    struct.pack_into('<IIH', kd, 48, 0xe0ac0003, 0x84, 0x408)
    dyn = b''.join(struct.pack('<qQ', k, v) for k, v in
                   [(6, sym_off), (11, 24), (5, str_off), (10, len(strings)), (4, hash_off), (0, 0)])
    shstr_off = dynamic + len(dyn)
    shoff = align(shstr_off + len(shstrings), 8)
    data = bytearray(shoff + len(names) * 64)
    ident = b'\x7fELF\x02\x01\x01\x40\x03' + bytes(7)  # AMDHSA v5 = ABI version 3
    data[:64] = struct.pack('<16sHHIQQQIHHHHHH', ident, 3, 224, 1, 0, 64, shoff, 0x4a,
                            64, 56, 4, 64, len(names), 7)
    segments = [(1, 4, 0, 512, 4096), (1, 5, text, len(code), 4096),
                (1, 6, dynamic, len(dyn), 4096), (2, 6, dynamic, len(dyn), 8)]
    for i, (kind, flags, offset, size, alignment) in enumerate(segments):
        struct.pack_into('<IIQQQQQQ', data, 64 + i * 56, kind, flags, offset, offset,
                         offset, size, size, alignment)
    sections = [(0, 0, 0, 0, 0, 0, 0, 0, 0),
                (3, 2, str_off, str_off, len(strings), 0, 0, 1, 0),
                (11, 2, sym_off, sym_off, len(sym), 1, 1, 8, 24),
                (5, 2, hash_off, hash_off, len(hash_table), 2, 0, 4, 4),
                (1, 2, kd_off, kd_off, 64, 0, 0, 64, 0),
                (1, 6, text, text, len(code), 0, 0, 256, 0),
                (6, 3, dynamic, dynamic, len(dyn), 1, 0, 8, 16),
                (3, 0, 0, shstr_off, len(shstrings), 0, 0, 1, 0),
                (2, 0, 0, sym_off, len(sym), 1, 1, 8, 24)]
    for i, section in enumerate(sections):
        struct.pack_into('<IIQQQQIIQQ', data, shoff + i * 64, name_offsets[i], *section)
    for offset, content in [(str_off, strings), (sym_off, sym), (hash_off, hash_table),
                            (kd_off, kd), (text, code), (dynamic, dyn), (shstr_off, shstrings)]:
        data[offset:offset + len(content)] = content
    return bytes(data)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('binary', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    args.output.write_bytes(pack(args.binary.read_bytes()))
