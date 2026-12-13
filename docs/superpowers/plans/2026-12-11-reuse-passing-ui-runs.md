# Reuse a Passing Full UI Run Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The full UI gates on a promotion PR into `stable` and on a release tag pass in seconds when an earlier successful `release.yml` or `nightly-ui-tests.yml` run tested the same tree.

**Architecture:** A Python script picks, from candidate runs, one whose head commit has the gated tree. A composite action lists the candidates through `gh api` and runs it. `ui-tests.yml` and `tv-ui-tests.yml` call the action behind a new `reuse-passing-run` input, skip their test jobs when it finds a run, and let their result jobs (the required check names) pass while linking it.

**Tech Stack:** GitHub Actions (reusable workflows, composite action), `gh`, git, Python 3 `unittest`.

**Spec:** `docs/superpowers/specs/2026-12-11-reuse-passing-ui-runs-design.md`

## Global Constraints

- No required check name changes; no ruleset edits. Result job names stay exactly as they are.
- `reuse-passing-run` defaults to `false`; only `pr-checks.yml`'s `ui-full`/`tv-ui-full` and `release.yml`'s `ui-tests`/`tv-ui-tests` set it. The nightly and the smoke gates never do.
- Evidence = a run of `release.yml` or `nightly-ui-tests.yml` with conclusion `success` whose head commit's tree equals `HEAD^{tree}` of the gated checkout.
- Any lookup failure means "no evidence": the suites run. The evidence step never fails its job.
- Jobs that `needs` the evidence job carry an explicit `if:` built on `!cancelled()` / `always()`: a skipped or failed evidence job must never skip the tests.
- The reusable workflows declare no new `permissions:`; the callers that opt in grant `actions: read`.
- Third-party actions pinned as the workflows already pin them; CI Python scripts are tested with `python3 -m unittest discover -s Scripts/ci` (pr-checks' `CI scripts` job).
- Benjamin signs off before every commit and push.

## Review Focus

- `gh api` fails (permissions, rate limit, network) → full run, never a pass. Pinned by `test_lookup_error_reports_no_run` (Task 1) and the action's `continue-on-error` (Task 2).
- A candidate's head SHA isn't in the local clone (deleted branch, unfetched) → that candidate is ignored, the rest still checked. `test_unknown_commit_is_skipped` (Task 1).
- A run listed but not `success` (the API filter leaking a cancelled or failed run) → not evidence. `test_only_successful_runs_count` (Task 1).
- One file differs → full run. `test_different_tree_finds_nothing` (Task 1).
- `reuse-passing-run: false` → workflows behave exactly as today, though the evidence job is skipped. Checked by actionlint plus a read of every changed `if:` (Task 2, Step 4) and by the develop PR's own smoke checks running in full (Task 4).

---

### Task 1: The lookup script

**Files:**
- Create: `Scripts/ci/tested_run.py`
- Test: `Scripts/ci/test_tested_run.py`

**Interfaces:**
- Produces: `find_tested_run(tree: str, runs: list[dict], tree_of: Callable[[str], str | None]) -> dict | None`: the first run (in the order given) with `conclusion == "success"` and `tree_of(run["head_sha"]) == tree`; `tree_of` returns `None` for an unknown commit.
- Produces the CLI: `python3 Scripts/ci/tested_run.py <tree> <runs.json>...`. Each file is a JSON list of workflow-run objects (the API's `workflow_runs`). Prints the match's `html_url` and exits 0, prints nothing and exits 0 when there's none, and prints nothing and exits 0 on any error (unreadable file, bad JSON), writing the reason to stderr. Its `tree_of` is `git rev-parse --verify --quiet <sha>^{tree}`.

- [ ] **Step 1: Write the failing tests** in `test_tested_run.py`, in the style of `test_check_part_results.py`:
  - `test_finds_run_with_same_tree`: runs `[{head_sha:"a", conclusion:"success", html_url:"u1"}]`, `tree_of={"a":"T"}.get`, tree `"T"` → returns that run.
  - `test_different_tree_finds_nothing`: same run, tree `"T2"` → `None`.
  - `test_only_successful_runs_count`: `conclusion:"failure"` with matching tree → `None`.
  - `test_unknown_commit_is_skipped`: first run's sha unknown (`tree_of` → `None`), second matches → returns the second.
  - `test_cli_prints_url_branch_and_commit`: in a temporary git repo with one commit, a runs file listing an unknown SHA (url `u1`) then its SHA (url `u2`, branch `v1.3.0-beta.4`); run the CLI with the commit's tree → stdout `u2 (v1.3.0-beta.4, <sha>)\n`, exit 0.
  - `test_lookup_error_reports_no_run`: CLI with a file holding `not json` → stdout empty, exit 0.

- [ ] **Step 2: Run them and see them fail.** Run: `python3 -m unittest Scripts/ci/test_tested_run.py -v` (from the repo root, as the others are). Expected: import error, no `tested_run`.

- [ ] **Step 3: Implement `tested_run.py`** to the Interfaces above, with a module docstring saying what it's for and who calls it.

- [ ] **Step 4: Run all the CI script tests.** Run: `python3 -m unittest discover -s Scripts/ci -v`. Expected: all pass.

- [ ] **Step 5: Commit** (after Benjamin's sign-off): `Add the lookup for a passing UI run on the same tree`.

### Task 2: The workflows reuse a passing run

**Files:**
- Create: `.github/actions/find-tested-run/action.yml`
- Modify: `.github/workflows/ui-tests.yml` (inputs, a new `evidence` job, the `if:` of `ui-tests` and `duo-ui-tests`, the steps of `ui-tests-result` and `duo-ui-tests-result`, the header)
- Modify: `.github/workflows/tv-ui-tests.yml` (the same for `shard` and `tv-ui-tests`)

**Interfaces:**
- Consumes: Task 1's CLI.
- Produces: the composite action, with output `tested-by` (empty when there's none). Steps: list successful runs of each workflow with `gh api "repos/$GITHUB_REPOSITORY/actions/workflows/<file>/runs?status=success&per_page=50" --jq .workflow_runs` into two files, then `python3 Scripts/ci/tested_run.py "$(git rev-parse HEAD^{tree})" <files>`. The listing step is `continue-on-error: true`; `GH_TOKEN: ${{ github.token }}`. It assumes a checkout with full history (`fetch-depth: 0`, so candidates' commits resolve).
- Produces: input `reuse-passing-run` (boolean, default `false`) on both reusable workflows, and a job `evidence` in each: `if: inputs.reuse-passing-run`, `ubuntu-latest`, 5 min, checkout with `fetch-depth: 0`, the action, output `tested-by`.

- [ ] **Step 1: Write the action**, with a header comment giving the rule (same tree, successful run of either workflow, any failure means run the suites) and pointing to the spec.

- [ ] **Step 2: Wire `ui-tests.yml`.**
  - Add the input (description: when set, an earlier successful release or nightly run on this exact tree stands in for the suites; only the gates after a prerelease set it) and the `evidence` job.
  - `ui-tests` and `duo-ui-tests`: add `evidence` to `needs`, and `&& needs.evidence.outputs.tested-by == ''` to their existing `if:`.
  - `ui-tests-result` and `duo-ui-tests-result`: add `evidence` to `needs`. Add a first step, `if: needs.evidence.outputs.tested-by != ''`, which writes "Already passed on this tree: <url>" to `$GITHUB_STEP_SUMMARY` and the log. Give the existing steps `if: needs.evidence.outputs.tested-by == ''`.

- [ ] **Step 3: Wire `tv-ui-tests.yml`** the same way. `shard` has no `if:` today: give it `if: ${{ !cancelled() && needs.plan.result == 'success' && needs.evidence.outputs.tested-by == '' }}`, since a skipped `evidence` would otherwise skip it. `tv-ui-tests` gets the summary step, and its existing check runs only when there's no URL.

- [ ] **Step 4: Lint and read.** Run: `actionlint .github/workflows/*.yml`. Expected: no new findings (compare against `git stash`'s output if there are any already). Then read every `if:` you touched and confirm that with `reuse-passing-run: false` (evidence skipped, output empty) each job runs under exactly the conditions it ran under before.

- [ ] **Step 5: Commit** (after sign-off): `Let the full UI gates reuse a passing run on the same tree`.

### Task 3: Turn it on for the gates after a prerelease, and document it

**Files:**
- Modify: `.github/workflows/pr-checks.yml` (`ui-full`, `tv-ui-full`)
- Modify: `.github/workflows/release.yml` (`ui-tests`, `tv-ui-tests`, top-level `permissions`)
- Modify: `VERSIONING.md` ("Final releases come from `stable`"), `TESTING.md` ("Where they run in CI")
- Modify (memory, not the repo): `release-pipeline-notes.md`, `ci-notes.md`, and the release-process item in `open-issues-and-follow-ups.md`

**Interfaces:**
- Consumes: Task 2's `reuse-passing-run` input.

- [ ] **Step 1: `pr-checks.yml`.** On `ui-full` and `tv-ui-full`: `with: reuse-passing-run: true`, and job-level `permissions: { contents: read, actions: read }`. Extend each job's comment by one line: on an unchanged beta's tree they pass in seconds.

- [ ] **Step 2: `release.yml`.** Add `actions: read` to the top-level `permissions`, and `reuse-passing-run: true` to `ui-tests` and `tv-ui-tests`. Update the `ui-tests` comment ("That makes a release take longer…"): a tree already tested by a release or nightly run skips straight to unit tests and archiving.

- [ ] **Step 3: Docs.**
  - `VERSIONING.md`: a short paragraph under the final-release flow. Promoting a beta's commit unchanged makes both the promotion PR and the tag run reuse the beta's run, about 40 + 45 min. Any change since then runs the full suites. A branch nightly (`gh workflow run nightly-ui-tests.yml --ref release/vX.Y.Z`) on a changed promotion branch earns the reuse for the tag run.
  - `TESTING.md`: one line in the CI table or text naming the input and its two callers.

- [ ] **Step 4: Lint.** Run: `actionlint .github/workflows/*.yml`. Expected: clean (as in Task 2).

- [ ] **Step 5: Commit** (after sign-off): `Reuse the beta's full UI run on the promotion PR and the final tag`. Update the memory notes.

### Task 4: PR and a live check

- [ ] **Step 1:** Push the branch and open a PR into `develop` (base `develop`, merge with `--merge`), after sign-off. Expected: the usual develop checks pass, and the smoke legs run in full (reuse is off there).
- [ ] **Step 2: Live check, with Benjamin's OK, once develop's next nightly has passed on the merged tree.** Open a draft PR from a branch at that nightly's commit into `stable`. Expected: every "Full UI tests / …" and "Full tvOS UI tests / …" check passes within minutes, its summary linking the nightly. Then close the PR without merging and delete the branch.
