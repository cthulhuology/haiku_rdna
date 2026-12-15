#!/usr/bin/env python3
"""Audit the actual SwiftForth native compiler against the local Salon corpus.

Python is test/report orchestration only. No source text is evaluated as host code.
Optional --render compares all compilation successes against an offscreen GLSL
oracle at each requested time. It requires GPU/display access and Pillow.
"""
import argparse
from collections import Counter, defaultdict
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

ROOT = Path(__file__).resolve().parents[1]
NUMBER = re.compile(r'[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[edED][+-]?\d+)?$')
GROUPS = {
    'definitions': {':', ';'},
    'stack': {'rot', '-rot'},
    'return-stack': {'>r', 'r>', 'r@', 'push', 'pop'},
    'complex': {'z+', 'z*'},
    'modulo': {'mod'},
    'power': {'pow', '**'},
    'comparisons-logic': {'=', '<>', '<', '>', '<=', '>=', 'and', 'or', 'not'},
    'control-flow': {'if', 'else', 'then'},
    'math': {'tan', 'exp', 'log', 'ceil', 'atan2'},
    'memory': {'@', '!'},
    'inputs': {'mx', 'my', 'dt', 'button', 'buttons'},
    'random': {'random'},
    'media': {'sample', 'bwsample', 'audio'},
}


def strip_comments(text):
    # Match the existing GLSL backend's strip pass, including comments adjoining words.
    out, state = [], 0
    for c in text:
        if state == 1:
            if c == '\n':
                state = 0
                out.append(' ')
        elif state == 2:
            if c == ')':
                state = 0
                out.append(' ')
        elif c == '\\':
            state = 1
        elif c == '(':
            state = 2
        else:
            out.append(c)
    return ''.join(out).split(), state == 2


def words_from_backend(path, start, end=None):
    text = path.read_text().split(start, 1)[1]
    if end:
        text = text.split(end, 1)[0]
    return set(re.findall(r'^:\s+(\S+)', text, re.M))


def analyze(text, native, glsl):
    tokens, unclosed = strip_comments(text)
    tokens = [t.lower() for t in tokens]
    declarations = {i + 1 for i, t in enumerate(tokens[:-1]) if t == ':'}
    defined = {tokens[i] for i in declarations}
    used = Counter(t for i, t in enumerate(tokens) if i not in declarations and not NUMBER.fullmatch(t))
    # Calls to local words are accounted for by the definitions feature, not new builtins.
    missing = set(used) - native - defined
    categories = set()
    for word in missing:
        matches = [group for group, words in GROUPS.items() if word in words]
        categories.update(matches or ['legacy-unknown' if word not in glsl else 'other'])
    if defined and not {':', ';'} <= native:
        categories.add('definitions')
    return {'tokens': len(tokens), 'definitions': sorted(defined), 'missing_words': sorted(missing),
            'gap_groups': sorted(categories), 'legacy_unknown': sorted(missing - glsl),
            'reference_unknown_words': sorted(set(used) - glsl - defined),
            'unterminated_comment': unclosed, 'occurrences': used}


def compile_all(files, out, compatibility=False):
    manifest = out / 'manifest.txt'
    manifest.write_text(''.join(str(p.resolve()) + '\n' for p in files))
    result = subprocess.run([str(ROOT / 'salon-check'), str(manifest)] + (['--compat'] if compatibility else []), cwd=ROOT,
                            capture_output=True, text=True, errors='replace', timeout=120)
    (out / 'compile.log').write_text(result.stdout + result.stderr)
    result.check_returncode()
    records, first_word = {}, ''
    for line in result.stdout.splitlines():
        if line.startswith('unsupported native haiku word: '):
            first_word = line.split(': ', 1)[1]
        if line.startswith('AUDIT\t'):
            _, index, code, size, reason = line.split('\t', 4)
            records[int(index)] = {'compile_code': int(code), 'code_bytes': int(size),
                                  'compile_reason': reason.strip(),
                                  'first_unsupported_word': first_word if int(code) == -201 else ''}
            first_word = ''
    if set(records) != set(range(len(files))):
        raise RuntimeError('incomplete compiler results; see compile.log')
    for line in result.stdout.splitlines():
        if line.startswith(('UNKNOWN\t', 'STUB\t', 'GRAMMAR\t')):
            kind, index, count = line.split('\t')
            records[int(index)][{'UNKNOWN':'unknown_fallbacks','STUB':'media_stub_uses','GRAMMAR':'grammar_fallbacks'}[kind]] = int(count)
    return records


def render_case(record, instant, out, compatibility=False):
    from PIL import Image
    key = hashlib.sha256(record['file'].encode()).hexdigest()[:16]
    instant_key = instant.replace('.', '_').replace('-', 'neg')
    folder = out / 'renders' / f'{key}-{instant_key}'
    folder.mkdir(parents=True, exist_ok=True)
    result = {'file': record['file'], 'time': instant, 'directory': str(folder.relative_to(out))}
    for kind, command in [
            ('native', [str(ROOT / 'haiku-rdna'), '--sample', record['path'], str(folder / 'native.png'), instant]),
            ('reference', [str(ROOT / 'salon-reference'), record['path'], str(folder / 'reference.png'), instant])]:
        if kind == 'native':
            command.append('--compat' if compatibility else '--strict')
        (folder / (kind + '.png')).unlink(missing_ok=True)
        try:
            process = subprocess.run(command, cwd=ROOT, capture_output=True, text=True,
                                     errors='replace', timeout=15)
        except subprocess.TimeoutExpired:
            result.update(status=kind + '-timeout')
            return result
        (folder / (kind + '.log')).write_text(process.stdout + process.stderr)
        if process.returncode:
            result.update(status=kind + '-failed', exit_code=process.returncode)
            return result
        if not (folder / (kind + '.png')).exists():
            result.update(status=kind + '-no-image')
            return result
        if kind == 'reference' and 'AMD Radeon 8060S' not in process.stdout:
            result.update(status='reference-hardware-unverified')
            return result
    a = Image.open(folder / 'native.png').convert('RGBA').tobytes()
    b = Image.open(folder / 'reference.png').convert('RGBA').tobytes()
    if len(a) != len(b) or len(a) != 256 * 256 * 4:
        result.update(status='image-size-mismatch')
        return result
    differences = [abs(x - y) for x, y in zip(a, b)]
    bad_pixels = sum(any(v > 1 for v in differences[i:i + 4]) for i in range(0, len(a), 4))
    result.update(status='match' if not bad_pixels else 'pixel-mismatch',
                  max_channel_error=max(differences), mean_channel_error=sum(differences) / len(a),
                  pixels_over_tolerance=bad_pixels, tolerance=1)
    return result


def write_reports(records, native, glsl, catalog_rows, times, out, fingerprint, compatibility=False):
    missing_programs, missing_occurrences, group_programs = Counter(), Counter(), Counter()
    sole_word, sole_group = Counter(), Counter()
    for row in records:
        missing_programs.update(row['missing_words'])
        missing_occurrences.update({w: row['occurrences'][w] for w in row['missing_words']})
        group_programs.update(row['gap_groups'])
        if len(row['missing_words']) == 1:
            sole_word.update(row['missing_words'])
        if len(row['gap_groups']) == 1:
            sole_group.update(row['gap_groups'])
    statuses = Counter('compiled' if r['compile_code'] == 0 else 'unsupported-word' if r['compile_code'] == -201
                       else r['compile_reason'] or str(r['compile_code']) for r in records)
    categories = [{'group': g, 'programs': count, 'only_gap_group': sole_group[g],
                   'words': sorted(GROUPS.get(g, set()))} for g, count in group_programs.most_common()]
    words = [{'word': w, 'programs': count, 'occurrences': missing_occurrences[w],
              'only_missing_word': sole_word[w],
              'examples': [r['file'] for r in records if w in r['missing_words']][:5]}
             for w, count in missing_programs.most_common()]
    # A transparent word-presence projection, not a prediction of working shaders.
    order = ['definitions', 'modulo', 'stack', 'power', 'complex', 'return-stack',
             'comparisons-logic', 'control-flow', 'math', 'memory', 'inputs', 'random', 'media']
    covered, projection = set(), []
    projection.append({'added': 'current words', 'word_eligible': sum(not r['gap_groups'] for r in records)})
    for group in order:
        covered.add(group)
        projection.append({'added': group, 'word_eligible': sum(set(r['gap_groups']) <= covered for r in records)})
    for row in records:
        if row.get('renders'):
            row['renders'].sort(key=lambda r: times.index(r['time']))
    render_results = [result for row in records for result in row.get('renders', [])]
    render_status = Counter(r['status'] for r in render_results)
    fully_matched = [r for r in records if r.get('renders') and len(r['renders']) == len(times)
                     and all(t['status'] == 'match' for t in r['renders'])]
    summary = {'grammar_fallback_shaders': sum(bool(r.get('grammar_fallbacks')) for r in records),
               'unknown_fallback_shaders': sum(bool(r.get('unknown_fallbacks')) for r in records),
               'media_stub_shaders': sum(bool(r.get('media_stub_uses')) for r in records),
               'compatibility_mode': compatibility, 'source_files': len(records), 'unique_source_hashes': len({r['sha256'] for r in records}),
               'catalog_rows': catalog_rows, 'corpus_sha256': fingerprint,
               'native_words': sorted(native), 'glsl_words': sorted(glsl), 'compile_status': dict(statuses),
               'missing_words': words, 'gap_groups': categories, 'word_presence_projection': projection,
               'render_times': times, 'render_status': dict(render_status),
               'fully_matching_shaders': len(fully_matched), 'render_cases': len(render_results),
               'backend_sha256': {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                                  for name in ['rdna35.f', 'rdna_asm.f', 'rdna_stack.f', 'rdna_kernel.f', 'shader_source.f', 'shader_language.f', 'rdna_control.f', 'rdna_random.f', 'haiku_state.f', 'rdna_math.f', 'rdna_complex.f', 'haiku-rdna.f', 'build-haiku.f', 'hsa.f', 'elf.f', 'tools/salon-check.f', 'tools/salon-reference.f', 'tests/reference_options.f', '../haiku/glsl_emit.f', '../haiku/haiku.f']}}

    data = {'summary': summary, 'shaders': [{k: v for k, v in r.items() if k != 'occurrences'} for r in records]}
    (out / 'audit.json').write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')
    fields = ['file', 'sha256', 'compile_code', 'compile_reason', 'first_unsupported_word', 'code_bytes',
              'missing_words', 'gap_groups', 'definitions', 'legacy_unknown', 'reference_unknown_words', 'renders', 'unknown_fallbacks', 'media_stub_uses', 'grammar_fallbacks']
    with (out / 'shaders.tsv').open('w', newline='') as f:
        writer = csv.DictWriter(f, fields, delimiter='\t', extrasaction='ignore')
        writer.writeheader()
        for row in records:
            writer.writerow({k: json.dumps(v, ensure_ascii=False) if isinstance(v, (list, dict)) else v
                             for k, v in row.items() if k in fields})
    lines = ['# Salon native RDNA gap audit', '',
             f'{len(records)} source files; {summary["unique_source_hashes"]} unique source hashes; {catalog_rows} catalog rows.',
             f'Corpus SHA-256: `{fingerprint}`.', '',
             'This is an audit of the current compiler, not a feature implementation. Source is compiled by SwiftForth; '
             'Python only inventories files, groups gaps and compares test images.', '',
             '## Actual compilation', '', '| Result | Shaders |', '|---|---:|']
    lines += [f'| {label} | {count} |' for label, count in statuses.items()]
    lines += ['', f"Reported sources (counts overlap): unknown fallback {summary['unknown_fallback_shaders']}, fixed media stubs {summary['media_stub_shaders']}, grammar fallback {summary['grammar_fallback_shaders']}."]
    lines += ['', '## Missing feature groups', '',
              'Counts overlap. “Only gap group” means lexical eligibility after that group is added; '
              'stack rules, definitions/binding, numerical behavior and resource limits may still prevent execution.', '',
              '| Group | Shaders using it | Only gap group |', '|---|---:|---:|']
    lines += [f'| {r["group"]} | {r["programs"]} | {r["only_gap_group"]} |' for r in categories]
    lines += ['', '## Most common missing words', '', '| Word | Shaders | Occurrences | Only missing word |',
              '|---|---:|---:|---:|']
    lines += [f'| `{r["word"].replace("|", "&#124;")}` | {r["programs"]} | {r["occurrences"]} | {r["only_missing_word"]} |'
              for r in words[:30]]
    lines += ['', '## Cumulative word coverage', '',
              'This illustrative order counts sources whose required word groups are available. It does **not** '
              'predict compile or render success; even current word eligibility includes known stack-rule failures.', '',
              '| Addition | Word-eligible sources |', '|---|---:|']
    lines += [f'| {p["added"]} | {p["word_eligible"]} |' for p in projection]
    lines += ['', '## Behavioral checks', '']
    if render_results:
        lines += [f'{len(render_results)} image comparisons at t={", ".join(times)}; '
                  f'{len(fully_matched)} shaders match at every requested time.', '',
                  'Reference: existing `haiku.f` GLSL backend on Radeon 8060S, rendered into RGBA8 offscreen '
                  'with blending disabled, then vertically flipped. This compares raw clamped/premultiplied '
                  'shader output rather than the window compositing result. Tolerance: one 8-bit level per channel.', '',
                  '| Result | Frames |', '|---|---:|']
        lines += [f'| {status} | {count} |' for status, count in render_status.items()]
        mismatches = sorted((r for r in render_results if r['status'] == 'pixel-mismatch'),
                            key=lambda r: r['mean_channel_error'], reverse=True)
        lines += ['', 'Largest mismatches (details and image paths in audit.json):', '',
                  '| Source | Time | Max channel error | Pixels > tolerance | Mean channel error |',
                  '|---|---:|---:|---:|---:|']
        lines += [f'| {r["file"]} | {r["time"]} | {r["max_channel_error"]} | {r["pixels_over_tolerance"]} '
                  f'| {r["mean_channel_error"]:.4f} |' for r in mismatches[:20]]
    else:
        lines += ['Not run. Use `make salon-audit-render` with GPU and display access.']
    lines += ['', '## Scope and caveats', '',
              '- Definitions and local names are recognized for the inventory, including names overriding primitives. '
              'Bodies are counted even when unused; macros and control flow are not simulated.',
              '- A separate group records tokens absent from the existing GLSL vocabulary. Its fallback emits zero '
              'for unknown tokens, so the legacy renderer is a compatibility oracle, not proof of intended shader semantics.',
              '- Missing input defaults and underflow behavior can differ from explicit missing opcodes.',
              '- The inventory uses the GLSL backend’s comment-stripping convention. The native compiler’s actual '
              'success/failure is measured independently, and can differ on lexical edge cases.',
              '- Catalog rows may refer to the same file. All counts here use source files, not catalog entries.',
              '- Passing sampled frames does not establish correctness for all times, inputs or exceptional values.',
              '- `manifest.txt`, `compile.log`, `audit.json`, and `shaders.tsv` retain every source and failure for reproducibility.', '']
    lines.insert(2, 'Compiler mode: ' + ('explicit legacy compatibility' if compatibility else 'strict'))
    (out / 'report.md').write_text('\n'.join(lines))
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--salon', type=Path, default=Path.home() / 'forth/haiku/salon')
    parser.add_argument('--output', type=Path, default=ROOT / 'build/salon-audit')
    parser.add_argument('--render', action='store_true')
    parser.add_argument('--compat', action='store_true', help='explicit legacy zero/stack/output compatibility')
    parser.add_argument('--times', nargs='+', default=['0.75', '12345.5'])
    parser.add_argument('--workers', type=int, default=2)
    parser.add_argument('--baseline', type=Path, help='previous audit.json to compare compile coverage')
    args = parser.parse_args()
    baseline = json.loads(args.baseline.read_text()) if args.baseline else None
    if args.workers < 1:
        parser.error('--workers must be positive')
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    files = sorted(args.salon.glob('*.forth'))
    if not files:
        raise SystemExit('no .forth corpus files found')
    native = words_from_backend(ROOT / 'haiku-rdna.f', 'get-current haiku-words set-current', 'set-current')
    if 'compile-shader-language' in (ROOT / 'haiku-rdna.f').read_text():
        native |= {':', ';'}
    glsl = words_from_backend(ROOT.parent / 'haiku/haiku.f', '\\ Inputs / constants', '\\ Defining words.')
    # The stack primitives precede the Inputs comment; include them explicitly from their actual source region.
    glsl |= words_from_backend(ROOT.parent / 'haiku/haiku.f', '\\ Stack manipulation', '\\ Inputs / constants')
    glsl |= {':', ';'}
    compiled = compile_all(files, out, args.compat)
    records = []
    fingerprint = hashlib.sha256()
    for i, path in enumerate(files):
        data = path.read_bytes()
        sha = hashlib.sha256(data).hexdigest()
        fingerprint.update(path.name.encode() + b'\0' + sha.encode() + b'\n')
        records.append({'file': path.name, 'path': str(path.resolve()), 'sha256': sha,
                        **analyze(data.decode('utf-8', errors='replace'), native, glsl), **compiled[i]})
    catalog = args.salon / 'catalog.tsv'
    catalog_rows = len(list(csv.DictReader(catalog.open(), delimiter='\t'))) if catalog.exists() else 0
    summary = write_reports(records, native, glsl, catalog_rows, [], out, fingerprint.hexdigest(), args.compat)
    print(json.dumps({k: summary[k] for k in ['source_files', 'compile_status']}, indent=2), flush=True)
    if args.render:
        passed = [r for r in records if r['compile_code'] == 0]
        by_name = {r['file']: r for r in passed}
        total, done = len(passed) * len(args.times), 0
        results = []
        with ThreadPoolExecutor(max_workers=args.workers) as pool:
            jobs = [pool.submit(render_case, r, instant, out, args.compat) for r in passed for instant in args.times]
            for job in as_completed(jobs):
                result = job.result()
                results.append(result)
                by_name[result['file']].setdefault('renders', []).append(result)
                done += 1
                if done % 20 == 0 or done == total:
                    print(f'{done}/{total} render cases: {dict(Counter(r["status"] for r in results))}', flush=True)
        summary = write_reports(records, native, glsl, catalog_rows, args.times, out, fingerprint.hexdigest(), args.compat)
        print(f'Fully matching shaders: {summary["fully_matching_shaders"]}/{len(passed)}', flush=True)
    if baseline:
        before = {r['file']: r for r in baseline['shaders']}
        after = {r['file']: r for r in records}
        common = before.keys() & after.keys()
        delta = {'newly_compiling': sorted(n for n in common if before[n]['compile_code'] and not after[n]['compile_code']),
                 'compile_regressions': sorted(n for n in common if not before[n]['compile_code'] and after[n]['compile_code']),
                 'added_sources': sorted(after.keys() - before.keys()),
                 'removed_sources': sorted(before.keys() - after.keys()),
                 'changed_sources': sorted(n for n in common if before[n]['sha256'] != after[n]['sha256'])}
        (out / 'baseline-delta.json').write_text(json.dumps(delta, ensure_ascii=False, indent=2) + '\n')
        print('Baseline delta: ' + str({k: len(v) for k, v in delta.items()}), flush=True)
    print(out / 'report.md', flush=True)


if __name__ == '__main__':
    main()
