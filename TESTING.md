# Testing

How this repo is tested: the suites and where they run, how to run them, the
UI-test harness, the rules that keep the journeys reliable, and what is still
checked by hand. What each test pins is in the test itself (its name and doc
comment); "Where each thing is tested" at the end says where to look.

## The suites

| Target | Plan | What it is | Where it runs |
| --- | --- | --- | --- |
| `DionysusPlayerTests` | `UnitTests` | iOS unit tests (the scheme's default plan) | Every PR, every release |
| `DionysusPlayerUITests` | `UITests-Smoke` | Seven iOS journeys (first-run sign-in, a seeded session, Home and a grid to a detail page, the player, Search, Profile's Spatial Audio settings) and the keychain-reset check | Every PR into `develop`: iPhone and iPad on iOS 27.2, the Duo closed and open on 27.1 |
| | `UITests-Full` | Every iOS journey and audit | Nightly, PRs into `stable`, releases; iPhone and iPad on every supported iOS |
| `DionysusTVTests` | `TVUnitTests` | The Apple TV app's own tests, plus the shared ones run on tvOS | Every PR |
| `DionysusTVUITests` | `TVUITests-Smoke` | Seven Apple TV journeys: first launch to sign-in, Home, a detail page from Home and from a library, Search, the player | Every PR, tvOS 27.2; nightly on tvOS 26.5 as an allowed failure |
| | `TVUITests` | Every Apple TV journey and audit | Nightly and PRs into `stable`, tvOS 27.2 |
| `Scripts/ci/test_*.py` | none (`unittest`) | The CI's own scripts: the UI-test rerun and its failure classifier, and the release's App Store Connect check | Every PR, `CI scripts` job, on Linux |

Unit tests run in-process with no real network and take seconds. UI tests
(XCUITest) drive the real app in the Simulator against an in-process stub
server and a fake playback engine. Test targets `@testable import Dionysus`:
the module is named after `PRODUCT_NAME` (`Dionysus`), not the target.

## Running the tests

In Xcode: `xcodegen generate` if `project.yml` changed, open
`DionysusPlayer.xcodeproj`, pick the scheme, Cmd+U (or the diamond beside one
test). From the CLI:

```sh
# iOS: UnitTests is the default; name a UI plan with -testPlan
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer \
  -destination 'platform=iOS Simulator,name=iPhone 17'
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer \
  -testPlan UITests-Smoke -destination 'platform=iOS Simulator,name=iPhone 17'

# Apple TV
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusTV \
  -testPlan TVUnitTests -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)'
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusTV \
  -testPlan TVUITests -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)'

# The CI's own scripts (Scripts/ci/): python3 and bash, no Xcode
python3 -m unittest discover -s Scripts/ci -v
```

Use whatever `xcrun simctl list devices available` shows. Check Apple TV
changes on a tvOS 26 Simulator as well as 27: 26.0 is the floor and focus
behaves differently there. That check is by hand (idb, or the remote), not
by journey: XCUITest reads a stale tree on tvOS 26.5, so the journeys that
move through the sidebar or open a page skip there ("Not tvOS 26.5",
below).

The Apple TV commands name the 4th generation, on tvOS 27.2: Xcode 27.2 on the
Mac won't resolve the 3rd generation. CI keeps the 3rd generation on tvOS
27.0 with Xcode 27.1. Both have the same 1920×1080pt screen.

**Before a full Apple TV UI run, run one journey on its own as a warm-up**,
as CI does ("The first test's warm-up", below), and ignore how it ends:

```sh
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusTV \
  -testPlan TVUITests -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)' \
  -only-testing:DionysusTVUITests/CollectionGridJourneyTests/test_tile_opensItsDetailPage_andMenuReturnsToIt
```

Without it the plan's first test can fail with nothing wrong: XCUITest's
tree lags the app (every sidebar row Disabled, none focused), and whichever
test runs first takes it.

**Likewise before `UITests-Full` on a Simulator you've just booted** (#431):

```sh
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer \
  -testPlan UITests-Full -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:DionysusPlayerUITests/AccessibilityAuditTests/testAddToPlaylistPickerHasNoAccessibilityIssues
```

In the first launch after an iOS 27.2 Simulator boots, a menu can be drawn
and take no taps, while a tap outside it reaches the page beneath. The plan's
first test opens the detail page's overflow, and its row ignored the tap in
about two of three cold boots (2026-11-18), never in a later launch. The warm-up
spends that launch: after one, the real run passed in all six cold boots tried.
`AssetDetailScreen`'s overflow rows also close and reopen a menu that ignored
the tap, which recovers it most of the time (10 of 12), not always.

## Unit tests

They target the layer with the logic: models, the networking client, view
models and the pure decision helpers views call (`Core/` and
`Features/*ViewModel.swift`, plus tvOS's own helpers). Views as views have no
snapshot tests: they are thin over their view models, and the UI suites catch
layout regressions end to end; revisit `swift-snapshot-testing` if visual
regressions start slipping through.

### How network calls are faked

`JellyfinAPIClient` is an actor that owns a concrete `URLSession`, not a
protocol, so there's no fake client: `Support/MockURLProtocol.swift` is a
`URLProtocol` stub. Make a session with `MockURLProtocol.makeSession()`, inject
it into a real client, and script `MockURLProtocol.requestHandler`. What's
under test is the client's real request building and decoding. View model
tests reuse it, since view models take an already-built client. A few things
that aren't guessable:

- **A request from an earlier test can't reach the current one's handler.**
  `requestHandler` is a shared static, and a request a finished test left in
  flight used to land on the next test's stub ("3 requests where 1 expected", a
  handler's `XCTFail` reported under another test). `reset()` bumps
  `MockURLProtocol.generation`; `makeSession()` stamps its session's requests
  with `X-MockURLProtocol-Generation: <generation at creation>`
  (`httpAdditionalHeaders`), and a request naming an older generation, or none,
  fails with `StaleRequest` without being recorded or reaching the handler.
  It's checked again as the request is answered, since a held one can outlive
  its test. A
  test that fails with `StaleRequest` was relying on a leak: make its request on
  a current session or wait for it. Tests that register the mock process-wide
  (below) can't stamp `URLSession.shared`'s requests, so they set
  `MockURLProtocol.acceptsUnmarkedRequests = true` in `setUp` (`reset()` clears
  it); they are only as isolated as the requests they make themselves. A
  session made before a test's `setUp` (e.g. in a stored-property initializer)
  carries an older generation and is refused after the first `reset()`: make
  sessions in `setUp` or the test. `MockURLProtocolTests` pins this.
  The statics sit behind one lock: such a request reads them on the loading
  thread while `tearDown`'s `reset()` writes them on the main one, and unlocked
  that crashed the test process (#539). The sign is a test listed as failing
  with no assertion message, then xcodebuild's "Restarting after unexpected
  exit" and a fresh "Selected tests" suite; Thread Sanitizer
  (`-enableThreadSanitizer YES`, `-test-iterations`) reproduces such races.
- **`URLSession`'s async `data(for:)` moves a request's body into
  `httpBodyStream`** before a custom `URLProtocol` sees it, so
  `request.httpBody` reads `nil`; `URLRequest.capturedHTTPBody` drains
  whichever is populated.
- **To order two requests' answers, hold one; don't block in the handler.**
  The session answers every request on one thread, so a handler that waits
  stalls the request it's waiting for. `MockURLProtocol.holdsRequest` keeps
  the requests it matches unanswered until `releaseHeldRequests()`, which can
  be called from inside the handler (`reset()` clears both;
  `test_401_onATokenAlreadyReplaced_retriesWithoutReauthenticating` uses it).
- **`AppState` and `ServerSetupViewModel` build their own client on
  `URLSession.shared`**, so their tests register `MockURLProtocol` process-wide
  (`URLProtocol.registerClass`; see `AppStateTests`).
- **The unit-test host app doesn't start a session.** The host is the real
  app, and its `.task { appState.start() }` (and, on iOS, the foreground
  reachability probe) made requests on `URLSession.shared` while a test had
  `MockURLProtocol` registered process-wide, so a host request could reach
  whichever test was running. Both apps skip them when
  `TestHostDetection.isUnitTestHost` (`XCTestConfigurationFilePath` is set);
  their `init()` still runs, so the UI-test harness and `TVAppLaunchTests`
  are unchanged. UI tests launch the app as its own process, without that
  variable, and are unaffected.
- **The async polling helper `waitUntil` is `@MainActor`**, to match its
  callers; otherwise Swift 6 flags the closure as an unsafe cross-actor send.

`project.yml` sets `TEST_HOST`/`BUNDLE_LOADER` explicitly: XcodeGen's inferred
host assumed the bundle was named after the target.

### Real TLS in unit tests (#466)

`Support/TLSTestServer.swift` is a loopback `NWListener` with a TLS identity
from `Fixtures/TLS/*.p12`, answering every request 200 JSON;
`replaceIdentity` swaps the certificate on the same port, which is how a
"changed" certificate is staged. Against it, `ServerTrustSessionCoverageTests`
runs the API client on a session with a registry of its own (`.shared` knows
nothing of the listener, so a client that passed `.shared` per task fails), the
refusal asserted as `.serverCertificateUntrusted` (default handling, never
`.cancelled`) and reported by that registry, and the player's fetch on
`URLSession.shared`; `TopShelfLoaderTests` runs the API client on
`TopShelfLoader.makeSession(registry:)`. The image loader's and downloads'
ad-hoc sessions are only checked to carry `ServerTrustDelegate`, and the
background router is answered a synthetic challenge; the router's real
challenge and the engine can't be driven from a unit test (both are covered
by the manual run). `TLSFixtures` loads the certificates and builds
`SecTrust`s. The certificates are regenerated by `Scripts/generate-tls-fixtures.sh`
(Homebrew OpenSSL 3 or later; its README is in `Fixtures/TLS/`). The self-signed
pair and the test CA last about 20 years, but **Apple's TLS policy refuses a
CA-issued leaf valid for more than 825 days even under a custom anchor**, so the
name leaves are 800 days and tests that evaluate them pin the verify date
(`SecTrustSetVerifyDate`) inside that window, so they don't rot. The tvOS
unit-test target bundles the same fixtures.

**Removing a test CA from a Simulator** (after `xcrun simctl keychain <udid>
add-root-cert testCA.der` for a manual check of the name case):
`simctl keychain <udid> reset` doesn't remove it, and wipes the app's sign-in.
With the Simulator shut down, delete its row from the trust store instead:
`sqlite3 ~/Library/Developer/CoreSimulator/Devices/<udid>/data/private/var/protected/trustd/private/TrustStore.sqlite3 'DELETE FROM tsettings;'`
(or `WHERE hex(sha256) = '<the CA's SHA-256>'` when others were added on
purpose).

### The shared tests on tvOS

`DionysusTVTests` holds the Apple TV app's own tests and also compiles a
subset of `DionysusPlayerTests` against the tvOS build of the shared code:
everything testing `Core/`, `AppState` and the shared view models, minus
Downloads. The list is `project.yml`'s `includes` on that target. A test of
iOS-only behaviour stays out of the list with a comment saying why; a test
that only partly touches Downloads wraps that part in `#if DOWNLOADS`. Never
change an assertion to make it pass on tvOS.

On tvOS the server configuration lives in the keychain every Apple TV user
shares, not in `UserDefaults`, so a shared test that saves a server must
delete `server.configuration` with `scope: .allUsers` in its `tearDown`
(`ServerSessionStoreTests`, `AppStateTests`, `LoginViewModelTests`), or it
leaks into the next test on tvOS only. `TVAppLaunchTests` checks what the
app's own launch sets up, since the test host runs `DionysusTVApp.init`.

### Adding a unit test

1. Put it in the matching folder: `DionysusPlayerTests/` mirrors the app's
   paths (`Features/Foo/FooViewModel.swift` →
   `DionysusPlayerTests/Features/Foo/FooViewModelTests.swift`); Apple TV-only
   tests go in `DionysusTVTests/`.
2. New files need `xcodegen generate` (each target's `sources:` covers its
   folder). A shared test that should also run on tvOS goes into the
   `DionysusTVTests` target's `includes` in `project.yml`.
3. Anything that talks to `JellyfinAPIClient` uses `MockURLProtocol`, never a
   real server.
4. Prefer a pure helper with a unit test over logic inside a view's `body`.
5. **Wait on state, never on time.** Use `waitUntil { ... }` (5 s, returns the
   moment the condition holds) for anything that settles asynchronously; a
   fixed `Task.sleep`, a run of `Task.yield()`s or a tight elapsed-time bound
   is a guess that fails on a loaded CI runner. A sleep stays only when it is
   the behaviour under test with a short injected duration, or when proving
   something does *not* happen: then name the duration as a constant and say
   what it proves. A `Thread.sleep` in a `MockURLProtocol` handler (holding a
   response so a load can be caught mid-flight) is fine; the test still waits
   on state.

## UI tests

The regressions this project actually shipped were layout and navigation
ones (the rotation-lock break, the Home→Detail push, a `LazyHStack` layout
hang), none reachable from a view-model test. So both apps have an XCUITest
suite, and three things make it deterministic. All are `#if DEBUG` and absent
from a Release binary (`nm -a` on a Release build finds none).

### The launch-argument harness

`Core/UITestSupport/UITestHarness.swift` runs from the app's `init()`, before
`AppState` exists, since `ServerSessionStore` reads `UserDefaults` and the
Keychain as it's made.

- **`-UITestMode YES` is the master switch**: every other `-UITest…` argument
  is ignored without it. Each flag needs an explicit `YES`/`NO` (a bare
  `-Flag` reads as unset).
- `-UITestResetState` clears both, the shared tvOS keychain and the tvOS
  session settings included. The Keychain outlives the app's container, so
  without it one test's sign-in seeds the next test's "first launch".
- `-UITestSeedSession` plants a session, so a test can start on Home.
- `-UITestDisableAnimations` and `-UITestDisableControlAutoHide` remove the two
  timing races; the first also freezes ambient motion
  (`UITestHarness.freezesAmbientMotion`), which otherwise keeps the tree
  moving.
- `-UITestShortPlayerTimers` shortens the Apple TV transport's fade (4 s to
  1.5 s) and the end-credits Next Up countdown (10 s to 5 s), for journeys
  that wait one out to prove something doesn't happen
  (`UITestConfiguration.shortensPlayerTimers`). Opt-in per journey: a
  journey that presses its way around the transport or the card races the
  shorter timers.
- `-UITestEarlyCreditsItem <itemID>` gives that one item `earlyCredits`'
  end credits (from 0:05) under any scenario, so Next Up advances from it
  about 15 s in (`UITestConfiguration.earlyCreditsItemID`). The fake engine
  runs 1:30:00 whatever the title's runtime, so a link's `t=` can't start an
  episode near its end. One item only, so the item advanced to doesn't
  advance again mid-assertion (the Apple TV's auto-advance version
  journeys, #289).
- `-UITestWatchedWhileAway <itemID>` marks that item watched in the stub as
  the app goes to the background, as another device would while it's away
  (`UITestConfiguration.watchedWhileAwayItemID`, #528). A journey pressing
  Home waits for the app to leave the foreground before `activate()`, or it
  never left, and skips where it doesn't: on the iPhone Duo Simulator (CI,
  iOS 27.1) a Home press leaves the app in the foreground.
- `-UITestNightModeScheduledSwitchAfter <seconds>` switches Night Mode the
  other way that long after the first player opens, as a schedule boundary
  would (`UITestHarness.scheduleNightModeSwitchIfAsked`, once a launch), so
  a journey sees the player's notice without waiting for a time of day.
- `-UITestScenario <name>` picks the stub's behaviour (below).
- `-UITestCertificateSwitchPath <suffix>` is `certificateChangesMidSession`'s
  trigger: the first request whose path ends in it is the one the stub starts
  presenting the changed certificate on (`UITestConfiguration.certificateSwitchPath`).
- `-UITestSeedLongSearchHistory` fills Search's history to its cap (#244).
- `-UITestSeedMissingSearchHistory` seeds one recent search for an item the
  stub answers 404 (with an HTML page) for, as one deleted from the server.
- `launch(resetsState: false)` relaunches without the reset, to check what
  survives a relaunch; `launch(extraArguments:)` can force a setting through
  `UserDefaults`' argument domain instead of driving the settings screen.
- `-UITestAccessibleTransport YES` forces the Apple TV player's accessible
  transport, since XCUITest can run neither VoiceOver nor Switch Control.
- `-UITestSimulateVoiceOver YES` makes the iOS app act as if VoiceOver were
  running (`VoiceOverEnabled`, which every iOS view reads in place of the
  read-only environment value), so the controls that only mount under it can
  be driven. Its announcements (`VoiceOverAnnouncement.post`) are recorded as
  the label of a one-point probe over the main app,
  `A11yID.UITest.lastAnnouncement`; only the hero's go through it so far.
  Nothing is spoken: it tests what the app does, not VoiceOver.
- `launch(environment:)` sets the app's environment; `["TZ": "America/New_York"]`
  runs it in another time zone (Night Mode's schedule pickers are checked
  there). `-UITestShowTimeZone YES` mounts a one-point probe whose label is
  the app's `TimeZone.current.identifier` (`A11yID.UITest.timeZone`), so the
  journey can see the zone took.
- `-UITestCustomCaptionStyle YES` stands `SystemCaptionStyle.uiTestStyle`
  (twice the size, yellow, a window) in for the Simulator's caption settings,
  which a test can't change; the Subtitle Style journeys compare the
  cue's height with System and Dionysus.
- Trailers (#34) never leave the app under the harness: `TrailerLauncher`
  records the URL it was asked to open in a one-point probe
  (`A11yID.UITest.openedURL`, its value), which `TrailerJourneyTests` read on
  both platforms. `-UITestYouTubeInstalled` and `-UITestAppStoreLinkOpens`
  stand in for `canOpenURL` (the Apple TV's "Get YouTube" branch). The
  stub's movie 11 has a trailer file (`trailer-01`) and a link, movie 12 a
  YouTube link only.
- The hero's timer, the 3D tilt and the welcome (`-onboarding.welcomeCompleted
  YES`) are switched off through the app's own `@AppStorage` keys straight from
  the launch arguments. `UITestCase.launch` and `TVUITestCase.launch` skip the
  welcome unless a journey passes `skipsWelcome: false`.

### The stub server

`UITestStubURLProtocol` and `UITestFixtureLibrary`, registered with
`URLProtocol.registerClass`. That reaches `URLSession.shared`, which
`JellyfinAPIClient` runs on; `RemoteImageLoader` and `DownloadManager` build
their own sessions and opt in through `UITestHarness.decorate(_:)`. Fixtures
are real `BaseItemDto` values encoded with `JellyfinJSON.encoder`, not checked-in
JSON, so a DTO change is a compile error rather than silent rot.

- **Sign-in**: `/Users/Public` lists the fixture user
  (`UITestFixtureIdentity.userID`, password `UITestFixtureIdentity.password`)
  and a passwordless `Guest` (`passwordlessUserID`, signed in with an empty
  password). `/Branding/Configuration` carries a disclaimer with `<br/>` and
  the splashscreen switched on.
- **Quick Connect** needs a second client to approve the code, so the stub
  approves every code on its first poll; the app's real 5s poll interval is
  left alone. Codes are numbered per run (`quickConnectCode(_:)`), so a
  journey can tell a replacement from the expired one. Approving from the
  Account screen goes through `/QuickConnect/Authorize`:
  `quickConnectApprovableCode` succeeds, `quickConnectUsedCode` gets Jellyfin's
  500 for an already-approved code, anything else 404, and every code 401
  under `quickConnectDisabled`.
- **Discovery** is UDP, which the stub never sees, so under the harness
  `ServerSetupViewModel.defaultDiscovery()` is `UITestServerDiscovery`: every
  scan answers with the stub server, at an `http://` and an `https://`
  address.
- **`https://` runs the real trust policy** (#466). The stub doesn't just
  fail the request: it builds a `SecTrust` for a fixture certificate and asks
  `ServerTrustRegistry` (`ServerTrustPolicy`, as in the app) whether it is
  accepted. Refused, the request fails with a certificate `URLError` carrying
  that peer trust, so server setup offers to trust it, and the registry reports
  the refusal as for a real handshake. Accepted, the stub serves as usual.
  Scenarios: `selfSignedCertificate` (also what every other scenario does for
  `https://`), `nameMismatchCertificate` (`nameLeaf`, issued by `testCA`, valid
  but for the host), `changedCertificate` (a seeded `https://` session with
  `selfSignedA` trusted, the stub presenting `selfSignedB`: the warning at
  launch), `untrustedCertificate` (a seeded `https://` session with no trust
  stored), `certificateChangesMidSession` (`selfSignedA` until the first
  request whose path ends in `-UITestCertificateSwitchPath`, then `selfSignedB`,
  so the warning rises over whatever is on screen) and `lapsedNameCertificate`
  (a seeded `https://` session trusting `nameLeaf`'s two names, the stub
  presenting `nameLeaf` with no anchor: a trust by name that lapsed). The DER fixtures
  (`Core/UITestSupport/Fixtures/uitest-*.der`) are bundled in Debug only
  (Release excludes `uitest-*.der`).
- **State it carries**: deletion (`DELETE /Items/{id}` records the id and every
  list filters it out afterwards, cascading to a show's seasons and episodes;
  the only route matched on method as well as path) and watched changes
  (`watchedOverrides`). Both are per process, so each launch starts clean.
- **Real media bytes for downloads**: `DownloadManager` opens every finished
  file with `AVURLAsset` and fails it if the duration won't load, so
  `syntheticMP4(durationSeconds:)` hand-assembles a ~600-byte MP4. The
  duration must live in the sample table (a track with no samples is
  zero-length whatever `mvhd` says, measured), and `stco` holds an absolute
  offset, so `moov` is built twice. Under `-UITestMode` downloads use a default
  session instead of a background one, which runs in a daemon `URLProtocol`
  can't reach; backgrounding and relaunch resumption stay device-only.
- **Route order matters**: `/Subtitles/` is matched before `/Videos/` (a
  subtitle URL contains both), and `/Attachments/` and images are answered
  ahead of the scenario gate, since failing a decoration under `serverError`
  only obscures what that scenario is about.
- **A delay never blocks the queue**: held responses use `asyncAfter`, never
  `Thread.sleep`, which stalls every request on that session.

**Scenarios** (`-UITestScenario`, documented case by case in
`UITestConfiguration.swift`):

| Scenario | What changes |
| --- | --- |
| `standard` | Two libraries, movies, a two-season show, a box set, a playlist |
| `emptyLibrary` | Every list is empty |
| `serverError` | Browse endpoints 500; sign-in still works |
| `unauthorized` | Browse endpoints 401 once per path, then succeed (silent re-auth) |
| `revokedSessions` | Password sign-in and a Quick Connect token's `/Users/Me` answer 401; Quick Connect still signs in |
| `showTrailers` | The show has a YouTube trailer, Season 1 a trailer file and S1:E2 (where Play lands) a YouTube trailer (#34): iOS's show page lists the show's and the season's in its rail, the Apple TV all three in Trailer's menu, broadest first |
| `showInCollection` | The box set holds the show as well as its movies, so the show's page has an "Included In" rail |
| `offline` | Every request fails as unreachable |
| `noDeletePermission` | `CanDelete: false` everywhere, `DELETE` refused |
| `folderlessSeasons` | Made-up seasons, so Delete Season goes episode by episode |
| `watchedEpisodes` | Season 1's episodes all watched, so Delete offers All Watched (3 of 6) |
| `watchedEpisodesPartialFailure` | `watchedEpisodes`, with S1E3's deletion refused, so All Watched stops at 2 of 3 |
| `multipleVersions` | Several versions of some titles (movie 1 in 4K HDR10 and 1080p, movie 2 as Original and Director's Cut, Season 1 in 4K and 1080p, Season 2 mixed); `/PlaybackInfo` filters by `MediaSourceId` |
| `noPlaylistEditPermission` | Every playlist's permission lookup 404s; adds and removals 403 |
| `slowLogoImage` | Every logo held 18s from its own request, never cached or shared between views, so the watched view shows its fallback |
| `slowSubtitleFonts` | A server transcode with its font attachments held, to prove fonts don't gate the script |
| `showWithoutEpisodes` | The show's seasons with no episodes and no Next Up |
| `customHTTPPort` | Nothing answers on 8096, so the HTTP fallback asks for the port |
| `quickConnectDisabled` / `quickConnectExpiring` / `quickConnectPending` | Quick Connect off; the first code expires; no code is ever approved |
| `hiddenUsers` | `/Users/Public` lists nobody, so sign-in is a username/password form |
| `slowScan` | Discovery finds one server, then keeps scanning for two minutes |
| `slowVideoDownload` | A download's stream held, so the tab can be opened mid-download |
| `slowPlaybackInfo` | `/PlaybackInfo` held, so the Apple TV player can close while loading |
| `failingDetail` / `failingHome` / `failingLibrary` | `movie-03`'s item, Home's hero query, or the Movies listing answers 500 |
| `failingPlayerEpisodes` | A whole show's episode listing (no season) answers 500: the player's episode list (#33) offers Retry |
| `slowBoxSet` / `emptyBoxSet` | The box set held, or empty |
| `slowItems` | Every list of items held (Home and a library loading on Apple TV) |
| `slowPublicUsers` | `/Users/Public` held, so Change Server can be checked while Who's Watching? loads (Apple TV) |
| `slowSignIn` | Signing in held, so a seeded session's launch stays on the Apple TV splash past its spinner's delay |
| `largeCast` | Ten people on a movie, so Cast & Crew runs far past the action row |
| `noBackdrop` | Items fetched on their own have no backdrop |
| `missingTileArtwork` | The part-watched movie's artwork 404s |
| `manyGenres` | 120 genres, so the Genre list scrolls, long enough for the fast-scrolling bar |
| `manyLibraries` | Seven libraries incl. Music, so the Apple TV sidebar folds them |
| `manyUsers` | Six users, more than Who's Watching? fits in a row |
| `librariesFailAtFirst` | `/Views` 500s for five seconds, then succeeds |
| `thinDynamicRails` | Home's dynamic rails nearly all too thin, so it keeps loading |
| `decadeRails` | Home's only dynamic rails are decades; just "2010s Movies" has enough titles |
| `skipIntro` / `earlyCredits` | An intro from 0:00 to 83:20, listed twice (a copy ending 20s sooner first, as from two segment providers); credits from 0:05 on every episode and playlist member (Next Up at once, where something follows) |
| `audioOffsetUnavailable` | The fake engine reports the audio offset unavailable (a server transcode's case), so the player hides its offset controls |
| `transcode` | `/PlaybackInfo` gives every source a `TranscodingUrl`, so the player loads the fake engine on the server-transcode route (`isRemoteHLS`) and Night Audio reports unavailable |
| `rebuffering` | The fake engine stalls 2 s into playback, reporting `.buffering` for 3 s (the Apple TV's stall spinner) |
| `slowSeek` | The fake engine holds every seek in `.seeking` for 3 s before it lands (the Apple TV's spinner on a long jump) |
| `introBeforeResume` | An intro from 0:00 to 1:00 and `slowSeek`'s held seek, so a resume sits at 0:00 over the intro until it lands (no Skip until then) |
| `reconnecting` | The fake engine reports `.reconnecting` for 4 s, 2 s into playback: "Reconnecting…" under the spinner |
| `pictureInPicture` | The fake engine reports PiP possible, so the player shows its button; starting it reports PiP active, then inactive 3 s later (a return from the system's window) |
| `anamorphicVideo` | The fake engine's video is anamorphic (720×576 coded, shown at 16:9) and its PGS cue's canvas is that coded frame, as AetherEngine reports a DVB or DVD plane |
| `scrubThumbnails` | Every item carries a trickplay track (`UITestTrickplay`: one 2×2 sheet, a solid colour per tile, a still a second) when `Fields` names `Trickplay`; the scrub bubble's last still is logged to `A11yID.UITest.lastScrubPreview` as "320×180 red", since XCUITest can't read the bubble mid-drag |

### The fake playback engine

`PlaybackEngineFactory` hands the player `PreviewPlaybackEngine` (with its
clock running) under the harness, so there's no video surface and the
transport is plain SwiftUI XCUITest can drive. Decode, HDR, transcode and
seek stay device checks.

- Its track selection is real (`selectAudioTrack`/`selectSubtitleTrack`),
  since the styled-subtitle path hangs off `onSubtitleTrackChange`.
  `selectSubtitleTrack` also publishes a cue for `SubtitleOverlayView`'s own
  path, with text that differs from the styled fixture's
  (`plainSubtitleCueText`), so a journey tells the two renderers apart rather
  than inferring one from the other's absence.
- Two more tracks, after the ASS one so its ordinal and the Apple TV panel's
  rows stay put, publish the cues the overlay places itself (TQ-13): Signs
  (WebVTT) an `\an8` and a `\pos` text cue, PGS one bitmap on a 16:9 canvas
  taller than the 2.4:1 picture. `PlacedSubtitleJourneyTests` checks their
  frames against the picture rect, which the overlay exposes under the
  harness only (`A11yID.Player.subtitlePicture`), as it does the bitmap
  (`imageSubtitle`; VoiceOver has nothing to read in a picture of text).
- Its canned ASS track is paired with an embedded ASS `MediaStream` whose
  `index` deliberately doesn't match the track's id, so the ordinal mapping is
  really exercised.
- It reports no font attachments, so every styled-subtitle journey takes the
  fetch path (the transcode and offline shape).
- **libass is not faked**: `StyledSubtitleJourneyTests` renders a real script
  (`UITestStubURLProtocol.assScript`; arbitrary bytes parse to zero events). It
  has a bottom-aligned and an `\an8` cue, so a journey checks a top-aligned
  sign stays on the picture by its frame (it failed against the old geometry,
  y 7 against a floor of 150). libass composites one bitmap, so journeys assert
  on the overlay's accessibility label, the cue text VoiceOver gets.
- `togglePlayPause()` really toggles: when it did nothing, every journey that
  pressed Play/Pause tested nothing.

### Selectors

Tests address elements by `A11yID` (`Shared/Accessibility/`), compiled into
both the app and the tests, so a renamed identifier is a compile error, not a
timeout. **Never select on an accessibility label**: labels are localized.
When something can't be found, dump `XCUIApplication.debugDescription` and
read the real tree; every rule below came from doing that.

- **Identify controls, not screen roots.** An identifier on a container
  sometimes scopes to it and sometimes overwrites every descendant's own
  (measured both ways; documented in `A11yID`).
- **iPhone's tab bar drops the identifier** set inside `.tabItem` (it becomes
  a `UITabBarItem`); iPad keeps it. The `TabBar` screen object falls back to
  tab order.
- **A media tile's identifier is rarely unique on screen, and not every copy
  is safe to tap.** The hero carousel's off-screen paging copies take a
  synthesized tap at whatever is really there (a different item's page, no
  error, `isHittable` fooled too); `Screen.onScreenMatch(identifier:in:)`
  picks the copy within the screen's width. A `LazyHStack` card past the first
  viewport fails with "Activation point invalid", so
  `HomeScreen.openLibrary(_:)` swipes the rail once first. A tile below the
  fold once took no tap on a loaded runner, so `HomeScreen.openItem(_:)` taps
  through `XCUIElement.tapToLeave()`, which retries only while the tile is
  still on screen.
- **`.accessibilityElement(children: .ignore)` makes a row report as `Other`,
  not `Button`**, so `app.buttons[id]` never resolves; query
  `app.descendants(matching: .any)[id]` (or add `.isButton` back, as
  `ChapterPickerOverlay` does). The same goes for tvOS menu rows and an
  adjustable SwiftUI element.
- **A subscript matches labels as readily as identifiers**:
  `app.buttons["Sign Out"]` finds both a dialog's button and the row that
  raised it. Scope dialog buttons to their container
  (`app.sheets.buttons["Sign Out"]`).
- **A `TextField` in a SwiftUI alert loses its identifier** (the alert's
  buttons keep theirs); select the alert's only text field. On tvOS a
  `.confirmationDialog`'s buttons lose theirs too, so the app's questions are
  covers of its own.
- **iOS 18 differs from 26 and later** (#259): the back button has no `BackButton`
  identifier (use `app.navigationBackButton`); XCUITest won't scroll a
  horizontal row to an off-screen control and `isHittable` throws for one
  (judge by frame, as `CollectionScreen.openFilter` does); iPad split views
  overlay the sidebar in portrait unless `.balanced`.

### The Apple TV journeys

`DionysusTVUITests` drives the app with `XCUIRemote`, against the same stub
and launch arguments (`TVUITestCase.launch`); selectors live under
`A11yID.TV`.

- **Focus moves only by remote presses** (`TVUITestCase.press`), so a journey
  reads as the presses a person would make.
- **Focus settles asynchronously**, after a press and after data arrives, so
  check it with `TVUITestCase.waitForFocus`, never a bare `hasFocus` read. A
  failed wait attaches the element tree to the result. `waitForFocus` checks
  once a second; poll when something must land sooner.
- **After playback, focus restored to a rail tile can go unreported**
  (2026-11-04): Menu from the detail page back to Home lands on the
  Continue Watching tile (its `@FocusState`, UIKit's focused item, the lift
  in the recording, and Right going on to its neighbour all say so), yet no
  element reports `hasFocus` until the next move. It failed 7 of 8 CI
  attempts on tvOS 27.0 and about half of attempts locally under CPU load
  (`yes` × 10). Not seen in 12 of 12 runs under load of the same pop without
  the player first, nor of the hero's pop after playback
  (`test_heroPlay_startsPlayback_andLeavingItLandsOnTheDetailPage`, where
  tvOS's own pick is the target); not from Home's refresh (skipping it
  changed nothing). Unconfirmed lead: after the full-screen player, Home's
  restore (`tvClaimsFocus` moving focus from the hero's Play, tvOS's pick,
  to the tile) doesn't reach accessibility. So
  `test_play_thenMenu_returnsToTheDetailPage` waits with
  `waitForFocusOrLift`: with nothing reported focused, the tile drawn larger
  than an unfocused one of its shape beside it stands in. That passes
  whether or not VoiceOver announces the tile on landing, which is
  unverified and needs a check on the Apple TV.
- **Rails are lazy**: only what's on screen is in the tree, so a journey
  presses down to a later rail rather than querying for it, and walks a row to
  reach its end (a See All).
- **The sidebar's state is read from how many of its rows are enabled**
  (one, the anchor, collapsed; every row open, `TVShellNavigation.focusableRows`)
  and polled (`waitForExpanded`/`waitForCollapsed`,
  `TVShellJourney.isCollapsed`). Not from its width: on tvOS 27 the one row
  left reports the whole rail's frame, and on tvOS 27.2 the container goes on
  reporting its open 520pt width after the rail has closed (2026-11-05).
- **Helpers**: `launchAtHome` waits for the hero's Play; `launchAtHomeTile`
  (or `focusFirstRailTile`) moves to Continue Watching's first tile;
  `openDetailFromFocusedTile` and `playFromFocusedTile` reach a detail page
  and the player.
- **The player's focus is read from a marker** (`A11yID.TV.Player.focus`),
  since the player draws focus from its own state, not the focus engine.
  Transport journeys pass `-UITestDisableControlAutoHide YES` unless checking
  the fade. The logo fallback is read from `A11yID.Media.heroLogoFallbackVisible`.
- **A SwiftUI `Menu` doesn't report focus where a journey looks**: the
  button's focus is on an unnamed child, a row's on the `Cell` around it,
  and on tvOS 27 a submenu's rows lose their identifiers (on the Button and
  its Label alike; 26.5 keeps them), keeping only their labels.
  `MoreActionsJourneyTests` reads focus through `isFocused` and finds
  submenu rows by identifier or by the stub's titles, which aren't localized
  copy.
- **What XCUITest can't do on tvOS**: type reliably into a `SecureField`
  (journeys stop at the password field; sign-in is `LoginViewModelTests`'),
  drive the alphabet index (it needs a held scroll), read a hint or an
  announcement, run VoiceOver, or turn on an accessibility display setting.
  idb's arrow keys don't reach the system keyboard either. Those are checked
  by hand (below).

### Accessibility audits

`AccessibilityAuditTests` (one per app) runs `performAccessibilityAudit()`
over every screen the app can reach: about ten lines per screen, and the only
tests that can fail for a reason nobody thought to assert.

**They gate on structural issues only**: `.elementDetection`, `.hitRegion`,
`.sufficientElementDescription` and `.trait` (`.action` and `.parentChild` are
macOS-only). An unlabeled control, a label that isn't human-readable, a trait
contradicting the element: a bug on any reading. **Not gated**: `.contrast`,
`.dynamicType` and `.textClipped`, 145 of the 154 issues `.all` reported over
the twelve screens of 2026-09-06. They come from deliberate app-wide choices
(the secondary caption colour, fixed-size tiles whose one-line captions can't
grow without reflowing every grid), so turning them on would mean 145
suppressions, a rubber stamp. **If you widen `auditedTypes`, fix the findings
rather than suppressing them.**

Suppressions are scoped to a kind of element, not an audit type
(`isKnownAcceptable`): the system keyboard (any `.key`, and the QuickType
cell on the New Playlist form), UIKit's 20.5pt "Clear text" button in
`.searchable`, and the hit region of non-interactive `StaticText` metadata
lines. On tvOS the hit region of static text is suppressed throughout, since
nothing is pointed at. `auditCurrentScreen(underModal: true)` lets through one
exact shape (an `.elementDetection` "Potentially inaccessible text" issue
with no element) for audits taken under a modal that dims the screen behind
it; everything in the modal is still audited.

### Writing a journey

1. iOS journeys go in `DionysusPlayerUITests/Journeys/` with their selectors in
   a screen object in `Screens/`, so tests read as user intent; Apple TV
   journeys go in `DionysusTVUITests/` with helpers in `Support/`.
2. **Add a new identifier to `A11yID` in the same change that applies it.** A
   constant nothing uses looks like a selector and never resolves.
3. Launch through `UITestCase.launch(...)`/`TVUITestCase.launch(...)`, never a
   hand-built `XCUIApplication`: that's where the flake mitigations live.
4. New files need `xcodegen generate`. Add a journey to a smoke plan only if it
   belongs in the PR gate; keep those plans small.
5. **Check it fails.** Break the thing it covers and watch it go red.
   `testOpeningAnItemFromHome` once passed with `PosterCard`'s destination
   broken, because `.firstMatch` resolved to the hero's tile.
6. **Wait on state, not time.** A journey never sleeps to let something
   happen: wait for the element, the focus (`waitForFocus`, the player's
   `waitForPlayerFocus`) or the value the app produces, with a timeout that
   is a ceiling, not a delay (`steadyLabel(of:)` waits for a ticking label
   to hold still after a pause). A sleep stays only to prove something does
   *not* happen (a fade that shouldn't come, a repeat that should have
   stopped, the shell's three-second sidebar fallback): then it is a named
   constant or has a comment that says what the duration proves, and a
   player timer it waits out is shortened with `-UITestShortPlayerTimers`.
   A wait for something to go is `poll { !element.exists }`, never
   `XCTAssertFalse(element.waitForExistence(…))`, which returns at once
   while the element is still on its way out and otherwise always takes
   its whole timeout. Polling
   loops (`poll`, `awaitStillAfterTyping`) are not sleeps.
7. **A tap straight after `typeText` goes through
   `awaitStillAfterTyping(keyboard:)`.** On the iPad, from iPadOS 27, the
   keyboard leaves for a moment after XCUITest types and comes back, and a
   layout above it holds still meanwhile, then jumps: the tap lands where the
   button was. The helper waits for the keyboard first, then a still frame.
   The iPad's number pad is a popover from 27.2, whose first outside tap only
   closes it, so a screen typed into on it submits by itself (the Quick
   Connect approval code), asks the iPad for the docked keyboard's number
   layer instead (the HTTP-port alert, #438), or the audit closes it first. Closing it leaves
   the field focused, and the pad comes back with the next dialog, eating
   that dialog's tap too: a button that opens a dialog over a field drops
   its focus first (`DownloadsQualityLadderView`'s Reset All).
8. **A `dionysus://` link (#406) reaches a running app through
   `XCUIDevice.shared.system.open`.** `XCUIApplication.open` relaunches the
   app with the link (seen in its log), so the link lands during a cold
   launch's restore: right for a cold-launch journey, wrong for anything
   about the app already running (`DeepLinkJourneyTests.openLink`). A
   toast can be gone before either returns, so read what it announced
   under `-UITestSimulateVoiceOver` (`HomeScreen.lastAnnouncement`) rather
   than the capsule. By hand, `Scripts/deeplink.sh '<link>' [udid]` opens
   one on the booted Simulator (`xcrun simctl openurl`). The grammar is in
   "Deep links for debugging and tests" below.

**An intermittent failure may be a crash, not flake.** The tell is an empty
`app.debugDescription` (`Query chain: Find: Target Application`) with
"Restarting after unexpected exit, crash, or test timeout" in the log. Look
for a `Dionysus-*.ips` in `~/Library/Logs/DiagnosticReports/` before touching
the test; its stack names the trapping accessor. That's how the suite found
bulk delete trapping in SwiftData (`DownloadsRow` held the live model).

**Keep both base classes' `setUp`/`tearDown` synchronous, and never make a
test method `async`.** In Xcode 26 a UI test with `continueAfterFailure =
false` and an async `setUp`, `tearDown` or test has its runner terminated at
its first failure, so the plan's `retryOnFailure` never runs (Apple's known
issue 108565878, [forum thread 809989](https://developer.apple.com/forums/thread/809989));
until 2026-10-09 every iOS UI failure in CI was final. A retried failure shows
as "Iteration 2 of 5" in a nightly's log (five attempts; see "Flaky tests").

## Deep links for debugging and tests

`dionysus://` links (#406) open any place, title or playback on both apps,
so a debugging session or a journey can go straight to the screen it's
about instead of tapping its way there. They exist for this: nothing in the
app makes, copies or shares one, and they navigate and play, never change
data (no sign-in, sign-out, delete, watched or favourite). How each app
applies them is in `DionysusPlayer/Core/DeepLinks/CLAUDE.md`.

**Opening one by hand**, on a Simulator only:

```sh
Scripts/deeplink.sh 'dionysus://play/<itemID>?t=1:02:03&stats=1'   # the booted Simulator
Scripts/deeplink.sh 'item/<seriesID>?season=2' <udid>                # the scheme is optional
```

Quote the link (`?` and `&` mean something to the shell). The script wraps
`xcrun simctl openurl`; it never reaches a physical device. A link sent
while the app is signed out is held through sign-in (10 minutes at most);
one sent to a closed app opens it and applies once the session restores.

**In a journey:** on iOS, `XCUIDevice.shared.system.open(url)` reaches the
running app (`DeepLinkJourneyTests.openLink`, which also accepts the
system's "Open in Dionysus?" prompt); `XCUIApplication.open` relaunches the
app with it, which suits only a cold-launch journey ("Writing a journey",
rule 8). On the Apple TV `app.open(url)` is what the journeys use. The stub
server's ids are `UITestFixtureIdentity`'s (`primaryMovieID`, `seriesID`,
`playlistID`, `moviesLibraryID`, `personWithBioID`, `missingItemID` for a title or person that's gone…).
A journey whose subject isn't the path to a page may open the page by link.

**Ids** are Jellyfin's: on a real server, the web client's address bar
(`#/details?id=…`) or `/Items`. A stream index is Jellyfin's
`MediaStream.Index`, as `/Items/<id>/PlaybackInfo` reports it (not the
engine's track id).

| Link | Opens |
|---|---|
| `home`, `search?q=<text>`, `downloads` (iOS) | That tab; Search runs the query. On the Apple TV, `downloads` lands on Home and says why |
| `profile[/<page>]` | Profile, or a page: `account`, `appearance`, `playback`, `playback/advanced`, `playback/night` (Night Mode), `downloads` (iOS), `about`, `about/license`, `about/privacy` |
| `quickconnect/approve?code=<6 digits>` | Quick Connect approval with the code filled in, never submitted |
| `library/<libraryID>` | The library's grid; `sort=title\|dateAdded\|releaseDate`, `order=asc\|desc`, `genre=`, `studio=`, `filter=favorites\|unwatched\|watched` |
| `item/<id>` | The title's page, pushed on Home; `season=<id or number>` (a show), `section=cast\|chapters\|details\|similar` |
| `downloaded/<itemID>` (iOS) | The download's page, offline too |
| `person/<id>` | A cast or crew member's page (#18), pushed on Home. One that's gone says "This Person Can't Be Found" (the Apple TV offers Go Back) |
| `play/<id>` | Plays what the page's Play would, over that page: a show or season its next episode, a playlist its Play target with the rest queued, a collection its first title alone |
| `play/<id>?…` | `t=<seconds or [h:]m:ss>` (`t=0` restarts), `chapter=<n>` (1-based), `source=<mediaSourceID>`, `audio=<index>`, `subtitle=<index or off>`, `stats=1`, `playlist=<id>` (that member, the rest queued), `offline=1` (iOS: the download). A play link never asks which version: `source`, else the remembered pick, else the server's default |
| `play/<id>?from=topshelf` | **The Apple TV's Top Shelf Play.** Asks which version as the page's Play would (#289): the question over the title's page when the title has no resume point, or nothing remembered is still listed. `source=` still wins. A shelf link without it (an older carousel) plays as a plain link, and so does any link with it on iOS, which has no Top Shelf |
| `play/<id>?mode=direct\|transcode&bitrate=<bps>` | **DEBUG builds only.** For that session, instead of Profile's Streaming and Max Bitrate. `transcode` allows the server to transcode (Allow Transcoding) but doesn't force it; a low `bitrate` does. A bitrate alone allows transcoding; with `mode=direct` it's ignored |
| `server?url=<address>` | **DEBUG builds only**, and only with no server set up: server setup with the address filled in, past the welcome. Connects to nothing until you do |

Any link also takes `server=<ServerConfiguration.id>` and `user=<userID>`,
and is refused (with a toast) for a server or user other than the signed-in
one; it never switches. Overrides apply to the one session or page they
open and are never stored.

**What goes wrong is said, never silent**: a link always lands somewhere
sensible, and a toast (also a VoiceOver announcement, which journeys read)
says what it couldn't do: an unreadable link or parameter, a title or
library that can't be found, a season, section, chapter, track or version
the title lacks. An unreadable parameter is skipped and the rest applies.
Release builds don't read `mode`, `bitrate` or `server`.

## Where they run in CI

Each UI-test job's "Build and test" step has its own timeout, ending 10 minutes before the job's (counted from the job's start, so setup, boot and a Duo pose come out of it), so a hang fails that step and the bundle and logs still upload (the job timeout cancels the job with no log and no upload). The full plan's jobs get 150 minutes: the Duo's build and plan take 92 to 96, and at 120 three Duo legs ran out of time in two nightlies with every test passing (2026-11-10 and 11). Since #480 (2026-11-17) the full iOS plan is also split in two per environment (below): unsplit it ran past 150 on the iPad and the Duo, every test passing, once iOS 27 slowed the iPad's tests to about 115 minutes (27.0) and 127 (27.2) against 83 on iOS 18.6.

**iOS** goes through one reusable workflow, `.github/workflows/ui-tests.yml`,
which owns the matrix. A PR into `develop` runs the smoke plan; a PR into
`stable`, the nightly and a release run the full plan, and no smoke (the full
plan holds every smoke journey).

**A PR into `stable` and a release reuse a passing run on the same tree.**
With `reuse-passing-run` (on `ui-tests.yml` and `tv-ui-tests.yml`, set only
by `pr-checks.yml`'s `ui-full`/`tv-ui-full` and by `release.yml`), an earlier
successful `release.yml` or `nightly-ui-tests.yml` run whose commit has
exactly this tree stands in for the suites: the test jobs are skipped and
each required check passes, linking that run in its summary
(`Scripts/ci/tested_run.py`, `.github/actions/find-tested-run`). Any change,
or a failed lookup, runs the suites. Every caller grants `actions: read`,
since GitHub checks a called job's permissions up front. The nightly never
reuses. A nightly counts though it retries a failing iOS test and these gates
don't: a test that passed on its retry is what `gh run rerun --failed` would
accept anyway (Benjamin, 2026-12-11).


| Device | iOS | Why | Smoke (`develop` PRs) | Full plan |
| --- | --- | --- | --- | --- |
| iPhone 16, iPad (A16) | 27.2 | The newest release runtime on the `xcode-27` image; 27.0 until 2026-11-16, when image 20261112 stopped Xcode 27.1 seeing its Simulators (#473) | ✓ | ✓ |
| iPhone 16, iPad (A16) | 18.6 | The deployment floor | | ✓ |
| iPhone Duo, closed | 27.1 | The outer display | ✓ | ✓ |
| iPhone Duo, open | 27.1 | The inner display, held wide | ✓ | ✓ |
| iPhone Duo, book | 27.1 | Partly folded, held wide: the fold layouts | | ✓ |
| iPhone Duo, tabletop | 27.1 | Partly folded, held tall | | ✓ |

Every leg builds with **Xcode 27.1 on GitHub's `xcode-27` image**, as every
other job here does (2026-10-20): AetherEngine 7.43.0 and later don't compile
with Xcode 26 ("sending 'codecpar' risks causing data races"), and the engine
is built and tested only with Xcode 27.

iOS 18 is the only place the pre-26 branch of an `#available(iOS 26, *)` check
runs. It gated `develop` PRs from 2026-10-20 to 2026-10-29, and now runs with
the full plan only, to keep `develop` PRs quick. The `xcode-27` image carries no iOS 18
runtime and Xcode won't download one (`-downloadPlatform` answers "not
available", exit 70), but `macos-15` carries 18.6: `ui-tests.yml`'s
`floor-runtime` job copies that runtime image (about 8.5 GB) into the Actions
cache, once, and the floor jobs install it before building, with `simctl
runtime add` on the Apple-signed cryptex image inside that bundle
(`Restore/*.dmg`): since the image of 2026-12-16 (CoreSimulator 1215) the
bundle itself is refused as unsigned ("missingSignature"). They restore it up to twice: a download of the image can
stall and give up ("The operation cannot be completed in timeout", 2026-12-16),
which reads as a miss, so only the second try's miss stops the job. Xcode 27.1 runs an iOS 18.6 Simulator. The models are the
same on both versions (the 16, since the 17 can't run iOS 18), so a failure on
one OS isn't a screen-size difference. Locally the Mac has the iOS 18.6
runtime with the same iPhone 16 and iPad (A16). Each environment runs with
`fail-fast: false` and uploads its `.xcresult` as
`ui-test-results-<plan>-<device>-iOS-<version>-part-<n>` (the Duo's,
`ui-test-results-<plan>-iPhone-Duo-<pose>-part-<n>`; the Apple TV's,
`tv-ui-test-results-<plan>-tvOS-<version>-part-<n>`) when it failed, **when
a test passed only on a retry** (`build-and-test`'s `retried` output) **or
when the job was cancelled**: a green job's bundle is the one place to see
what the first attempt met, and `xcodebuild`'s output reaches the job's log
only when the step ends, so a cancelled job otherwise leaves nothing (#480:
two iPad smoke jobs cancelled mid-plan, about 15 and 20 minutes in, inside
every timeout, with no cause left behind).

**Each environment's plan runs as parts** ("iPad, iOS 27.2, part 1 of 2"),
split by test class with `Scripts/ui-test-shards.py` as the Apple TV's is:
the full plan in two (`shards: 2`, from `pr-checks.yml`'s `ui-full`, the
nightly and `release.yml`), the smoke plan whole ("part 1 of 1", since it
selects single tests). A last job per environment, under the environment's
own name (`iPad, iOS 27.2`, `iPhone Duo book, iOS 27.1`), is the check the
rulesets require. It passes only when every part left a `success` result
(`Scripts/ci/check-part-results.sh`, reading the small
`ui-part-result-…-part-<n>` artifact each part uploads): `needs` can't tell
a matrix's jobs apart, and a part whose runner was lost leaves no result,
which fails it. A
second bundle, `UITestResults-attempt-2.xcresult`, comes with it when the
plan was run again after the test runner crashed (below).

**The iPhone Duo** runs on iOS 27.1, its only runtime; the image carries it
and the `iPhone Duo` device type. One job per pose (`duo-poses`) boots it,
sets the pose, then builds and runs the plan on it. Nothing on the command
line can fold the Simulator (`simctl`, `devicectl` and `XCUIDevice` have no
pose), so `Scripts/duo-pose/set-duo-pose.sh` presses Device Hub's buttons
through the Accessibility API (the image's bash is trusted for it) and checks
with `devicectl` which display is active and how the phone is held; open and
book look the same from outside the app, and to XCUITest too, so the job
passes the pose to the tests as `TEST_RUNNER_DUO_POSE` (`UITestCase.duoPose`;
locally, set it on `xcodebuild`), for a journey whose layout clears only a
partly folded fold. The Simulator can stop following
Device Hub (the pose drawn, the phone on its old display) until it reboots,
so a pose that doesn't take, or whose buttons Device Hub never draws, gets
one reboot and a second try, then, on CI only, a last try with Device Hub
quit and relaunched and the Simulator rebooted again (nightly of 2026-12-16:
book pressed, the outer display kept, before and after a reboot). Not on a
Mac: a fresh Device Hub connects to every paired network device, which wakes
an Apple TV and, over CEC, its TV. Locally the
script needs Accessibility access for the terminal, the Duo selected in
Device Hub, and the Mac awake (`caffeinate -d`): a locked screen hides Device
Hub's window.

On the Duo the tabs sit in the vertical side bar, as toolbar buttons whose
identifiers, on a tab's root, come and go: one launch can draw them
unidentified and identify them a moment later. `TabBar`'s last fallback counts
a toolbar button that is unidentified or a tab's (`A11yID.Tabs.prefix`), so it
keeps the same tab either way; choosing "unidentified" once and waiting on it
failed the empty-library harness test on every pose. Journeys that turn the
device skip (`skipWhereXCUIDeviceCannotRotate()`: `XCUIDevice` can't turn
it), and held wide a detail page's book spread replaces the hero
(`AssetDetailScreen.isBookSpread`).

**Apple TV** has its own reusable workflow, `.github/workflows/tv-ui-tests.yml`:
an Apple TV 4K (3rd generation) with Xcode 27.1 on GitHub's `xcode-27` image,
one job per tvOS version. `TVUITests-Smoke` runs on tvOS 27.2 on PRs into `develop`;
`TVUITests` on 27.2 nightly, on PRs into `stable`, and in `release.yml` before
`tvos-build` archives anything. The tvOS unit tests and `tvos-build` use
the same Xcode and image, so what's tested is what ships: built with Xcode
26.6, the app got tvOS 26's focus rendering on tvOS 27, light labels on a
focused button's white platter. `pr-checks.yml`'s Release build compiles the
Apple TV app and its extension as well as iOS, with the same Xcode 27.1. Every
tvOS job picks its Simulator through `.github/actions/build-and-test` (that
device type on exactly tvOS 27.2, created when the image has none), never by
name: image 20261104.0337.1 (2026-11-05) carries tvOS 27.0 but no Apple TV 4K
(3rd generation) on it, and `pr-checks.yml`'s and `release.yml`'s tvOS unit
tests, then named by destination, failed there. A failed job uploads
`tv-ui-test-results-<plan>-tvOS-<version>-part-<n>`.

The full plan runs as **four parallel jobs** (`shards: 4`), split by test class
(`Scripts/ui-test-shards.py`, weighted by test count, so a new class needs
no edit), each giving a failing test **up to five attempts**. A last job named
`Apple TV 4K, tvOS <version>` passes only if every part did, so the required
checks keep their names. Shard only a plan that runs whole classes: the smoke
plan selects single tests and stays one job.

**The package cache** (`setup-ios-project`): `.build/SourcePackages` is
restored by every job and written only by the nightly on `develop`, because
the repository's 10 GB Actions cache already holds the iOS 18.6 runtime
(about 8.8 GB) and a save per PR scope or tag (about 0.93 GB each) would
evict it. The key is the OS, the Xcode version, the hash of every
`Packages/**/Package.swift` and the hash of `project.yml`'s `packages:` block;
there are no `restore-keys`, since an older checkout fails with "enables
traits on package ... that declares no traits". After a pin change, jobs
resolve cold until the next nightly. Every `xcodebuild` call passes
`-clonedSourcePackagesDirPath .build/SourcePackages`.

**The nightly unit flake hunt** (`Unit flake hunt / iOS` and `/ tvOS` in
`nightly-ui-tests.yml`) runs the unit suites on an iPhone 16
(iOS 27.2) and an Apple TV 4K (tvOS 27.2), five times over with
`-run-tests-until-failure`, in random order. xcodebuild has no
`-test-execution-ordering` flag, so the order comes from `UnitTests-Random`
and `TVUnitTests-Random`: copies of the unit plans with
`"testExecutionOrdering": "random"` in `defaultOptions`, listed in `project.yml`
and used nowhere else. The hunt is **allowed to fail** (`continue-on-error`, no
ruleset requires it) and never retries, which would hide what it hunts. When it
reports a failure, open the job's summary: a test that fails in some orders
but not the PR plans' is order-dependent, shared state to isolate; one that
fails on a later iteration is flaky. Fix it, or file it with the log, rather
than waiting. Once it has been green 14 nights running, consider random order
for the PR plans too (a later decision, not made). **Change a unit plan and its copy
together**: `Scripts/ci/test_random_plans.py`, in the PR's "CI scripts" job,
fails when a pair differs in anything but the order and the configuration's id
(TQ-26).

- **Not tvOS 26.5, and not `macos-26`** (#319): on tvOS 26.x XCUITest reads
  a stale accessibility tree (frames live, but every sidebar row Disabled and
  a page the shell opened absent), in CI most of the time and on the Mac
  every time, while the screen, idb and VoiceOver all show it right. Nothing
  inside a launch brings it back, so journeys can't wait it out. It isn't the
  app, Xcode, the runtime build or the host; it's settled as a limitation,
  not chased further. So 26.5 runs nightly only, as `tvOS floor smoke tests`
  with `allow-failure`, and **since 2026-12-03 a journey skips on tvOS 26
  unless its class says `runsOnTVOS26`** (`TVUITestCase`): only launch, Home
  and onboarding do, the smoke journeys that never moved through the
  sidebar or opened a page and passed on every 26.5 nightly. Before that the
  stale tree failed journeys on seven of the eight red nights from
  2026-11-23 to 12-01, which said nothing; now red means the app failed on
  the floor (or the runtime went, #515).
  A new journey skips there by default. Floor checks of navigation are by
  hand: the remote through idb
  (`idb ui key --udid <udid> <code>`: up 82, down 81, left 80, right 79,
  Select 40, Menu 41), `idb ui describe-point` on the focused item, and
  `xcrun simctl io <udid> screenshot`. A journey's own launch arguments
  (`launch` in `TVUITestCase`) put the app on the stub through `xcrun simctl
  launch`.
- **The first test's warm-up**: on tvOS 27.0 in CI the first UI test sometimes
  read a tree seconds behind the app, failing its retry too, while
  every later test and a job re-run passed. So before the plan the workflow
  runs one journey as a warm-up (`warm-up-test`), its result ignored. "Running the tests" has the local warm-up. The iOS jobs warm up too, on `UITests-Full` only, with
  the Add to Playlist audit: in the first launch after boot a menu could
  ignore its taps (#431). Smoke's first test opens no menu, so it has none.
- **The Simulator boots after the build, not during it** (2026-11-03).
  Booting it while the app built, to give the test runner a settled device,
  was tried and taken out: the first iPhone 27.0 run built in 843 s against
  188 to 284 s on develop, and on the iOS 18.6 floor, whose runtime is freshly
  installed in every job, the build took 32 minutes against 5.5 and the full
  plan ran past the job's limit two nights running (the leg takes 54 to 57
  minutes on develop). The action's "Wait for the simulator" step boots the
  device after the build and blocks on `simctl bootstatus -b`, giving up
  after 15 minutes (a poll in the shell: composite steps take no
  `timeout-minutes`); the job summary gives the seconds it waited. A boot
  that fails outright is tried once more, after listing the runtimes: on
  image 20261104 a tvOS 27.0 device refused to boot with "cannot determine
  the runtime bundle" (2026-11-11, #445). A device
  already booted, as the Duo job leaves it after posing, is not touched. The
  `IDETestOperationsObserverDebug ... Testing started completed` figure is
  printed when testing *finishes*, so it is the test run's duration and not
  the time to the first test.
- **One rerun, on a rebooted Simulator, when the test runner dies before any
  test** (2026-11-03), in every job that runs the action: the UI-test legs, the
  required unit job ("Build and Test default scheme…") and `release.yml`'s unit
  tests alike. In 21 of 84 failed UI-test jobs from 2026-10-12
  to 2026-11-02 the runner crashed while bootstrapping (`Early unexpected exit,
  operation never finished bootstrapping`, underlying error `The test runner
  crashed while preparing to run tests`, in `handleStalledWait`) and no test
  ran, so the plan's `retryOnFailure`, which retries a test, never came into
  it. The action's "Test" step (`Scripts/ci/run-test-plan.sh`) keeps
  xcodebuild's raw stdout and stderr in `.build/test-attempt-<n>.log`
  (xcbeautify drops the `Test Case` lines and the stderr summary) and hands a
  failed run's log to `Scripts/ci/xcodebuild_failure.py`. It is an
  infrastructure failure when it holds one of seven signatures (`Early
  unexpected exit, operation never finished bootstrapping`, `Failed to get
  background assertion`, `Timed out while launching application`, `Test
  runner never began executing tests`, `The test runner crashed while
  preparing to run tests`, `The test runner failed to initialize for UI
  testing` (seen 2026-11-03, iPad iOS 18.6), `Failed to establish
  communication with the test runner` (the Simulator shut down under the
  runner before it connected: tvOS 26.5 nightly, 2026-12-16)) and no sign that a test ran and
  failed: no `Test Case '…' failed` line and no "Failing tests:" list. Then the step prints
  `::warning::Infrastructure failure (<signature>); …`, shuts the Simulator
  down, boots it, sets the Duo's pose again (the action's `duo-pose` input)
  and runs the plan once more, writing `<bundle>-attempt-2.xcresult`, which
  the upload steps take too. **Never a third time**: a regression that
  crashes the app at launch reads the same, and must fail. Any other failure,
  or a second one, fails the step with xcodebuild's status. In those logs the
  background-assertion and launch-timeout messages came only from a test's
  own `app.launch()`, listed under "Failing tests:", so there they stay test
  failures for the plan's retry; they trigger the rerun only when the runner
  itself hits them. `Scripts/ci/`'s tests run the step's script against fake
  `xcodebuild`, `xcrun` and `xcbeautify`, on every PR in the `CI scripts` job
  (Linux, not a required check).
- **One rerun of the tests the Simulator's shutdown killed** (2026-11-09).
  Since the runner image of 2026-11-04 (which added Xcode 27.2 and its
  runtimes beside 27.1) every tvOS 27.0 shard of the nightly lost its
  Simulator once, 7 to 8.5 minutes after booting it: testmanagerd loses the
  daemon, the Simulator reads `Shutdown`, and the test running then fails
  with `Test crashed with signal term.` xcodebuild boots it again and runs the
  rest of the plan, but neither it nor the plan's retry runs that test again,
  so each shard failed on a random test. Not reproduced on this Mac (a tvOS
  27.0 Simulator idle for 14 minutes under Xcode 27.2), nor seen in the iOS
  jobs. The cause turned out to be the tvOS 27.0 runtime itself dropping off
  the runner (devices read `runtime: (null)`, the rerun found no device), so
  tvOS moved to 27.2 on 2026-12-02 (#445; `tv-ui-tests.yml`'s header); the
  rerun stays for the next shutdown. **A test past its time allowance is lost the same way** (2026-11-29,
  iPhone, iOS 27.2: `app.launch()` never returned while the app sat idle,
  the runner stuck in XCTest's accessibility bring-up): xcodebuild restarts
  the runner and goes on, but runs none of the test's retries. When a plan
  fails after running tests, the "Test" step reads its bundle with
  `Scripts/ci/crashed_tests.py`, which lists the failed tests only if every
  one's last repetition failed with one of those two messages alone (`Test
  exceeded execution time allowance` is the other; an earlier
  real failure is allowed: the crash took the retry it had earned). The
  runner's failed relaunch that xcodebuild reports as a test case
  (`<Bundle>-Runner (N) encountered an error`, `Failed to install or launch
  the test runner`) is ignored. Any other failure lists nothing and fails as
  before. The step then prints `::warning::The Simulator shut down mid-test
  or a test hung past its time allowance, losing …`, checks the Simulator is
  booted, and runs only those tests (the plan's retry flags kept) into
  `<bundle>-attempt-2.xcresult`; if they fail again the step fails, so a
  genuine hang costs one more allowance and fails. The summary lists them
  under "Rerun after the Simulator shut down or a test hung", each with a
  `::warning title=Rerun after a crash::` saying which, so the job is green
  but the crash or hang is never hidden.
- **The whole plan reruns when the Simulator's runtime goes mid-plan**
  (#515). On the image of 2026-11-11 the tvOS 26.5 floor job lost its runtime
  part-way through the plan in four of eight failed nightlies (2026-11-23 to
  12-01): xcodebuild couldn't install the app for the next test (`Unable to
  boot device because we cannot determine the runtime bundle`, or `Unable to
  locate launchd_sim` in the runtime's cryptex mount on tvOS 27.0), recorded
  that test as `Test crashed with signal term.` and the runner's error as
  `Failed to prepare device …`, and **stopped, so the tests after it never
  ran**. When every failure is of that kind (`crashed_tests.py` ignores the
  runner's error as it does a failed relaunch) and the log holds one of those
  two messages, the step treats it like a runner that died before any test:
  `::warning::Infrastructure failure (<message>); …`, a reboot and the whole
  plan once more, never a third time. A real failure beside it still fails,
  and did in some of those four nightlies.
  **Before either rerun, a Simulator that won't boot is shut down and tried
  once more after `xcrun simctl list runtimes`**, which makes CoreSimulator
  look for the runtime again, as "Wait for the simulator" does: there it
  brought a 26.5 Simulator back after this same error (nightly, 2026-12-01).
  The rest of those failures are real `XCTAssertTrue` failures in four tvOS
  26.5 journeys (grid, detail, player, search), which this doesn't touch.
- **Every job that runs the action has a summary listing its failed and
  retried tests.** The action's last step, "Summarize results" (`if: always()`, never fails the job), reads
  the result bundle with `xcresulttool get test-results tests` and
  `Scripts/ci/xcresult_summary.py` writes, to the job's GitHub summary: a
  "Flaky" list (tests that failed and passed on a retry, with the first
  failure's message), a "Failed" list, and a count of the rest. Each flaky
  test also raises a yellow `::warning title=Flaky test::` on the run page, so
  a retry never hides a flake. Each repetition's own result decides, not
  their number: under `-test-iterations` every test has N repetitions, so a
  test none of which failed counts as passed (the nightly unit flake hunt
  would otherwise list every test), and one that passed and then failed under
  `-run-tests-until-failure` is a failure, listed as "failed on iteration k of
  n after k-1 passes". Under them: the time xcodebuild's testing
  took in each attempt (its "Testing started completed" figure, launch to
  finish), the seconds "Wait for the simulator"
  waited, and, when "Test" ran the plan a second time, which signature caused
  it (`.build/test-rerun.txt`); the lists are then the second run's, or the
  first's if the rerun wrote no bundle. After a rerun of only the tests the
  Simulator's shutdown killed (`.build/test-crash-rerun.txt`), the lists are
  the plan's run, with the rerun's outcome for those tests
  (`xcresult_summary.py --rerun`). **When a
  job fails, look at the summary first**, then the annotations, then the
  uploaded bundle and `.build/test-attempt-*.log` (raw output, on failure
  only). With no bundle, the build failed before testing. Check a period's
  numbers with `python3 Scripts/ci/flake-report.py --since YYYY-MM-DD [--until
  YYYY-MM-DD] [--workflow pr-checks.yml]` (needs `gh`; `--no-logs` skips the
  log downloads): runs green first time and rerun, failed jobs, failing tests
  and infrastructure signatures, then the tests that passed only on a retry
  or were rerun after the Simulator shut down, read from the `Flaky test` and
  `Rerun after a crash` warnings in every test job's log, green ones
  included, with how many each job had. A
  retry keeps its job green, so a night of absorbed failures shows only
  there. The "Flake report" workflow runs it weekly (see "Flaky tests").
- **No test diagnostics** (`-collect-test-diagnostics never`, for the plan and
  the warm-up): after a failure xcodebuild collected a sysdiagnose from the
  Simulator, and in 18 of those 84 jobs gave up after 10 minutes ("Failure
  collecting diagnostics from simulator: Timed out after 600.0 seconds").
  Nobody read them; the `.xcresult` keeps each failure's message,
  screenshots and recording.
- **A time allowance per UI test**: the four UI plans set
  `testTimeoutsEnabled`, a default allowance of 300 s and a maximum of 600 s
  (a test's own `executionTimeAllowance` can raise it that far; XCTest rounds
  up to whole minutes). A hung test fails at 5 minutes instead of holding
  the job until its timeout. xcodebuild's retry doesn't reach it, so it gets
  the "Test" step's one rerun instead (above). The unit plans have
  none. The slowest passing UI test in 25 green jobs' logs took 259 s
  (`HarnessTests.testStateResetClearsTheKeychainBetweenLaunches`, the smoke
  plan's first test, on the iPad, 2026-11-01); if one gets near 300 s, raise
  the default rather than let it time out.
- **Why shards and five attempts** (2026-10-15, seven full runs): on tvOS 27.0
  the stale tree still hits about 5% of test attempts in CI (about 1.5% on a
  Mac), at random across ~40 journeys and evenly through a run. The
  recordings show the app right every time: the detail page open, the tile
  focused, while every tree read for the whole wait says otherwise, so a
  longer wait doesn't help but a relaunch does. Every failed run was one
  multi-step journey failing all three of xcodebuild's default attempts, and
  one job of the full plan took about an hour of test time, leaving the
  90-minute limit no room for retries (`v1.2.0-alpha.3` ran out).
  tvOS 27.2 does the same (#492, nightly of 2026-12-02): the rail's Search
  row and a detail page's Play were on screen in the recordings while the
  tree still showed the collapsed rail and Home. It reads as a flaky
  `TVShellJourney` step, so every assertion there names the step it waits
  for; retime its presses only for a failure whose recording shows the app
  wrong too.

**Required checks.** Both branches require the iOS build and unit tests, the
Release compile, GitGuardian and `tvOS build and unit tests`. `develop` adds
the smoke checks: `UI smoke tests / iPhone, iOS 27.2` and `/ iPad, iOS 27.2`,
`UI smoke tests / iPhone Duo closed, iOS 27.1` and `/ iPhone Duo open, iOS
27.1`, and `tvOS UI smoke tests / Apple TV 4K, tvOS 27.2`. `stable` adds
CodeQL's `Analyze (actions)` (`Analyze (swift)` is paused and off the
ruleset, see `codeql.yml`), the eight `Full UI tests / …` checks (iPhone and
iPad on iOS 27.2 and 18.6, and `iPhone Duo <pose>, iOS 27.1` for closed,
open, book and tabletop) and `Full tvOS UI tests / Apple TV 4K, tvOS 27.2`,
which is why a PR into `stable` runs both full plans (`pr-checks.yml`'s
`ui-full` and `tv-ui-full` jobs, named to match) and no smoke. A smoke job
skipped on a `stable` PR reports no per-device check, so `stable` mustn't
require one. **Check names embed the device and OS**, so changing either renames
them, and both rulesets must be updated in the same change. A nightly
dispatched on a PR's branch reports checks of the right names, but GitHub
doesn't count them towards the PR (#290).

**After a merge into `develop`.** `stable` requires a PR to be up to date
before it merges; `develop` doesn't (since 2026-12-31), as each merge then
made every other open PR run its checks again. A PR's run tests it merged with
`develop` as it was when the run was created, so two PRs that each passed can
still break together. `develop-checks.yml` covers that: after a merge whose
PR's passing run predates the previous merge, it runs `pr-checks.yml`'s three
short jobs on `develop`, and otherwise skips them
(`Scripts/ci/merge_was_tested.py`). `gh workflow run develop-checks.yml` always
runs them. UI tests wait for the nightly. **Still update a branch by hand
before merging** when a PR merged since its run touched the same files, or
when either changes `project.yml` or the AetherEngine pin.

A release signs and uploads nothing until every environment has passed, and
nightly and release call the same workflow, so dispatching "Nightly UI tests"
on a branch (`gh workflow run nightly-ui-tests.yml --ref <branch>`) is a dry
run of a release's UI stage. When CI moves to a new Xcode, the Xcode version
(`setup-ios-project`), runner labels and `ui-tests.yml`'s version list change
together. The iOS matrix is the latest pinned version plus the 18.6 floor.

**Coverage of the floor's older branches (#456).** The nightly passes
`floor-coverage: true`, so the iOS 18.6 jobs build and test with
`-enableCodeCoverage YES` (`build-and-test`'s `code-coverage` input) and
upload their bundles even when green. The PR gate and releases leave it off.
To see whether a test reaches the older branch of an `#available` check,
download a floor bundle and read the file's line counts:
`xcrun xccov view --archive --file-list <bundle>` gives the path, and
`xcrun xccov view --archive --file <path> <bundle>` the hits per line.
Measured once on 2026-12-01, the full plan on iPhone 16 / iOS 18.6 (64 min
locally with coverage on, 290 tests): every one of the 27 `#available(iOS 26…`
and `27.x` checks in `DionysusPlayer/` ran its older side (the `else`, or
the code past a `guard` or a `ToolbarSpacer` check), and none of their newer
sides ran, so no older branch is untested. A new check is covered when a
journey opens its screen.

Pipe `xcodebuild` through `xcbeautify` only with `pipefail` set: without it
the nightly reported success for weeks while the iPad audits failed (#258).

## The Tart runner

**Some jobs can run on a Mac of our own, each in a throwaway VM**, to get out
of GitHub's queue: a GitHub Free account runs at most five macOS jobs at once,
and a PR alone runs eight, so jobs often wait longer than they run.
`pr-checks.yml`'s three short jobs use it (the Release compile, the iOS unit
tests, the tvOS build and unit tests: about 28 minutes one after another,
inside the 30 of the Duo smoke test, the longest left on GitHub, whose five
UI jobs then fit its limit), and only while the `TART_RUNNER` repo variable is `true`
(`gh variable set TART_RUNNER -b true`, or `false` to send it back to GitHub
when the Mac is down). **A fork's PR never runs there**: `runs-on` checks the
PR's head repo, since its code would run on our hardware. `develop-checks.yml`
runs the same three jobs there after some merges. The check names
don't change, so the rulesets don't either.

- **[Tart](https://tart.run) VMs, one at a time.** `Scripts/ci-runner/run-runner.sh`,
  kept alive by launchd (`Scripts/ci-runner/install.sh` installs a copy, so
  switching branches in the checkout doesn't change the runner; rerun it after
  changing the script), polls for a
  queued job labelled `tart-xcode-27`, clones `dionysus-ci-base` (an APFS
  copy, near-free), registers it as a just-in-time runner for that one job,
  and deletes the VM afterwards. A VM whose job never arrives is dropped after
  10 minutes. 8 CPUs and 8 GB of the Mac's 16 GB, so one job at a time.
- **`dionysus-ci-base` is built by `Scripts/ci-runner/build-base.sh`** from
  Cirrus Labs' `macos-golden-gate-xcode:27.1` image, adding what the jobs
  expect of `xcode-27`: XcodeGen, xcbeautify, jq, zstd and GNU tar (so
  `actions/cache` packs as GitHub's runners do and finds their entries), the
  iOS and tvOS 27.2 runtimes and the Actions runner. Rebuild it when CI's
  Xcode or a pinned runtime changes.
- **Jobs restore Swift packages from the Mac, not the Actions cache.** Every VM
  sees `/Volumes/CacheSSD/tart-ci-cache` read-only, and `setup-ios-project`
  unpacks its `SourcePackages.tar` (about a minute, against five or more to
  download the Actions entry through the Mac's VPN) when its key matches the
  checkout's (`Scripts/ci/spm-cache-key.sh`: every `Package.swift` under
  `Packages/` and `project.yml`'s packages block); otherwise, and on GitHub's
  runners, the Actions cache as before. **Only develop writes it**: every six
  hours while idle the runner reads develop's key, and if it has changed (an
  AetherEngine bump) a VM with the folder shared read-write resolves
  develop's head and writes the new archive and key itself.
- **Jobs check out with the Mac's copy of the repo.** The same folder holds
  `repo.git`, every branch (not GitHub's `refs/pull/*`), and the three jobs'
  first step fetches the commit with it as an alternate: about 0.2 MB instead
  of 321 through the VPN (a checkout once took 20 minutes), measured at 1 s
  against 62. `actions/checkout` deletes a `.git` it didn't make, so on the
  runner the step checks out itself and `actions/checkout` is skipped; with no
  copy, or if the step fails, `actions/checkout` runs as before. The runner's
  idle refresh fetches it; a stale copy only means a bigger fetch. If it is
  ever damaged, delete it: the next refresh clones it again.
- **Tart's files live on the external `CacheSSD`**: `~/.tart` links to
  `/Volumes/CacheSSD/tart`, and the package cache is
  `/Volumes/CacheSSD/tart-ci-cache`. Never put anything else under
  `~/.tart/cache`: it is Tart's own image cache. Only `tart` holds macOS's
  Removable Volumes permission, so the runner reaches CacheSSD only through
  it (a launchd-started zsh is refused), and its own log is
  `~/Library/Logs/dionysus-tart-runner.log`.
- **The VM's MTU is 1340.** The runner Mac's VPN carries at most 1384-byte
  packets and drops the VM's larger ones without telling it: pings work and
  every HTTPS connection hangs. A slower checkout than usual is the VPN too.
- **Softnet keeps a VM off the LAN** once its binary is setuid root
  (`sudo chown root:wheel` then `sudo chmod u+s` on `realpath $(which softnet)`;
  `run-runner.sh --check` says whether it is). **No job runs without it**: a
  `brew upgrade` installs a new binary without the bit, and the runner then
  waits, logging why, until the bit is set again.

Measured on 2026-12-29 (develop at `fefb31d`, VM against GitHub's run time,
queue excluded): Release compile 10 min against about 18, iOS unit tests about
9.5 against 16, tvOS build and tests 8 against 10.

**The nightly stays on GitHub.** A trial on 2026-12-29 ran it on the VM: every
job passed, each faster than on GitHub (a Duo part 60 to 82 minutes against
103, a tvOS part 28 to 41 against 42), Device Hub's poses included, but one
at a time its 23 jobs take about 19 hours. Two VMs don't fit in the Mac's
16 GB. The base still carries the nightly's iOS 18.6 and tvOS 26.5.

## Flaky tests

A test is **flaky** if it fails and then passes with no code change. One that
fails every attempt is broken, not flaky.

- **Retries.** The plans' `retryOnFailure` runs a failing test again: twice in
  all (`maximumTestRepetitions: 2`) on the iOS and tvOS smoke plans and
  `UITests-Full`. A caller that passes `retry-tests-on-failure` (the nightly,
  `release.yml`, the full tvOS plan on `stable` PRs) gives each failing test
  up to five attempts instead (`test-iterations: "5"` in `ui-tests.yml` and
  `tv-ui-tests.yml`; iOS had xcodebuild's default three until 2026-12-16). The
  "Test" step adds a single rerun of the whole plan for an infrastructure
  signature (`xcodebuild_failure.py`), when no test ran, in every caller of the
  action, the required unit job and `release.yml` included, and of only the
  tests a Simulator shutdown or a hang lost. Last, **a nightly that fails
  reruns its failed and cancelled jobs once by itself**
  (`nightly-rerun.yml`, on `workflow_run`; 2026-12-16): most red nightlies
  were jobs no runner picked up. Only the first attempt, and only a run that
  ended `failure` (a nightly `cancelled` by a newer one is left alone). It
  works only from `develop`'s copy, which can also be dispatched with a run id. A retry never hides a
  flake: the job summary's "Flaky" list and a `::warning title=Flaky test::`
  annotation name it.
- **First response.** Read the job's summary, then `gh run view <id>
  --log-failed` for an infrastructure signature before suspecting the change.
  Rerun with `gh run rerun <id> --failed`, never the whole run (a nightly
  has already done that once by itself: look at its latest attempt).
- **Reproduce** with `-test-iterations 50 -run-tests-until-failure` on one
  test (`-only-testing:`) before changing it.
- **Quarantine** keeps a flake from blocking the PR gate only. The smoke plans
  *select* their tests (`selectedTests`), so take the test out of that list.
  Quarantine only removes the test from a smoke plan's `selectedTests`; never
  add it to `skippedTests` in `UITests-Full` or `TVUITests`, which keep running
  it nightly and on `stable` PRs. Add a row to the table below in the
  same commit. At most **3** at once, each for at most **14 days**. It comes
  out with a root-cause fix, not after a quiet streak (a 1% flake passes 20
  runs in a row 82% of the time).
- **Never** add a sleep or lengthen a timeout without a measured reason in a
  comment.
- **The weekly report.** "Flake report" (`flake-report.yml`, Mondays 06:00
  UTC, or dispatched with a number of `days`) writes
  `Scripts/ci/flake-report.py`'s tables to its run summary and posts nothing
  elsewhere. Read "Passed only on a retry" as well as the failures: a test
  near the top of it every week is flaky, however green its jobs.

### Quarantined

| Test | Since | Signature | Issue / notes |
| --- | --- | --- | --- |

None.

## Checked by hand

What no suite can reach, and how it was or should be checked.

**On a device**

- **Real playback**: decode, HDR, transcodes, seeking, the AetherEngine
  backward-seek wedge (the 8s seek watchdog turns it into a visible failure;
  watch for its log line in normal use) and Picture in Picture failures.
- **Mid-playback connectivity loss**: start playback and cut the server's
  network. `PlayerViewModelTests` pins the view-model side; the
  "Reconnecting…" label and the offline-versus-error overlay need a real
  dropped source, since AetherEngine's own HTTP reader is involved.
- **The player's error overlays** (Close only for a refused source, Retry for
  rate-limited or transient): pinned at the view-model level; the rendering
  was checked on device with a nonexistent item id.
- **Downloads in the background**: a real background transfer landing bytes,
  surviving backgrounding and resuming after a relaunch. `MockURLProtocol`
  can't intercept a background session's tasks, which run in `nsurlsessiond`,
  and the Simulator's background sessions differ from a device's.
  `DownloadManagerBackgroundTests` pins the manager's side over an in-process
  session (adopting the tasks a relaunch finds, answering the relaunch's
  completion handler); whether the OS hands those tasks and events back is
  what this checks. Check: download an item, play it in
  Airplane Mode (HEVC, audio track, subtitles; HDR sources play tone-mapped to
  SDR, a Jellyfin limitation), background the app mid-download (don't
  force-quit), and confirm reconnecting syncs watched and resume state.
  To capture device evidence for a background-transfer bug:

  ```sh
  sudo /usr/bin/log collect --device-udid <UDID> --last 15m --output before.logarchive
  /usr/bin/log show before.logarchive --info --debug --style compact \
    --predicate 'process == "nsurlsessiond" OR subsystem == "com.apple.CFNetwork"' \
    | grep -E 'dionysus|-997|-996|BackgroundSession'
  ```

  `<UDID>` is the hardware UDID: `xcrun devicectl device info details
  --device <identifier> | grep udid`.

**In the Simulator, by hand**

- **iOS**: swiping a search-history row away (a synthesized swipe on its
  `Button` can register as a tap), and re-tapping the Search tab on iPad (the
  floating tab bar leaves the tree once the field has been engaged; tapping
  away from the field is the real way out, and no synthetic tap triggered it).
- **The Apple TV alphabet index** (`TVAlphabetIndexTests` pins its letters and
  jump targets), the 30-minute return to Who's Watching? (`AppStateTests` pins
  the rule with injected dates), and the space bar as Play/Pause (`idb ui key
  <udid> 44`).
- **Display settings on the Apple TV** (Reduce Transparency, Reduce Motion,
  Increase Contrast, Bold Text): XCUITest can turn none on, so they were
  checked by screenshot on the tvOS 26.5 Simulator, each alone. Turn one on
  with `xcrun simctl spawn <udid> defaults write com.apple.Accessibility <key>
  -bool true`, then `notifyutil -p com.apple.accessibility.cache.<name>` and a
  relaunch. Keys: `ReduceMotionEnabled`, `EnhancedBackgroundContrastEnabled`
  (Reduce Transparency), `DarkenSystemColors` (Increase Contrast),
  `EnhancedTextLegibilityEnabled` (Bold Text). Pages checked: Home, a detail
  page, Profile, the grid's pills and lists, the sidebar and the player.
- **VoiceOver on the Apple TV**: announcements, hints (each settings footer is
  its row's hint), the open sidebar's modal trait, titles read beside Play,
  container names spoken on the way in, the collapsed rail's dimmed rows
  staying unread, the hero's Next Item and Forget This Account actions
  (reached by a swipe the Simulator's keyboard can't send, so not yet heard),
  and the accessible transport's scrubber steps. The journeys pin what
  XCUITest can see (containers, labels, values, identifiers); the unit tests
  pin the rules (`TVSidebarLayoutTests`, `TVSearchGroupingTests`,
  `TVOnboardingSpeechTests`, `TVHeroPagerTests`, `TVAccessibleTransportTests`).
  To hear VoiceOver in the Simulator, read its log: `xcrun simctl spawn
  <udid> log stream --level debug --style compact --predicate 'category ==
  "VOTSpeech"'` prints each "Post-processed string", one key press at a time. If nothing is
  spoken although the setting is on, `launchctl start
  com.apple.VoiceOverTouch` in the Simulator starts it. The tvOS 27
  Simulator doesn't log the text (its `VOTSpeech` category is off and private
  data can't be turned on), so listen on 26.5; tvOS 27 speech differs
  (26.5 reads "1h 48m" as hours and minutes, 27 as "meters"), so a check of
  how text is pronounced still needs the device.

**On the iPhone Duo Simulator** (Xcode 27's Device Hub)

- **The fold layouts** (the player's tabletop and book poses, the detail
  page's book spread): XCUITest can't fold the device, so a journey runs in
  whatever pose the Simulator is in, which CI sets per job ("Where they run
  in CI"); no journey reads a layout's look. `ActiveFoldTests` pins where
  each thing goes for a given fold; the look was checked by screenshot,
  closed, open held wide and tall, book and tabletop, against a movie, a
  series and an episode. Set the pose with Device Hub's buttons (tabletop is
  Partially Open, then Rotate Right), `Scripts/duo-pose/set-duo-pose.sh
  <udid> <pose>` or `/duology-ship:duo-poses`, and capture the inner display
  with `xcrun simctl io <udid> screenshot --display=primary-1`.
- **Never tap at a point of `app`'s own frame on the inner display**
  (`app.coordinate(withNormalizedOffset:)`): XCUITest reports it in the
  display's native portrait (669 by 951) while the window and every element
  are laid out held wide (951 by 669), so the point lands elsewhere (a "tap
  above the popover" hit the Play button it hung from, 2026-11-16). Tap
  relative to an element; `AssetDetailScreen.dismissVersionQuestion()` taps
  a popover's `PopoverDismissRegion`, clear of the side bar (not part of the
  region) and the fold.
- **A journey never scrolls with `app.swipeUp()`**: it starts at the window's
  centre, on the fold in book and tabletop, and scrolls nothing. Settings go
  through `ProfileScreen.scrollSettings()`; elsewhere, swipe on a row.
- **The tab bar's tint**: no journey reads a colour, so `TabBarTintTests`
  pins the rule and the look was checked by screenshot (2026-10-27): with
  dark heroes the selected tab stayed burgundy on the Duo open, in book and
  in tabletop (10.5:1 and up), and still switched to the light tint on an
  iPad.

## Where each thing is tested

Tests mirror the source tree, one file per type, named after what they pin;
the test names and doc comments carry the detail. Grep the type's name to
find its tests.

- **`DionysusPlayerTests/`** (iOS, and shared code on tvOS too): `App/`,
  `Core/<area>/` (DeepLinks, Downloads, Models, Networking, NightMode,
  Persistence, Playback, Security, Support, UITestSupport), `Features/<feature>/`
  for the view models, `Shared/` for components and navigation. `Support/`
  holds `MockURLProtocol`, `FakePlaybackEngine`, `TLSTestServer` and async
  helpers; `Fixtures/TLS/` the certificates (its `README.md`). Which
  of these the tvOS scheme also compiles is "The shared tests on tvOS" above.
- **`DionysusTVTests/`**: the Apple TV's own types, `TV<Type>Tests`, plus the
  Top Shelf extension's (`TopShelf*Tests`).
- **`DionysusPlayerUITests/Journeys/`**: one `<Area>JourneyTests` per screen
  or flow, plus `AccessibilityAuditTests` (every screen), `VoiceOverJourneyTests`,
  `DuoFoldJourneyTests` and `HarnessTests` (the harness itself). Screen
  helpers are in `Screens/`.
- **`DionysusTVUITests/`**: the same shape for the Apple TV, its helpers in
  `Support/`.

A new test goes in the folder matching its type's source path, and a new
journey in the full plan (the smoke plans are curated PR gates).
