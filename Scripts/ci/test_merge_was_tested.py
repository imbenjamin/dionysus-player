"""Tests for merge_was_tested.py, which lets develop-checks.yml skip a merge
its PR's run already tested."""

import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "merge_was_tested.py")
sys.path.insert(0, HERE)

from merge_was_tested import find_run  # noqa: E402

PREVIOUS = "2026-12-30T12:00:00Z"


def run(created, conclusion="success", event="pull_request"):
    return {"created_at": created, "conclusion": conclusion, "event": event, "html_url": "u"}


class FindRunTests(unittest.TestCase):
    def test_run_after_the_previous_merge_tested_it(self):
        r = run("2026-12-30T12:10:00Z")
        self.assertIs(find_run(PREVIOUS, [r]), r)

    def test_run_before_the_previous_merge_did_not(self):
        self.assertIsNone(find_run(PREVIOUS, [run("2026-12-30T11:50:00Z")]))

    def test_run_seconds_after_the_previous_merge_is_not_trusted(self):
        self.assertIsNone(find_run(PREVIOUS, [run("2026-12-30T12:00:30Z")]))

    def test_only_a_passing_pull_request_run_counts(self):
        late = "2026-12-30T12:10:00Z"
        runs = [run(late, conclusion="failure"), run(late, conclusion=None), run(late, event="push")]
        self.assertIsNone(find_run(PREVIOUS, runs))

    def test_unreadable_input_prints_nothing_and_succeeds(self):
        with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
            f.write("not json")
            f.flush()
            for args in ([PREVIOUS, f.name], [PREVIOUS, "/nonexistent"], []):
                result = subprocess.run([sys.executable, SCRIPT, *args], capture_output=True, text=True)
                self.assertEqual((result.returncode, result.stdout), (0, ""))


if __name__ == "__main__":
    unittest.main()
