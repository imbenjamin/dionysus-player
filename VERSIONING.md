# Versioning

Dionysus Player uses [SemVer](https://semver.org/) (`MAJOR.MINOR.PATCH`,
with `-alpha.N`/`-beta.N` prerelease suffixes), grounded in git tags and
wired into Xcode's own version fields as far as Apple allows.

## Why there are two version strings, not one

Apple requires `CFBundleShortVersionString` (the App Store/TestFlight-facing
version) and `CFBundleVersion` (the build number) to be plain
dot-separated integers — no `-alpha.3` suffix, even for TestFlight. So the
full SemVer (with prerelease suffix) and the Apple-facing version aren't the
same field; one is mechanically derived from the other:

| | Format | Where it lives | Purpose |
|---|---|---|---|
| **Full SemVer** | `1.2.3-alpha.4` | The git tag itself; `AppVersion.full` (generated Swift constant) | Source of truth. Human-facing: Profile screen footer, git history, GitHub Releases. |
| **Core version** | `1.2.3` | `MARKETING_VERSION` build setting (`Config/Version.xcconfig`) → `CFBundleShortVersionString` | What Apple/TestFlight ever sees. |
| **Build number** | `842` (total commit count) | `CURRENT_PROJECT_VERSION` build setting (`Config/Version.xcconfig`) → `CFBundleVersion` | Apple's monotonic-increase requirement. |

## Tag convention

Annotated tags, prefixed `v`: `v1.2.3`, `v1.2.3-alpha.4`, `v2.0.0-beta.1`.

- **Alpha/beta tags are cut from `develop`** — features and fixes land on
  `develop` as the working branch; once a batch is ready for wider internal
  testing, tag it there.
- **Final `vX.Y.Z` tags (no suffix) are cut from `stable`**, after merging
  `develop` into `stable`. The final release is either exactly the approved
  prerelease commit, or that commit plus any last fixes found during
  prerelease testing — either way, `stable` only ever moves forward via a
  `develop → stable` merge.
- Bump rules are the usual SemVer judgment call: PATCH for fixes only,
  MINOR for backward-compatible features, MAJOR for breaking changes/major
  redesigns.
- The first tag is `v0.1.0-alpha.1`.

## Day-to-day: cutting a tag

**Push an annotated tag. That's the whole flow.**

```sh
git checkout develop && git pull
git tag -a v1.2.0-alpha.1 -m "Short, tester-facing summary of what changed.

- plain language, aimed at whoever's installing the build
- no internal type or file names
- still an early alpha, expect rough edges"
git push origin v1.2.0-alpha.1
```

`.github/workflows/release.yml` takes it from there: it stamps the version
from the tag, refreshes the AetherEngine version display, builds and tests
the exact tagged commit, publishes a GitHub Release, and archives, signs and
uploads the build to App Store Connect — where it becomes a TestFlight build.

**Write the tag message as real release notes.** It isn't just a label: it
becomes both the GitHub Release body and TestFlight's "What to Test" — see
"Release notes" below.

Successive builds at the same core version bump the trailing number:
`v1.2.0-alpha.2`, `v1.2.0-alpha.3`, ... then `v1.2.0-beta.1`, ... then,
once approved, `v1.2.0`.

### Final releases come from `stable`

Prereleases (`-alpha`/`-beta`, or **any** `0.x` version) are cut from
`develop` and stay there. Final releases are cut from `stable`, which is
release-only and lags `develop`:

```sh
gh workflow run promote-to-stable.yml   # opens the develop -> stable PR
# merge it (gated by pr-checks.yml, like any other PR), then:
git checkout stable && git pull
git tag -a v1.2.0 -m "Release summary for testers…"
git push origin v1.2.0
```

### ⚠️ A final release can't be tagged on its prerelease's commit

The build number is the commit count at the tagged commit, so tagging the very
commit a prerelease was cut from gives the final release that prerelease's
build number. App Store Connect has already received it (same
`MARKETING_VERSION`, same build), and the upload is refused:

```
409 ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE
The bundle version must be higher than the previously uploaded version.
```

Tag `stable`'s merge commit instead. When the promotion PR merges with a
merge commit, its tree is identical to the PR's head, so the final release is
the same code with a build number one higher. v1.1.0 found this out: tagged on
beta.2's commit (build 594) the upload failed, and re-tagged on `stable`'s
merge of it (595) it shipped.

**Promoting a specific prerelease when `develop` has moved on.**
`promote-to-stable.yml` opens the PR from `develop`'s tip, which would ship
everything merged since. To ship exactly what a prerelease tested, push a
branch at that tag's commit and open the PR from it instead:

```sh
git push origin 'v1.2.0-beta.3^{commit}:refs/heads/release/v1.2.0'
# open release/v1.2.0 -> stable, merge with a merge commit (squash or rebase
# would rewrite the commits), then tag stable's merge commit as above
```

**Promoting a beta unchanged doesn't run the full UI suites again.** The
promotion PR and the final tag's run both look for an earlier successful
release or nightly run on exactly the same files (a tree, not a SHA: the
final sits on `stable`'s merge commit), and pass the full UI checks on it in
seconds, linking the run (`reuse-passing-run`; TESTING.md, "Where they run in
CI"). A final then takes about 40 minutes of PR checks and 45 of release run.
Anything changed since the beta runs the suites in full; on a changed
promotion branch, a branch nightly (`gh workflow run nightly-ui-tests.yml
--ref release/vX.Y.Z`) earns the reuse for the tag run. Start it well clear
of 21:00 UTC: nightlies share one concurrency group, so it cancels a
`develop` nightly in progress and the scheduled one cancels it.

`release.yml` refuses a tag on the wrong branch — a prerelease tag not
contained in `develop`, or a final tag not contained in `stable` — and says
so within seconds, rather than after a ~40 minute archive and upload.

The promotion workflow deliberately opens the PR but does **not** merge it.
Merging from CI would need a standing credential able to bypass `stable`'s
ruleset, kept around for something done a handful of times a year.

### ⚠️ Branch rulesets are configured by literal name, not by role

`stable`'s ruleset (`"Secure stable"` in GitHub Settings → Rules) targets
`refs/heads/stable` explicitly. It used to target the special token
`~DEFAULT_BRANCH` — "whichever branch is currently the repo default" —
which was fine back when `main` (this repo's original name for `stable`)
*was* the default branch, but silently started protecting `develop`
instead the moment the default branch was switched to `develop`
(2026-09-01), stacking an extra `require_last_push_approval` requirement
onto `develop` on top of its own separate `"develop protection"` ruleset —
unsatisfiable in a solo-maintainer repo with no `CODEOWNERS`, and it
blocked a real PR merge before being caught. Renaming a branch does **not**
migrate a ruleset's condition either — confirmed live renaming `main` to
`stable`, the ruleset kept pointing at the now-nonexistent `refs/heads/main`
until it was repointed by hand. If the default branch, or either
protected branch's name, ever changes again: check both rulesets'
conditions explicitly rather than assuming GitHub carries them forward —
`gh api repos/imbenjamin/dionysus-player/rulesets` lists them.

### ⚠️ A `code_scanning` ruleset rule can require a config that never runs

`develop protection` used to also carry a `code_scanning` rule (GitHub's
"Require code scanning results" branch rule, scoped to the `CodeQL` tool).
That rule blocks a merge unless it sees a completed result for *every*
CodeQL configuration the repo has ever reported — including
`analyze-swift`, which `codeql.yml` deliberately only runs on PRs into
`stable` (see below), never on `develop`. So every `develop` PR showed a
"1 configuration not found" neutral check, and the rule then blocked
merging on exactly that gap — with zero actual alerts open
(`code-scanning/alerts` for the branch was empty; confirmed live on PR
#170, 2026-09-01). No `bypass_actors` were configured on the ruleset
either, so neither `gh pr merge --admin` nor `--auto` could get around
it — the rule itself had to change, not the merge command. Fixed by
removing the `code_scanning` rule from `develop protection` entirely;
`stable`'s ruleset needs no equivalent fix since `analyze-swift` actually
runs — and blocks — there (while it isn't paused; see below). If a `code_scanning` rule ever gets added back
to a branch's ruleset, check first that every CodeQL job it depends on
actually runs on every PR into that branch; one keyed to a config that
branch's own PRs never trigger can never be satisfied, by any PR, ever.

Nothing needs stamping, predicting, or verifying beforehand — CI stamps the
version from the tag.

### Why there is no longer a release-prep PR

This used to be a two-CI-round-trip ritual: stamp the version on a
`release/vX.Y.Z` branch, PR it, merge it, verify, *then* tag. That existed
solely because `release.yml` checked the *checked-in* generated files against
what it computed at tag time — which forced `update-version.sh` to **predict**
the build number as "current commit count + 2" (the prep commit, plus the
merge commit `gh pr merge --merge` always fabricates).

That prediction broke live three times: twice on the arithmetic itself (#123,
#132) and once when an unrelated PR landed on `develop` between the stamp and
the tag (`v0.7.0-alpha.1`, 2026-08-28), which took two recovery branches and
three CI runs to unpick. A companion `verify-ready-to-tag.sh` existed only to
catch that class locally.

The fix was to delete the requirement rather than keep policing it. CI stamps
from the tag, at a point where the tag demonstrably exists — so there is
nothing to predict and nothing to verify. If you find yourself re-adding a
"stamp before tagging" step, re-read this section first.

**The trade:** `Config/Version.xcconfig` and `AppVersion.swift` on `develop`
reflect whenever someone last ran `update-version.sh`, not the current commit
or even the last release — CI stamps the shipped build without committing
anything back, so they had fallen a month behind (still `0.8.0-alpha.1` at
`v1.1.0-beta.2`) before anyone noticed. That's intended. A
local build between releases reports e.g. `0.8.0-alpha.1+12.gabc1234` — the
off-tag build metadata `update-version.sh` has always emitted — which is
honest about being 12 commits past the tag rather than silently claiming to
be it. Run `./Scripts/update-version.sh` by hand any time you want those
files refreshed; nothing depends on you remembering to.

### Release notes

**The annotated tag's message *is* the release notes.** CI reads it back with
`git tag -l --format='%(contents)'` and publishes it above GitHub's
auto-generated "What's Changed" PR list. Write it accordingly — this is the
one part of cutting a release that still needs a human, and it's the reason
the tag must be annotated (`git tag -a`) rather than lightweight.

The summary is a few bullet points aimed at whoever's actually installing
the build (an internal tester, not a future contributor reading `git log`):
what changed from a user's perspective, in plain language — no internal
type/file names, no implementation detail. Skip bullets for pure
chores/CI fixes that a user wouldn't notice; call out real features/fixes
only. End with a one-line "still an early alpha, expect rough edges"
disclaimer while prerelease. Established with `v0.1.0-alpha.2`'s notes —
use those as the template.

This used to be a manual `gh release edit --notes-file` pass *after* every
workflow run, which meant a release sat published-but-unreadable in the gap,
and "treat the release as done" depended on someone remembering. Getting it
wrong now means amending the notes on GitHub after the fact — the same
recovery as before, just no longer the default path.

### Submitting for App Review

Every App Store submission, on either platform, sends reviewers to the
App Review server (`docs/store/review-server.md`), never to
`demo.jellyfin.org`, whose library got the Apple TV app rejected under
guideline 5.2.3 (2026-11-09). Before submitting:

1. Run `Scripts/review-server/check.sh <review server URL>` against the public
   address (kept out of this repo; it's in App Store Connect's review notes)
   and submit only once it passes.
2. Paste the notes from `docs/store/ios-review-notes.md` or
   `tvos-review-notes.md`, replacing the placeholders with the real address.
3. Keep App Review Information's attachments: the signed developer statement
   and the PDFs in `docs/store/review-evidence/`.

The server stays up for as long as the app is on the store, since every
future review uses it.

## When a release fails

**A version number is spent only by a release that shipped on both
platforms** (2026-12-14). Until then each platform uploaded as soon as its own
tests passed, so `v1.4.0-alpha.1` reached TestFlight on the Apple TV while
iOS failed its UI tests, and iOS needed `alpha.2`: a number half released.
Now neither app uploads until both have passed every test and archived, so a
failure before the uploads ships nothing, and the run summary says the tag
is still free ("Say the version is still free"):

- **A flaky test, or a job GitHub never started:** `gh run rerun <run id>
  --failed`. Only the failed jobs run again, and the uploads follow.
- **A code fix:** merge it, then move the tag to the fixed commit and push
  it again, under the same name and with the same message:

  ```sh
  git tag -l v1.4.0-alpha.2 --format='%(contents)' > notes.txt
  git push origin :refs/tags/v1.4.0-alpha.2 && git tag -d v1.4.0-alpha.2
  git tag -a v1.4.0-alpha.2 <fixed commit> -F notes.txt
  git push origin v1.4.0-alpha.2
  ```

  Safe because nothing used it: no TestFlight build, no GitHub Release. The
  build number is the fixed commit's count, so it is new anyway.
- **An upload job failed** (after the other went through, or both): re-run
  it. It looks for its build on App Store Connect first
  (`Scripts/ci/asc_build.py`): one already there isn't sent again, just given
  its "What to Test"; otherwise it sends the same archive, with the same build
  number. So the release still completes under its number. An upload the
  action reports as failed counts once App Store Connect lists the build:
  v1.4.0-alpha.2's iOS upload went through, then failed with a 401 while
  waiting for processing, and a rerun was refused as a duplicate. This is the
  one place a half-shipped release can still exist, and it is recoverable.
  Never move a tag once either upload has gone through.
## Signing setup

`release.yml` signs, archives and uploads to App Store Connect using three
repo **secrets** and two repo **variables**. Without them it skips those
steps with a warning and publishes to GitHub only — so a missing credential
degrades the release rather than failing it. If a tag didn't reach
TestFlight, check the run summary first.

| | Name | Contents |
|---|---|---|
| secret | `APPSTORE_CERTIFICATES_FILE_BASE64` | `base64 -i AppleDistribution.p12` |
| secret | `APPSTORE_CERTIFICATES_PASSWORD` | the `.p12` export password |
| secret | `APPSTORE_API_PRIVATE_KEY` | full contents of `AuthKey_XXXXXX.p8` |
| var | `APPSTORE_ISSUER_ID` | ASC → Users and Access → Integrations |
| var | `APPSTORE_API_KEY_ID` | the key's ID, same page |

One-time setup:

1. **App Store Connect API key.** ASC → Users and Access → Integrations →
   App Store Connect API → generate a team key with the **App Manager**
   role. CI uses it to download the provisioning profile and to upload the
   build; nothing signs with it. The `.p8` downloads **once**; there is no
   second chance.
2. **Distribution certificate.** Keychain Access → your *Apple Distribution*
   certificate → expand it and select both the certificate **and** its
   private key → Export as a `.p12` with a password. Exporting the
   certificate alone produces a `.p12` that imports cleanly and then fails
   to sign.
3. Set them:
   ```sh
   base64 -i AppleDistribution.p12 | gh secret set APPSTORE_CERTIFICATES_FILE_BASE64
   gh secret set APPSTORE_CERTIFICATES_PASSWORD
   gh secret set APPSTORE_API_PRIVATE_KEY < AuthKey_XXXXXX.p8
   gh variable set APPSTORE_ISSUER_ID
   gh variable set APPSTORE_API_KEY_ID
   ```

This repo is public. Secrets are unavailable to fork PRs by design, and the
signing steps live only in `release.yml`, which runs on tag pushes — never in
`pr-checks.yml`.

### Both the archive and the export sign manually

Both sign with the distribution certificate and the named provisioning
profile, and neither talks to Apple. The archive's settings are on each
shipped target's **Release** config in `project.yml` (`CODE_SIGN_STYLE:
Manual`, `Apple Distribution` and the target's profile, below); Debug keeps the project-wide
Automatic, so Simulator and device builds are unaffected. They can't be
`xcodebuild` overrides in `release.yml` instead: those reach every target,
and SwiftPM resource-bundle targets refuse a named profile.

**The archive used to sign automatically**, and that is what to avoid
reintroducing. A fresh runner has no development identity, so every run's
`-allowProvisioningUpdates` created a new "Created via API" Apple Development
certificate, and after ten of them `v1.1.0-alpha.6`'s archive failed with
"Your account has reached the maximum number of certificates" (2026-09-23).
They were revoked by hand. Nothing in `release.yml` should be able to create
a certificate.

**Automatic export was tried first and does not work.** At export time it asks
Apple to mint the provisioning profile via cloud signing, which fails:

```
error: exportArchive Cloud signing permission error
```

— even with an Admin-role API key. Naming an existing profile sidesteps the
cloud-signing path entirely.

`apple-actions/xcodebuild` was also evaluated and rejected: it passes
`extra-arguments` to the archive only, building its export argument list from
scratch, so signing flags can never reach the export.

### ⚠️ The provisioning profiles are maintained artifacts

Three profiles must exist in App Store Connect, each named **exactly** as
below by its target's Release config and its export options file;
`apple-actions/download-provisioning-profiles` installs them on the runner
before the export (by bundle ID and type, so the iOS and tvOS app profiles,
which share an App ID, are told apart by type):

| Profile | Type | Bundle ID | Named in |
|---|---|---|---|
| `Dionysus App Store` | `IOS_APP_STORE` | `com.imbenjamin.dionysusplayer` | `Config/ExportOptions.plist` |
| `Dionysus tvOS App Store` | `TVOS_APP_STORE` | `com.imbenjamin.dionysusplayer` | `Config/ExportOptions-tvOS.plist` |
| `Dionysus Top Shelf App Store` | `TVOS_APP_STORE` | `com.imbenjamin.dionysusplayer.topshelf` | `Config/ExportOptions-tvOS.plist` |

The Top Shelf extension has an App ID of its own, with the App Group
`group.com.imbenjamin.dionysusplayer` its composited artwork goes through.

Three ways this breaks, none of which the pipeline warns about in advance:

- **The profile is renamed or deleted.** The export fails with "doesn't
  include signing certificate" or a no-matching-profile error. Recreate it
  under the same name.
- **It expires** — profiles are tied to the signing certificate's lifetime,
  so this one expires with the cert (see below). Regenerate it, and make sure
  the new one keeps the name.
- **The App ID's capabilities change.** Apple invalidates every profile for an
  App ID when a capability is added to or removed from it, and the iOS and
  tvOS apps share one, so a change made for either platform invalidates both
  app profiles (the extension's has its own App ID). The "Download provisioning profile" step then
  fails with `Unable to find 'ACTIVE' profiles for bundleId
  'com.imbenjamin.dionysusplayer'`. That's how v1.1.0's first run failed
  (2026-10-04), after the tvOS work added an entitlement, and re-saving the
  profile in the developer portal (Edit → Save, same name) fixed it. Re-save it
  whenever a capability changes, rather than finding out at release time.

Recreate one from the developer portal (Certificates, Identifiers & Profiles →
Profiles → + → App Store Connect, or tvOS App Store), or via the API:

```
POST /v1/profiles
  attributes: { name: "Dionysus App Store", profileType: "IOS_APP_STORE" }
  relationships: { bundleId: <bundle id>, certificates: [<distribution cert>] }
```

### ⚠️ Both credentials expire

The distribution certificate and the profiles that depend on it all expire
**2027-08-30**. Nothing warns beforehand; a release simply fails at the
archive or export step with a signing error that doesn't obviously say
"expired". Renew the certificate, re-export the `.p12`, update
`APPSTORE_CERTIFICATES_FILE_BASE64`, and regenerate the three profiles under
the same names.

## How the version gets into the app

`Scripts/update-version.sh` is the single source of truth's consumer. It
takes no arguments: it derives the version from the latest reachable `v*` tag
plus git's current commit count/hash. `release.yml` runs it right before a
tagged build, where the tag already exists (it's what triggered the run), so
the values it reads are facts rather than predictions. It regenerates two
checked-in files:

- `Config/Version.xcconfig` — `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION`
  (always the clean `X.Y.Z` + commit count, never a prerelease suffix).
- `DionysusPlayer/Shared/AppVersion.swift` — the full SemVer string
  (`AppVersion.full`), read by `AppVersionInfo` for the Profile screen
  footer. Off-tag (mid-development, ahead of the last tag) it appends
  SemVer build metadata, e.g. `1.2.0-alpha.1+7.gabc1234`, rather than
  lying about being exactly the tagged version; a dirty working tree adds
  `.dirty` too.

This is a **companion script, not a build-time hook**. See
`Scripts/update-version.sh`'s own header comment for why: an earlier
attempt at the equivalent (stamping git branch/commit into the *built*
Info.plist via a `postCompileScripts` phase) turned out to run at the
wrong point in Xcode's build graph and silently never took effect. A
checked-in generated file sidesteps that class of bug entirely.

CI's run is what makes the *shipped* build's version correct, and it is not
checked against what's committed. The checked-in copies are a convenience for
local builds and are expected to lag between releases — see "Why there is no
longer a release-prep PR" above for why that coupling was removed.

It's deliberately *not* wired into a prebuild script that runs on every
local build, either — the output (build number, commit hash) would change
on nearly every commit, turning two committed files into permanent
working-tree noise for no benefit to Debug builds, where the version
string isn't user-visible anyway.

## GitHub Actions

- **`.github/workflows/pr-checks.yml`** — the PR gate, on every PR into `stable`
  or `develop`: sets up the project, then builds and runs the full test
  suite. It's a required status check on both branches. Its separate
  `release-build` job compiles the Release configuration of both apps
  (unsigned, the Apple TV app with its Top Shelf extension), which is
  otherwise first compiled by `release.yml`'s archive steps — too late, as
  `v1.1.0-alpha.4` found out.

  ⚠️ Its job is named `Build and Test default scheme using any available
  iPhone simulator`, and both branch rulesets require that exact string.
  GitHub keys required checks on the **job** name, not the workflow name or
  filename — renaming the job without updating both rulesets first makes every
  PR hang on a check that never reports. The same applies to every
  UI-test check: the smoke checks `develop` requires (iPhone and iPad on
  iOS 27.2, the iPhone Duo closed and open on 27.1, the Apple TV on tvOS
  27.0), `tvOS build and unit tests`, and the eight `Full UI tests / …` checks
  plus `Full tvOS UI tests / …` that `stable` requires. TESTING.md's "Where
  they run in CI" has the list.

- **`.github/workflows/develop-checks.yml`** — runs `pr-checks.yml`'s build and
  unit-test jobs on `develop` after a merge whose PR didn't already test the
  result (TESTING.md, "After a merge into `develop`").

- **`.github/workflows/release.yml`** — runs on any `v*.*.*` tag push and
  ships both apps from it. `prepare` resolves the tag, refuses one on the
  wrong branch (see "Final releases come from `stable`" above) and composes
  the notes. Then, in parallel, `ios-build` and `tvos-build` each stamp
  the version from the tag via `Scripts/update-version.sh`, build and test the
  exact tagged commit, archive and sign their app; `ios-build` waits for the
  full iOS UI suite on every device and iOS version `ui-tests.yml` covers,
  `tvos-build` for the full tvOS UI suite on tvOS 27.2. **Only once both
  builds have succeeded** do `ios-upload` and `tvos-upload` send the archives
  to App Store Connect, and `publish` creates the GitHub Release once both
  uploads are in, with the tag's own message above GitHub's generated notes
  (`--prerelease` for `-alpha`/`-beta` tags and for any `0.x` version).

  So a release ships on both platforms or on neither, and released numbers
  run on without gaps; see "When a release fails" below. To re-run a release
  for an existing tag without re-tagging, dispatch it on the tag:
  `gh workflow run release.yml --ref <tag>`. That runs the workflow as it was
  at the tag, so a fix to `release.yml` itself needs the tag moved.

- **`.github/workflows/promote-to-stable.yml`** — `workflow_dispatch` only:
  opens (or finds) the `develop` → `stable` PR that a final release is tagged
  from. Never merges; see that file's header for why.

- **`.github/workflows/aetherengine-bump.yml`** — runs weekly (plus
  `workflow_dispatch`): discovers the newest AetherEngine release within the
  currently-pinned major version and, if it's newer than the `exact:` pin in
  `Packages/AetherEngineWithObjectAudio/Package.swift`, opens a PR bumping
  that pin. Never proposes a
  major-version bump. Goes through the normal `pr-checks.yml` gate like any
  other PR — see CLAUDE.md's "Pinning AetherEngine" for why the pin is exact
  rather than a `from:` range in the first place.

- **`.github/workflows/codeql.yml`** — CodeQL security scanning, split into
  two jobs because their gating differs. `analyze-actions` (this repo's own
  workflow YAML) is cheap (~40s) and blocks PRs into both `stable` and
  `develop`. `analyze-swift` (the real app — an "advanced setup" workflow,
  since GitHub's default setup can't autobuild an XcodeGen-generated Xcode
  project) takes 40+ minutes, so it only blocks PRs into `stable`; on
  `develop` it runs non-blocking instead, via the `push`/weekly-schedule
  triggers rather than `pull_request`, surfacing anything it finds as a
  Security-tab alert rather than holding up the PR that introduced it.
  **`analyze-swift` is paused (2026-10-20)** and off `stable`'s ruleset:
  CodeQL's build tracer can't trace an Xcode 27 build (github/codeql#22742),
  and Xcode 26 can't build AetherEngine 7.43+. `codeql.yml`'s comment on
  the job says how to resume it.
  GitHub's own code-scanning **default setup** was disabled for this repo
  once this workflow was added — the two can't coexist for the same
  language; GitHub rejects the advanced-setup SARIF upload if default setup
  is still active.

Both share `.github/actions/setup-ios-project` and
`.github/actions/build-and-test`, so their build/test behaviour cannot drift
apart; they previously carried byte-identical copies of those steps.

Code signing, archiving and TestFlight upload live in `release.yml` only, and
need the credentials in "Signing setup" above. Submitting a build for Beta App
Review and assigning it to a tester group remain manual in the App Store
Connect UI — deliberately, since neither is a per-release decision worth
automating yet. App Store submission (metadata, screenshots) is not automated
at all.
