#!/usr/bin/env python3
"""Fused float32-period reduction tests; GLSL image checks live in haiku_test."""
import ctypes
import math
import struct
import tempfile
from math_test import ROOT, co, f32, run

libm=ctypes.CDLL('libm.so.6')
libm.fmaf.argtypes=[ctypes.c_float]*3
libm.fmaf.restype=ctypes.c_float

def bits(x): return struct.unpack('<I',struct.pack('<f',x))[0]
def value(x): return struct.unpack('<f',struct.pack('<I',x))[0]

def main():
    run('sf','tests/math-kernel.f')
    tau=value(0x40c90fdb); inverse=value(0x3e22f983)
    inputs={bits(f32(x)) for x in [-1e20,-1e10,-12345.5,-1e-10,-0.,0.,1e-10,12345.5,1e10,1e20]}
    for k in [-1000000,-65536,-1,1,65536,1000000]:
        b=bits(f32(k*tau))
        inputs.update(b+offset for offset in [-1,0,1])
    count=0
    with tempfile.TemporaryDirectory(prefix='rdna-trig-') as tmp:
        from pathlib import Path
        d=Path(tmp)
        for word in sorted(inputs):
            x=value(word)
            product=f32(x*inverse)
            q=product if product==0 else f32(math.floor(product))
            remainder=libm.fmaf(-q,tau,x)
            cycle=f32(remainder*inverse)
            phase=cycle-math.floor(cycle)
            for mode,expected in [(33,remainder),(28,math.sin(phase*2*math.pi)),(29,math.cos(phase*2*math.pi))]:
                binary=d/'math.bin'; obj=d/'math.co'; output=d/'math.u32'
                run(str(ROOT/'math-kernel'),str(mode),f'${word:08x}','0.',str(binary))
                obj.write_bytes(co.pack(binary.read_bytes()))
                run(str(ROOT/'dispatch'),str(obj),'32',str(output))
                words=struct.unpack('<32I',output.read_bytes())
                if mode==33:
                    assert all(w==bits(remainder) for w in words),(hex(word),words[0],hex(bits(remainder)))
                else:
                    assert all(abs(value(w)-expected)<2e-6 for w in words),(mode,x,value(words[0]),expected)
                count+=1
    print(f'Large-angle trig: {count} GPU kernels passed; fused remainders bit-exact against libm fmaf')

if __name__=='__main__':main()
