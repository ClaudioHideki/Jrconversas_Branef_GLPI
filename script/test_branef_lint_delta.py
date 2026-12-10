import unittest
from branef_lint_delta import regressions


class LintDeltaTest(unittest.TestCase):
    def test_new_finding_fails(self):
        self.assertTrue(regressions({}, {('Lint/Test', 'new'): [0]}))

    def test_more_findings_fail(self):
        self.assertTrue(regressions({('Lint/Test', 'old'): [0]}, {('Lint/Test', 'old'): [0, 0]}))

    def test_higher_existing_complexity_fails(self):
        self.assertTrue(regressions({('Metrics/Test', 'method'): [30]}, {('Metrics/Test', 'method'): [35]}))

    def test_equal_or_lower_debt_passes(self):
        self.assertFalse(regressions({('Metrics/Test', 'method'): [30]}, {('Metrics/Test', 'method'): [29]}))


if __name__ == '__main__':
    unittest.main()
