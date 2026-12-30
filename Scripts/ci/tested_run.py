"""Finds an earlier successful run that tested this exact tree.

Used by the `evidence` job of ui-tests.yml and tv-ui-tests.yml (through
.github/actions/find-tested-run) so a full UI gate on code that already
passed (a promotion PR, a final tag on an unchanged beta) can pass at once.
The tree, not the commit, is compared: the final tag sits on stable's merge
commit, a different SHA with the same files.

    tested_run.py <tree> <runs.json>...

Each file is a JSON list of workflow runs (the API's `workflow_runs`); one
that can't be read is skipped. Prints the matching run as "<url> (<branch or
tag>, <commit>)", or nothing. Any error prints nothing too, and exits 0: no
evidence means the suites run, never that they pass.
"""

import json
import subprocess
import sys


def find_tested_run(tree, runs, tree_of):
    """The first successful run whose head commit's tree is `tree`.
    `tree_of(sha)` gives a commit's tree, or None for an unknown commit."""
    for run in runs:
        if run.get("conclusion") == "success" and tree_of(run.get("head_sha", "")) == tree:
            return run
    return None


def git_tree_of(sha):
    result = subprocess.run(
        ["git", "rev-parse", "--verify", "--quiet", f"{sha}^{{tree}}"],
        capture_output=True,
        text=True,
    )
    return result.stdout.strip() if result.returncode == 0 else None


def main(argv):
    if len(argv) < 2:
        print("usage: tested_run.py <tree> <runs.json>...", file=sys.stderr)
        return 0
    tree, paths = argv[0], argv[1:]
    runs = []
    for path in paths:
        try:
            with open(path) as f:
                runs.extend(json.load(f))
        except Exception as error:  # noqa: BLE001 - one failed listing keeps the rest
            print(f"Skipping {path}: {error}", file=sys.stderr)
    try:
        found = find_tested_run(tree, runs, git_tree_of)
    except Exception as error:  # noqa: BLE001 - any failure means "run the suites"
        print(f"No evidence: {error}", file=sys.stderr)
        return 0
    if found:
        print(f"{found['html_url']} ({found.get('head_branch')}, {found.get('head_sha')})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
