"""Tests for tested_run.py, which finds an earlier successful run that tested
the same tree (the `evidence` job of ui-tests.yml and tv-ui-tests.yml)."""

import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "tested_run.py")
sys.path.insert(0, HERE)

from tested_run import find_tested_run  # noqa: E402


def run(sha, conclusion="success", url="u1", branch="develop"):
    return {
        "head_sha": sha,
        "conclusion": conclusion,
        "html_url": url,
        "head_branch": branch,
    }


class FindTestedRunTests(unittest.TestCase):
    def test_finds_run_with_same_tree(self):
        r = run("a")
        self.assertIs(find_tested_run("T", [r], {"a": "T"}.get), r)

    def test_different_tree_finds_nothing(self):
        self.assertIsNone(find_tested_run("T2", [run("a")], {"a": "T"}.get))

    def test_only_successful_runs_count(self):
        runs = [run("a", conclusion="failure")]
        self.assertIsNone(find_tested_run("T", runs, {"a": "T"}.get))

    def test_unknown_commit_is_skipped(self):
        second = run("b", url="u2")
        found = find_tested_run("T", [run("a"), second], {"b": "T"}.get)
        self.assertIs(found, second)


class CommandLineTests(unittest.TestCase):
    def _cli(self, *args, cwd):
        return subprocess.run(
            [sys.executable, SCRIPT, *args], capture_output=True, text=True, cwd=cwd
        )

    def _git(self, *args, cwd):
        return subprocess.run(
            ["git", *args], capture_output=True, text=True, cwd=cwd, check=True
        ).stdout.strip()

    def _repo_with_commit(self, repo):
        """A one-commit repository; returns (sha, tree)."""
        self._git("init", "-q", cwd=repo)
        with open(os.path.join(repo, "f"), "w") as f:
            f.write("x\n")
        self._git("add", "f", cwd=repo)
        self._git(
            "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "c",
            cwd=repo,
        )
        return (
            self._git("rev-parse", "HEAD", cwd=repo),
            self._git("rev-parse", "HEAD^{tree}", cwd=repo),
        )

    def test_cli_prints_url_branch_and_commit(self):
        with tempfile.TemporaryDirectory() as repo:
            sha, tree = self._repo_with_commit(repo)
            runs = os.path.join(repo, "runs.json")
            with open(runs, "w") as f:
                json.dump([run("0" * 40), run(sha, url="u2", branch="v1.3.0-beta.4")], f)
            result = self._cli(tree, runs, cwd=repo)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, f"u2 (v1.3.0-beta.4, {sha})\n")

    def test_unreadable_file_keeps_the_others(self):
        with tempfile.TemporaryDirectory() as repo:
            sha, tree = self._repo_with_commit(repo)
            bad = os.path.join(repo, "bad.json")
            with open(bad, "w") as f:
                f.write("")
            good = os.path.join(repo, "good.json")
            with open(good, "w") as f:
                json.dump([run(sha, url="u2")], f)
            result = self._cli(tree, bad, good, cwd=repo)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(result.stdout.startswith("u2 "), result.stdout)

    def test_lookup_error_reports_no_run(self):
        with tempfile.TemporaryDirectory() as folder:
            runs = os.path.join(folder, "runs.json")
            with open(runs, "w") as f:
                f.write("not json")
            result = self._cli("T", runs, cwd=folder)
            self.assertEqual(result.returncode, 0)
            self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()
