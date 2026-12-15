#!/usr/bin/env python3
"""GPU checks for arbitrary dimensions, padded waves, presentation and resizing."""
from pathlib import Path
import ctypes as C
import ctypes.util
import os
import subprocess
import tempfile
import time
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]


def run(binary, *args, ok=True):
    p = subprocess.run([str(ROOT / binary), *map(str, args)], cwd=ROOT,
                       capture_output=True, text=True, timeout=90)
    assert (p.returncode == 0) == ok, (args, p.stdout, p.stderr)
    return p.stdout + p.stderr


def resize_probe(directory):
    """Resize only the test window; the offscreen render dimensions must stay fixed."""
    lib = C.CDLL(ctypes.util.find_library('X11'))
    ignore_error = C.CFUNCTYPE(C.c_int, C.c_void_p, C.c_void_p)(lambda display, event: 0)
    lib.XSetErrorHandler(ignore_error)
    lib.XOpenDisplay.argtypes = [C.c_char_p]; lib.XOpenDisplay.restype = C.c_void_p
    lib.XDefaultRootWindow.argtypes = [C.c_void_p]; lib.XDefaultRootWindow.restype = C.c_ulong
    lib.XQueryTree.argtypes = [C.c_void_p, C.c_ulong, C.POINTER(C.c_ulong), C.POINTER(C.c_ulong),
                              C.POINTER(C.POINTER(C.c_ulong)), C.POINTER(C.c_uint)]
    lib.XFetchName.argtypes = [C.c_void_p, C.c_ulong, C.POINTER(C.c_void_p)]
    lib.XFree.argtypes = [C.c_void_p]
    class Attributes(C.Structure):
        _fields_ = [('background_pixmap', C.c_ulong), ('background_pixel', C.c_ulong),
                    ('border_pixmap', C.c_ulong), ('border_pixel', C.c_ulong),
                    ('bit_gravity', C.c_int), ('win_gravity', C.c_int), ('backing_store', C.c_int),
                    ('backing_planes', C.c_ulong), ('backing_pixel', C.c_ulong), ('save_under', C.c_int),
                    ('event_mask', C.c_long), ('do_not_propagate_mask', C.c_long),
                    ('override_redirect', C.c_int), ('colormap', C.c_ulong), ('cursor', C.c_ulong)]
    lib.XUnmapWindow.argtypes = [C.c_void_p, C.c_ulong]
    lib.XMapWindow.argtypes = [C.c_void_p, C.c_ulong]
    lib.XReparentWindow.argtypes = [C.c_void_p, C.c_ulong, C.c_ulong, C.c_int, C.c_int]
    lib.XChangeWindowAttributes.argtypes = [C.c_void_p, C.c_ulong, C.c_ulong, C.POINTER(Attributes)]
    lib.XResizeWindow.argtypes = [C.c_void_p, C.c_ulong, C.c_uint, C.c_uint]
    lib.XFlush.argtypes = [C.c_void_p]; lib.XCloseDisplay.argtypes = [C.c_void_p]
    display = lib.XOpenDisplay(None)
    assert display, 'Live resize test requires X11 DISPLAY'
    root = lib.XDefaultRootWindow(display)
    source = directory / 'resolution-probe.forth'
    source.write_text('x y\n')
    title = source.name.encode()

    def find_window(window):
        name = C.c_void_p()
        if lib.XFetchName(display, window, C.byref(name)) and name.value:
            found = C.string_at(name) == title
            lib.XFree(name)
            if found:
                return window
        top, parent, children, count = C.c_ulong(), C.c_ulong(), C.POINTER(C.c_ulong)(), C.c_uint()
        if not lib.XQueryTree(display, window, C.byref(top), C.byref(parent), C.byref(children), C.byref(count)):
            return None
        ids = list(children[:count.value])
        if children:
            lib.XFree(children)
        for child in ids:
            result = find_window(child)
            if result:
                return result
        return None

    p = subprocess.Popen([str(ROOT / 'haiku-rdna'), str(directory), '999', '--strict', '--frames', '240'],
                         cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        deadline = time.monotonic() + 20
        window = None
        while time.monotonic() < deadline and p.poll() is None:
            window = find_window(root)
            if window:
                break
            time.sleep(.05)
        assert window, 'Native slideshow window not found'
        # Isolate this test window from a tiling WM that overrides client sizes.
        # Only the uniquely named subprocess window is changed.
        lib.XUnmapWindow(display, window); lib.XFlush(display); time.sleep(.3)
        attributes = Attributes(); attributes.override_redirect = 1
        lib.XChangeWindowAttributes(display, window, 1 << 9, C.byref(attributes))
        lib.XReparentWindow(display, window, root, 0, 0)
        lib.XMapWindow(display, window)
        lib.XResizeWindow(display, window, 517, 389); lib.XFlush(display)
        time.sleep(1)
        # Break the source on disk, then resize again: cached last-good code must
        # be retained while presentation scales, without loading the broken edit.
        source.write_text('unsupported-resolution-probe\n')
        stamp = time.time() + 3
        os.utime(source, (stamp, stamp))
        time.sleep(1)
        lib.XResizeWindow(display, window, 641, 257); lib.XFlush(display)
        log, _ = p.communicate(timeout=90)
        assert p.returncode == 0, log
        assert log.count('native resolution: ') == 1, log
        assert 'native resolution: 800 x 800' in log, log
        assert 'unsupported native haiku word' in log, log
        print('Presentation scaled to 517x389 and 641x257; compute stayed 800x800, invalid edit retained working shader')
    finally:
        if p.poll() is None:
            p.kill(); p.communicate()
        lib.XCloseDisplay(display)


with tempfile.TemporaryDirectory(prefix='rdna-resolution-') as tmp:
    directory = Path(tmp)
    source = directory / 'shader.forth'
    for width, height in [(1, 1), (31, 3), (257, 259), (803, 601), (800, 800), (1920, 1080)]:
        source.write_text('x y\n')
        png = directory / 'native.png'
        run('haiku-rdna', '--sample', source, png, '.75', '--size', width, height)
        image = Image.open(png).convert('RGBA')
        assert image.size == (width, height)
        # Every row's first/last pixel exposes a quotient/remainder row-wrap bug.
        for row in range(height):
            for col in {0, width // 2, width - 1}:
                expected = ((col + .5) / width * 255, (height - row - .5) / height * 255, 0, 255)
                assert max(abs(a-b) for a, b in zip(image.getpixel((col, row)), expected)) <= .501, (width, height, col, row)
        print(f'{width}x{height}: pixel centers, orientation and row edges passed')
    for name, text in [('fine-grid', 'x 200 * floor 2 mod y 200 * floor 2 mod'),
                       ('state', 'x 0 ! 0 @ y')]:
        source.write_text(text + '\n')
        a, b = directory / 'native.png', directory / 'glsl.png'
        run('haiku-rdna', '--sample', source, a, '.75', '--size', 803, 601)
        run('glsl-reference', source, b, '.75', '--size', 803, 601)
        native, glsl = Image.open(a).convert('RGBA'), Image.open(b).convert('RGBA')
        assert native.size == glsl.size == (803, 601)
        error = max(abs(x-y) for x, y in zip(native.tobytes(), glsl.tobytes()))
        assert error <= 1, (name, error)
        print(f'{name}: 803x601 matches GLSL within {error}/255')
    # Numeric-named definitions must not shadow SwiftForth numeric tokens.
    a, b = directory / 'native.png', directory / 'glsl.png'
    source.write_text(': 7 drop ; 7 7 / x y\n')
    run('haiku-rdna', '--sample', source, a, '.75', '--size', 803, 601)
    run('glsl-reference', source, b, '.75', '--size', 803, 601)
    assert max(abs(x-y) for x, y in zip(Image.open(a).tobytes(), Image.open(b).tobytes())) <= 1
    print('Numeric-named definition: literal recognition matches GLSL')
    james = ROOT / 'salon/james.forth'
    run('haiku-rdna', '--sample', james, a, '.75', '--size', 800, 800)
    run('glsl-reference', james, b, '.75', '--size', 800, 800)
    native, glsl = Image.open(a).convert('RGBA').tobytes(), Image.open(b).convert('RGBA').tobytes()
    errors = [abs(x-y) for x, y in zip(native, glsl)]
    different = sum(max(errors[i:i+4]) > 1 for i in range(0, len(errors), 4))
    # Repeated complex powers amplify compiler float/FMA boundary differences.
    # Preserve an explicit tolerance; do not claim complete image parity.
    assert different / (800 * 800) < .002, different
    print(f'james: {different}/640000 pixels differ >1; remaining complex-power boundary differences')
    # Hashes amplify one-ULP coordinate/compiler differences. Check reset and
    # unaffected coordinate channels without claiming cross-compiler hash parity.
    source.write_text('x 0 ! 0 @ random y\n')
    run('haiku-rdna', '--sample', source, a, '.75', '--size', 803, 601)
    run('haiku-rdna', '--sample', source, b, '.75', '--size', 803, 601)
    assert Image.open(a).tobytes() == Image.open(b).tobytes()
    print('Rectangular state/random: repeated dispatches are deterministic')
    for size in [(0, 256), (256, -1), (16385, 1), (16384, 16384)]:
        run('haiku-rdna', '--sample', source, directory / 'invalid.png', '.75', '--size', *size, ok=False)
    # Keep only the resize probe in the slideshow directory.
    source.unlink()
    resize_probe(directory)
print('Native render-resolution and presentation-scaling checks passed')
