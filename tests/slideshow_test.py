#!/usr/bin/env python3
"""Native viewer integration tests; requires the Radeon GPU and a display."""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def run(*args, ok=True):
    result = subprocess.run([str(ROOT / 'haiku-rdna'), *map(str, args)],
                            cwd=ROOT, capture_output=True, text=True, timeout=45)
    log = result.stdout + result.stderr
    assert (result.returncode == 0) == ok, (args, result.returncode, log)
    return log


def titles(log):
    return re.findall(r'^\d+ / \d+\s+(.+)$', log, re.MULTILINE)


with tempfile.TemporaryDirectory(prefix='native salon -- ') as tmp:
    directory = Path(tmp)
    (directory / 'second.forth').write_text('y x\n')
    (directory / 'first.forth').write_text('x y\n')
    (directory / '陳 extra.forth').write_text('x 0.25\n')
    (directory / 'broken.forth').write_text('not-a-native-word\n')
    (directory / 'ignored.txt').write_text('not a shader')
    (directory / 'catalog.tsv').write_text(
        'rank\tfile\ttitle\n1\tfirst.forth\tFirst\n'
        '2\tbroken.forth\tBroken\n3\tsecond.forth\tSecond\n'
        '4\tmissing.forth\tMissing\n5\tfirst.forth\tDuplicate\n')
    log = run(directory, '0.000001', '--frames', 6)
    assert 'salon: 4 haikus' in log, log
    order = titles(log)
    assert order[:4] == ['first.forth', 'broken.forth', 'second.forth', '陳 extra.forth'], log
    assert order[4:7] == order[:3], log  # wraps, no duplicates, UTF-8/spaces retained
    assert 'legacy unknown-token resolutions: 1' in log, log
    log = run('--show', directory, '0.000001', '--frames', 4, '--strict')
    assert 'skipping ' in log and 'broken.forth' in log, log
    assert titles(log)[:4] == ['first.forth', 'second.forth', '陳 extra.forth', 'first.forth'], log
    run(directory / 'first.forth', 2)  # historical file frame-count argument
    run('--sample', directory / 'broken.forth', directory / 'compat.png', '0.75')
    assert (directory / 'compat.png').is_file()
    run('--sample', directory / 'broken.forth', directory / 'strict.png', '0.75', '--strict', ok=False)
    for dwell in ('0', '-1', 'nonsense'):
        run(directory, dwell, '--frames', 1, ok=False)
    run(directory, '--frames', '-1', ok=False)
    run(directory, '--frames', ok=False)
    # No catalog: enumerate only .forth sources, ignoring generated PNGs/text.
    (directory / 'catalog.tsv').unlink()
    log = run(directory, '--frames', 1)
    assert 'salon: 4 haikus' in log, log
    empty = directory / 'empty'
    empty.mkdir()
    assert 'no haikus in directory' in run(empty, ok=False)
    bad = directory / 'all-bad'
    bad.mkdir()
    (bad / 'broken.forth').write_text('not-a-native-word\n')
    assert 'no playable native haikus' in run(bad, '--strict', '--frames', 1, ok=False)

# The relative symlink works from the project directory; --show defaults to it.
assert (ROOT / 'salon').is_symlink()
log = run('--show', '--frames', 1)
assert titles(log)[0] == 'minimal.forth', log
print('Native slideshow: ordering, deduplication, wraparound, extras, UTF-8 paths,')
print('default compatibility, strict skip/failure, CLI validation, file and sample modes passed.')
