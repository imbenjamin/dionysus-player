"""Tests for spm-cache-key.sh, the Tart runner's package cache key.

The key decides whether a job may use the runner's local package cache, so it
must change with anything that changes the packages (a pin in a
Package.swift, the packages block of project.yml) and with nothing else
(the rest of project.yml), or a job builds against stale checkouts.

Run with `python3 -m unittest discover -s Scripts/ci -v`.
"""

import os
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "spm-cache-key.sh")

PROJECT = """name: App
options:
  bundleIdPrefix: com.example
packages:
  Shimmer:
    url: https://example.com/shimmer
    from: 1.0.0
  Engine:
    path: Packages/Engine
targets:
  App:
    type: application
"""
PACKAGE = 'let package = Package(dependencies: [.package(url: "e", exact: "7.0.0")])\n'


class SpmCacheKeyTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.root = self.dir.name
        os.makedirs(os.path.join(self.root, "Packages", "Engine"))
        self.write("project.yml", PROJECT)
        self.write("Packages/Engine/Package.swift", PACKAGE)

    def tearDown(self):
        self.dir.cleanup()

    def write(self, path, text):
        with open(os.path.join(self.root, path), "w") as f:
            f.write(text)

    def key(self):
        out = subprocess.run(["bash", SCRIPT, self.root], capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout.strip()

    def test_key_is_stable_and_short(self):
        self.assertEqual(self.key(), self.key())
        self.assertRegex(self.key(), r"^[0-9a-f]{16}$")

    def test_a_pin_change_changes_the_key(self):
        before = self.key()
        self.write("Packages/Engine/Package.swift", PACKAGE.replace("7.0.0", "7.1.0"))
        self.assertNotEqual(before, self.key())

    def test_a_packages_block_change_changes_the_key(self):
        before = self.key()
        self.write("project.yml", PROJECT.replace("from: 1.0.0", "from: 1.1.0"))
        self.assertNotEqual(before, self.key())

    def test_the_rest_of_project_yml_does_not(self):
        before = self.key()
        self.write("project.yml", PROJECT.replace("type: application", "type: application\n    platform: iOS"))
        self.assertEqual(before, self.key())

    def test_no_packages_block_fails(self):
        self.write("project.yml", "name: App\n")
        out = subprocess.run(["bash", SCRIPT, self.root], capture_output=True, text=True)
        self.assertNotEqual(out.returncode, 0)


if __name__ == "__main__":
    unittest.main()
