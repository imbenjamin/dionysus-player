# Reuse a passing full UI run on an unchanged tree

## Why

A final release takes most of a day, and most of that is the full iOS and
tvOS UI suites running again on code that has already passed them. v1.3.0
ran them three times on one tree: beta.4's release run, the promotion PR
into `stable` (#542) and the `v1.3.0` tag run, about 3.5 h each plus runner
waits. The goal is wall time (Benjamin, 2026-12-11).

## Goals, non-goals

- **Goal:** when the tree being gated is byte-identical to one that has
  already passed the full suites, the full UI gates pass in seconds instead
  of re-running. A final cut from an unchanged beta: about 40 min for the
  promotion PR, about 45 min for the tag run (unit tests, archive, upload).
- **Goal:** any change since that run (a fix after the beta) runs the full
  suites exactly as today, with no one deciding anything.
- **Non-goal:** changing either ruleset, the required check names, the
  smoke gate on `develop` PRs, or the nightly (which always runs).
- **Anti-goal:** a gate that passes on code no full run has seen.

## Approaches

- **A. Skip a gate's suites when an earlier run passed them on the same
  tree (picked).** Both the promotion PR and the tag run check for that
  evidence. Removes both repeats and changes no ruleset.
- B. Keep the promotion PR's full run; only the tag run skips. Saves one
  repeat (~3.5 h).
- C. Keep the tag run; drop the full checks from `stable`'s ruleset (smoke
  on the promotion PR). Saves one repeat, but a failure is found after the
  code is on `stable`.

Benjamin picked A, 2026-12-11.

## Design

**Evidence.** A workflow run of `release.yml` or `nightly-ui-tests.yml`,
concluded `success`, whose head commit's tree equals the tree being gated
(`git/commits/<sha>` → `tree.sha` through the API, compared with
`HEAD^{tree}`). A tree comparison is what makes this work: the final tag
sits on `stable`'s merge commit (it needs its own build number), a different
SHA with the same files. An identical tree also means identical workflows,
test plans, tests and matrix, so the earlier run tested exactly what this
gate would. Xcode and Simulator OS are pinned, so the runner image is the
only thing that can differ.

A whole run's success is required, not just its UI jobs: simpler, and
conservative (a release run whose upload failed doesn't count).

**Where.** `ui-tests.yml` and `tv-ui-tests.yml` gain an input,
`reuse-passing-run` (default `false`), and a first job on `ubuntu-latest`
that looks for the evidence (`actions: read`). When it finds some:

- the shard jobs (`ui-tests`, `duo-ui-tests`, `shard`) are skipped;
- the result jobs, which carry the required check names, pass and write the
  run they trusted (link, tag or branch, SHA) to the job summary.

When it finds none, or the lookup fails, everything runs as today.

Callers that set `reuse-passing-run: true`: `pr-checks.yml`'s `ui-full` and
`tv-ui-full` (PRs into `stable`) and `release.yml`'s `ui-tests` and
`tv-ui-tests`. The nightly never does; it is what earns evidence on
`develop`, along with the release runs.

A prerelease tag benefits too: a beta tagged on a commit whose nightly
passed skips the suites. That is the same rule; my call.

**The lookup** is a small script (`Scripts/ci/`, Python like its
neighbours) with a unit test beside it (`test_*.py`, which pr-checks
already runs): given the gated tree and the candidate runs, it picks the
match. The workflow does the API calls.

**Docs.** VERSIONING.md (the final-release flow: what to expect, and that a
fix after the beta brings the full run back), TESTING.md ("Where they run
in CI"), the workflow headers, and the memory note that says to dispatch a
full run before tagging (that run now also earns the evidence).

## Left to the builder

- How far back to look (a page of recent successful runs per workflow is
  enough; a beta older than that just runs the suites).
- The exact wording of the job summary.
