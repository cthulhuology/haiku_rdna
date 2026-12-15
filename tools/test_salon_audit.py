#!/usr/bin/env python3
"""Regression checks for classifications that affect corpus coverage counts."""
import unittest
from salon_audit import analyze, strip_comments


class InventoryTests(unittest.TestCase):
    native = {'x', 'y', 'sin', '+', '-', '*', '/', 'dup'}
    glsl = native | {':', ';', 'mod', 'sqrt', 'rot', '<', 'if', 'then'}

    def test_comments_do_not_inflate_gaps(self):
        tokens, unclosed = strip_comments('x( mod ) y \\ atan2 : foo\n sin')
        self.assertEqual(tokens, ['x', 'y', 'sin'])
        self.assertFalse(unclosed)
        self.assertTrue(strip_comments('x ( unclosed')[1])

    def test_local_definition_names_are_not_missing_builtins(self):
        result = analyze(': ripple x .5 - sin ; ripple y +', self.native, self.glsl)
        self.assertEqual(result['definitions'], ['ripple'])
        self.assertEqual(result['missing_words'], [':', ';'])
        self.assertEqual(result['gap_groups'], ['definitions'])

    def test_body_dependencies_count_and_case_is_normalized(self):
        result = analyze(': r X 2 MOD ; r', self.native, self.glsl)
        self.assertEqual(result['gap_groups'], ['definitions', 'modulo'])
        self.assertNotIn('r', result['missing_words'])

    def test_implemented_definitions_are_not_counted_as_a_gap(self):
        result = analyze(': f X ; f', self.native | {':', ';'}, self.glsl)
        self.assertEqual(result['missing_words'], [])
        self.assertEqual(result['gap_groups'], [])

    def test_float_literals_and_legacy_zero_fallback_are_distinct(self):
        result = analyze('X -1.25 .5 3. 1e-3 z', self.native, self.glsl)
        self.assertEqual(result['missing_words'], ['z'])
        self.assertEqual(result['legacy_unknown'], ['z'])
        self.assertEqual(result['gap_groups'], ['legacy-unknown'])

    def test_all_gaps_are_recorded_beyond_first_failure(self):
        result = analyze('x y mod rot < if x then', self.native, self.glsl)
        self.assertEqual(result['gap_groups'], ['comparisons-logic', 'control-flow', 'modulo', 'stack'])


if __name__ == '__main__':
    unittest.main()
