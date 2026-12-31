"""Finds the PR run that already tested what a merge put on develop.

Used by develop-checks.yml. A PR's run tests the PR merged with develop as
develop was when the run was created (a rerun keeps that commit), so the merge
is already tested if a passing run was created after develop's previous commit.

    merge_was_tested.py <previous commit's date> <runs.json>

`runs.json` is the API's `workflow_runs` for the PR's head commit. Prints the
run's URL, or nothing. Any error prints nothing and exits 0: the checks run.
"""

import json
import sys
from datetime import datetime, timedelta

# GitHub makes a PR's test merge in the background, so a run created within
# seconds of a merge may have tested develop without it.
MARGIN = timedelta(minutes=2)


def find_run(previous_date, runs):
    since = datetime.fromisoformat(previous_date) + MARGIN
    for run in runs:
        if (
            run.get("event") == "pull_request"
            and run.get("conclusion") == "success"
            and datetime.fromisoformat(run["created_at"]) > since
        ):
            return run
    return None


def main(argv):
    try:
        previous_date, path = argv
        with open(path) as f:
            found = find_run(previous_date, json.load(f))
    except Exception as error:  # noqa: BLE001 - any failure means "run the checks"
        print(f"No evidence: {error}", file=sys.stderr)
        return 0
    if found:
        print(found["html_url"])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
