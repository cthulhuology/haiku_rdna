#!/usr/bin/env python3
"""CPU-only tests for the reusable language layer and register alias liveness."""
from pathlib import Path
import subprocess
import tempfile
ROOT=Path(__file__).resolve().parents[1]


def forth(d, source):
    file=d/'test.f';file.write_text(source)
    p=subprocess.run(['sf',str(file)],cwd=ROOT,capture_output=True,text=True,timeout=10)
    assert p.returncode==0,(p.stdout,p.stderr)
    return p.stdout


def main():
    with tempfile.TemporaryDirectory(prefix='rdna-language-') as tmp:
        d=Path(tmp)
        base='''include shader_source.f
include shader_language.f
: output . ;
: resolve integer? 0= s" unsupported test token" ?err ['] output ;
'''
        cases=[
            (': 7 1 ; 7', '7'),
            (': 7 1 ; : use 7 ; use', '7'),
            (': a 1 ; : b a 2 ; : a 3 ; b a','1 2 3'),
            (': a 1 ; : b a ; : a a 2 ; a b','1 2 1'),
            (': AbC 1 2 ; abc ABC','1 2 1 2'),
            (': empty ; empty 7','7'),
            (': f ( ignored ) 1 ; \\ ignored\nf','1'),
        ]
        for source,expected in cases:
            fixture=d/'source.forth';fixture.write_text(source)
            output=forth(d,base+f'''create input 65536 allot
: test s" {fixture}" r/o open-file throw >r input 65536 r@ read-file throw
r> close-file throw input swap ['] resolve compile-shader-language ; test bye
''')
            assert ' '.join(output.split())==expected,(source,output)
        # A fresh compilation must clear the dictionary even after a thrown error.
        output=forth(d,base+''': first s" : old 1 ;" ['] resolve compile-shader-language ; first
: second s" old" ['] resolve compile-shader-language ;
: check ['] second catch -2 <> abort" definition leaked" ; check bye
''')
        failures=[';',':',': f 1',': f : g 1 ; ;',': f unknown ;',': f f ;','f : f 1 ;']
        failures += [' '.join(': d%d 1 ;'%i for i in range(513))]
        # Referencing earlier definitions can grow exponentially: bound expansion.
        failures += [': d0 1 ; '+' '.join(f': d{i} d{i-1} d{i-1} ;' for i in range(1,20))+' d19']
        failures += [': d0 1 ; '+' '.join(f': d{i} d{i-1} ;' for i in range(1,66))+' d65']
        failures += [': f '+'1 '*16385+';']
        for source in failures:
            # Use a file for long cases; SwiftForth S\" strings have line limits.
            fixture=d/'source.forth';fixture.write_text(source)
            output=forth(d,base+f'''create input 65536 allot
: test s" {fixture}" r/o open-file throw >r input 65536 r@ read-file throw
r> close-file throw input swap ['] resolve compile-shader-language ;
: check ['] test catch 0= abort" expected rejection" ." rejected" cr ; check bye
''')
            assert 'rejected' in output,(source[:80],output)
        output=forth(d,'''include rdna_asm.f
include rdna_stack.f
: check reset-stacks 6 first-temp !
6 rpush reg-new 6 = abort" return alias reused"
6 push rpeek 6 <> abort" peek changed"
rpop 6 <> abort" pop changed" reg-new 6 = abort" data alias reused"
pop drop reg-new 6 <> abort" register not released"
reset-stacks return-depth @ abort" reset failed" ." liveness passed" ; check bye
''')
        assert 'liveness passed' in output,output
    print('Language CPU: binding/redefinition, case folding, errors, limits, reset and return-stack liveness passed')

if __name__=='__main__':main()
