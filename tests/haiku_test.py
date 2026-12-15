#!/usr/bin/env python3
"""Optional integration tests. Python/Pillow are tests only, not the viewer path."""
from pathlib import Path
import subprocess
import sys
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SALON = Path.home() / 'forth/haiku/salon'
OUT = ROOT / 'build/haiku'
OUT.mkdir(parents=True, exist_ok=True)
CASES = ['simple-gradient', 'minimal', 'disco-redux-12', 'untitled-141']


def run(*args):
    result = subprocess.run(args, cwd=ROOT, capture_output=True, text=True)
    if result.returncode:
        print(result.stdout, result.stderr)
        result.check_returncode()
    return result.stdout


COMPARISONS = {
    'complex-add': 'x y 0.1 0.2 z+',
    'complex-multiply': 'x 0.5 - y 0.5 - 0.2 0.3 z* 0.5 + swap 0.5 + swap',
    'complex-square': 'x y 2dup z* abs swap abs swap',
    'complex-live-alias': 'x 0.1 + y 0.2 + 2dup 0.2 0.3 z* drop drop',
    'complex-return-alias': 'x 0.1 + >r y 0.2 + 0 0.2 0.3 z* r> swap',
    'complex-definition': ': square 2dup z* ; : step square 0.1 0.2 z+ ; x 0.5 - y 0.5 - step step abs swap abs swap',
    'complex-order': '0.2 0.3 0.4 0.1 z*',

    'forth-rot': 'x y 0.25 rot',
    'forth-minus-rot': 'x y 0.25 -rot',
    'forth-ceil': 'x 0.5 - ceil y 0.5 - ceil',
    'forth-definition': ': square dup * ; x square y square',
    'forth-redefinition': ': f x ; : previous f ; : f y ; previous f',
    'forth-shadow': ': x x 0.5 * ; x y',
    'forth-return-alias': 'x 0.1 + >r y 0.2 + 0.5 * r@ r> +',
    'forth-return-definition': ': saved >r x y + r> ; x 0.5 + saved',
    'forth-push-pop': 'x 0.1 + push y 0.2 + pop',
    'trig-large-positive': 't 1000 * x 20 * + sin 0.5 * 0.5 + t 1000 * y 20 * + cos 0.5 * 0.5 +',
    'trig-large-negative': 't -1000 * x 20 * - sin 0.5 * 0.5 + t -1000 * y 20 * - cos 0.5 * 0.5 +',
    'trig-million': 'x 1000000 * sin 0.5 * 0.5 + y -1000000 * cos 0.5 * 0.5 +',
    'trig-tangent-large': 'x 100000 * t + tan abs 0.01 *',
    'math-exp': 'x exp 3 / y exp 3 /',
    'math-log': 'x log abs 8 / y negate log abs 8 /',
    'math-pow': 'x 0.5 pow y 2 ** x negate 2 pow',
    'math-tan': 'x 0.5 - tan abs y 0.5 - tan abs',
    'math-atan2': 'y 0.5 - x 0.5 - atan2 6.283185307 / 0.5 +',
    'math-atan2-alias': 'x dup y atan2 abs 4 / swap',
    'compare-order': 'x y < x y = x y >',
    'compare-inclusive': 'x y <= x y >= x y <>',
    'compare-logic': 'x 0.5 < y 0.5 > and x 0.5 < y 0.5 > or x 0.5 < not',
    'compare-alias': 'x dup y < swap y > or',
    'compare-2dup': 'x y 2dup < drop >',
    'compare-truth': '-2 0 and -2 0 or -2 not',
}
EXAMPLES = ['polar', 'exponential', 'definitions', 'complex']
for name in CASES + list(COMPARISONS) + EXAMPLES:
    source = SALON / (name + '.forth')
    if name in EXAMPLES:
        source = ROOT / 'examples/haiku' / (name + '.forth')
    if name in COMPARISONS:
        source = OUT / (name + '.forth')
        source.write_text(COMPARISONS[name] + '\n')
    native, glsl = OUT / (name + '-native.png'), OUT / (name + '-glsl.png')
    run(str(ROOT / 'haiku-rdna'), '--sample', str(source), str(native), '0.75')
    log = run(str(ROOT / 'glsl-reference'), str(source), str(glsl), '0.75')
    if 'AMD Radeon 8060S' not in log:
        raise AssertionError('reference did not use the Radeon 8060S')
    a = Image.open(native).convert('RGBA').tobytes()
    b = Image.open(glsl).convert('RGBA').tobytes()
    error = [abs(x - y) for x, y in zip(a, b)]
    assert len(a) == len(b) == 256 * 256 * 4
    assert max(error) <= 1, (name, max(error))
    print(f'{name}: 65536 pixels matched GLSL reference within {max(error)} / 255')

# CPU reference for pixel centers, bottom-to-top orientation, missing B=0, A=1.
image = Image.open(OUT / 'simple-gradient-native.png').convert('RGBA')
for y in range(256):
    for x in range(256):
        expected = ((x + .5) / 256 * 255, (255 - y + .5) / 256 * 255, 0, 255)
        actual = image.getpixel((x, y))
        assert all(abs(a - e) <= .51 for a, e in zip(actual, expected))

# Explicit strict mode rejects unsupported source and stack errors.
for text in ['x nosuchword', 'drop', 'x y x y x', ': bad nosuchword ; bad',
             ';', ': f x', ': f : g x ; ;', ': f f ;', 'r>', 'r@', 'pop',
             'x rot', 'x -rot', 'z+', 'x y z+', 'x y 0 z*',
             'exp', 'log', 'tan', 'x atan2', 'x pow']:
    bad = OUT / 'bad.forth'
    bad.write_text(text)
    result = subprocess.run([str(ROOT / 'haiku-rdna'), '--sample', str(bad), str(OUT / 'bad.png'), '.75', '--strict'],
                            cwd=ROOT, capture_output=True, text=True)
    assert result.returncode != 0, text
bad.unlink()
print('Native pixel centers, orientation, default channels and error handling passed')
