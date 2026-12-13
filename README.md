<p align="center">
  <img src=".github/dionysus-iOS-Default-512@1x.png" alt="Dionysus Player" width="180">
</p>

<h1 align="center">Dionysus Player</h1>

<p align="center">
  <a href="https://github.com/imbenjamin/dionysus-player/releases"><img src="https://img.shields.io/github/v/release/imbenjamin/dionysus-player?display_name=release&logo=github&label=latest%20release" alt="Latest Release"></a>
  <a href="https://github.com/imbenjamin/dionysus-player/actions?query=branch%3Astable"><img src="https://img.shields.io/github/check-suites/imbenjamin/dionysus-player/stable?logo=github&label=stable" alt="GitHub stable branch check suites"></a>
</p>
<p align="center">
  <a href="https://github.com/imbenjamin/dionysus-player/releases"><img src="https://img.shields.io/github/v/release/imbenjamin/dionysus-player?include_prereleases&display_name=release&logo=github&label=latest%20prerelease" alt="Latest Prerelease"></a>
  <a href="https://github.com/imbenjamin/dionysus-player/actions?query=branch%3Adevelop"><img src="https://img.shields.io/github/check-suites/imbenjamin/dionysus-player/develop?logo=github&label=develop" alt="GitHub branch check suites"></a>
</p>
<p align="center">
  <a href="https://testflight.apple.com/join/M6cu7Afs"><img src="https://img.shields.io/badge/TestFlight-Alpha%20Releases-blue?logo=appstore" alt="TestFlight Alpha Releases"></a>
  <a href="https://testflight.apple.com/join/sHQMQtjM"><img src="https://img.shields.io/badge/TestFlight-Beta%20Releases-blue?logo=appstore" alt="TestFlight Beta Releases"></a>
  <a href="https://testflight.apple.com/join/2Apu47vM"><img src="https://img.shields.io/badge/TestFlight-Stable%20Releases-blue?logo=appstore" alt="TestFlight Beta Releases"></a>
</p>
<p align="center">
  <a href="https://apps.apple.com/us/app/dionysus-player/id6803951723"><img alt="Download on the App Store" src="https://appure.io/badges/appstore/black/en.svg" height="40" /></a>
</p>

## About Dionysus

A better and open Apple client for Jellyfin.

Dionysus Player is a native client for [Jellyfin](https://jellyfin.org)
media servers on iPhone (the foldable iPhone Duo included), iPad and Apple
TV, with macOS to follow. It talks to your Jellyfin server over the
[Jellyfin REST API](https://api.jellyfin.org/) and plays media using
[AetherEngine](https://github.com/superuser404notfound/AetherEngine), an
FFmpeg + VideoToolbox based playback engine with HDR10, HDR10+ and Dolby
Vision support.

The thing Dionysus is trying to do differently from other Jellyfin clients
is **offline downloads that actually feel like a commercial streaming
app's** — not a bolted-on "save for later" checkbox, but per-title quality
control, reliable background transfer, bulk season downloads, its own
fully-offline browsing UI, and local watch-progress that syncs back once
you're reconnected. See [Downloads](#downloads) below for what that covers
today.

The other is **Dolby Atmos and DTS:X that keep their height channels** on a
home-theatre receiver. Apple devices can't pass a TrueHD or DTS-HD MA
bitstream through, so a Blu-ray remux's Atmos or DTS:X track usually plays
as plain 5.1 or 7.1 and the overhead speakers go quiet.
Dionysus can render the heights into the speaker layout you have, from 5.1.2
to 9.1.6, and send them to the receiver uncompressed, or to AirPods as
Spatial Audio. See [Spatial Audio](#spatial-audio) below.

On the Apple TV it aims for the same standard on the big screen: a
remote-first interface of its own over the iOS app's core, a Top Shelf that
picks up where you left off, and a profile for everyone in the house.

On the iPhone Duo it lays itself out around the fold rather than across it;
see [iPhone Duo](#iphone-duo).

## Screenshots

Captured against the [Jellyfin demo server](https://demo.jellyfin.org/stable).
The App Store's own sets are captured against a separate server (see
[Store screenshots](#store-screenshots)).

**iPhone**

<p align="center">
  <img src="store-screenshots/demo-jellyfin-org/appstore-iphone-69/01.png" alt="Home" width="19%">
  <img src="store-screenshots/demo-jellyfin-org/appstore-iphone-69/03.png" alt="A movie's detail page" width="19%">
  <img src="store-screenshots/demo-jellyfin-org/appstore-iphone-69/02.png" alt="The Movies grid with filters" width="19%">
  <img src="store-screenshots/demo-jellyfin-org/appstore-iphone-69/05.png" alt="Downloads" width="19%">
  <img src="store-screenshots/demo-jellyfin-org/appstore-iphone-69/06.png" alt="Home in light appearance" width="19%">
</p>

**iPhone Duo**

<p align="center">
  <img src="store-screenshots/demo-jellyfin-org/appstore-iphone-duo/01.png" alt="A movie's page as a two-page spread on the open phone" height="240">
  <img src="store-screenshots/demo-jellyfin-org/appstore-iphone-duo/02.png" alt="The player in tabletop: picture above the fold, controls below" height="240">
  <img src="store-screenshots/demo-jellyfin-org/appstore-iphone-duo/03.png" alt="Home in tabletop, its hero ending at the fold" height="240">
  <img src="store-screenshots/demo-jellyfin-org/appstore-iphone-duo/06.png" alt="Home on the closed phone's outer display" height="240">
</p>

**Apple TV**

<p align="center">
  <img src="store-screenshots/demo-jellyfin-org/appstore-appletv/01.png" alt="Home with its hero" width="49%">
  <img src="store-screenshots/demo-jellyfin-org/appstore-appletv/03.png" alt="A movie's detail page" width="49%">
  <img src="store-screenshots/demo-jellyfin-org/appstore-appletv/05.png" alt="The player with its Info panel" width="49%">
  <img src="store-screenshots/demo-jellyfin-org/appstore-appletv/07.png" alt="Who's Watching?" width="49%">
</p>

## Downloading Dionysus

<a href="https://apps.apple.com/us/app/dionysus-player/id6803951723">Dionysus Player is on the App Store for iOS, iPadOS and Apple TV.</a>

For the most cutting edge versions before they hit the App Store, please use 
the TestFlight links for installing both iOS and tvOS releases to your 
device. There are different links for releases.

If you are unsure, please use the App Store distribution, or the Stable Releases TestFlight link.

- **[Alpha Releases](https://testflight.apple.com/join/M6cu7Afs)** - 
  unstable, cutting-edge, first view of features.
- **[Beta Releases](https://testflight.apple.com/join/sHQMQtjM)** -
  considered release candidates, may have minor bugs.
- **[Stable Releases](https://testflight.apple.com/join/2Apu47vM)** - mirrors
  the Apple App Store submissions with the exact same builds.

## Features

- **Welcome and sign-in** — a first-run welcome, then server setup that
  scans for Jellyfin servers on the same Wi-Fi network as soon as you arrive
  (Jellyfin's own UDP auto-discovery) and connects with one tap; typing an
  address still works. A discovered HTTPS server whose certificate can't be
  verified can fall back to plain HTTP, only after you confirm. Sign-in shows
  the server's own user list — one tap for a user without a password — with
  the server's login artwork and disclaimer when it has them. Laid out for
  iPhone, iPad portrait and landscape, and a foldable's outer and inner
  screens.
- **Browse & search** — home rails, library grids (Movies/Shows/Collections/
  Playlists) with cascading genre/studio/decade/watched/favorite filters,
  search, cast & crew with a page for each person (bio and their titles on
  the server), "Up Next"/continue-watching.
- **Playback** — AetherEngine (FFmpeg + VideoToolbox), HDR10/HDR10+/Dolby
  Vision on supported source+device combinations, trickplay-thumbnail
  scrubbing, subtitle/audio track selection, audio offset (lip sync, global
  and per title), Atmos and DTS:X heights as Spatial Audio (see below),
  intro/outro skip segments, Picture in Picture,
  Now Playing/lock-screen/Control Center integration, a live "stats for
  nerds" overlay (codec, pixel format and colour description, bitrate,
  resolution, audio profile and sampling, dropped frames and throughput,
  streaming session info, offline-vs-live playback method), and sequential
  playlist playback (mixed movies/episodes, start-to-finish with its own
  client-driven "Up Next" — Jellyfin has no server-side equivalent for
  playlists).
- **Night Mode** — one switch in the player (and in Profile → Playback) for
  watching late: Night Audio compresses the dynamic range (it turns off
  passthrough while on, though Spatial Audio keeps Atmos and DTS:X heights),
  Volume Limit lowers the app's output and Brightness dims the picture and
  subtitles, with a schedule that turns it on and off. The levels are
  remembered until you change them.
- **Subtitles** — authored ASS/SSA tracks render with their real typesetting
  through libass: the script's own fonts, positioning and on-picture signs,
  rather than just the dialogue text. Fonts the source container carries as
  attachments are used where they're available, fetched from the server on
  the routes that can't read them locally (a server-side transcode, and
  offline playback of a downloaded MP4). Every other format —
  SubRip, WebVTT, teletext, PGS and other bitmap tracks — renders through the
  app's own overlay. Styling can be switched off in Profile → Playback →
  Advanced, which renders an ASS track unstyled rather than dropping it.
- **Streaming** — defaults to **Allow Transcoding** (Profile → Playback → Advanced):
  negotiates with the server via a real `DeviceProfile`, falling back to a
  server-chosen AVC or HEVC transcode with a configurable max-bitrate cap
  when direct play isn't possible, so a source your device can't decode
  still plays instead of failing outright. **Direct Play Always** (send the
  original file untouched, no negotiation) is also available for anyone
  who'd rather force it.
- **Versions** — a title with several versions on the server (4K and
  1080p, a Director's Cut) asks which to play, marking the one you played
  last, and which to download. Resuming plays the version you were watching
  without asking; the next episode carries your choice on by itself.
- **Trailers** — a trailer stored on the server plays in the app; a YouTube
  trailer opens in YouTube. Shows fall back from episode to season to show.
- **Downloads** — see below; this is the differentiator.
- **Spatial Audio** — TrueHD Atmos and DTS:X with their height channels;
  see below.
- **Playlist editing** — add a movie, episode, season or whole show to a
  playlist from its detail page (or start a new, private one there), and
  remove an item with a long press in the playlist. The add list shows only
  the playlists you own or were given edit rights to, since those are the
  only ones the server lets you change.
- **Library management** — delete a movie, episode, season or whole show
  from the server, behind a confirmation that spells out that the media
  file itself is removed and can't be recovered. Only ever offered when
  the server says *that* user may delete *that* item (Jellyfin's own
  per-item `CanDelete`, which respects per-folder delete rights, not just
  the global permission), so it's invisible to accounts without the right.
  A show's watched episodes can go in one step (All Watched), with a
  confirmation saying how many go, how many remain, and that they go for
  every user. A local download of the same item can be removed at the same
  time.
- **Accounts** — Jellyfin sign-in by password or Quick Connect (a code
  approved from another signed-in client), approving other devices' Quick
  Connect codes from the Account screen, silent session restore, per-server
  config, profile/settings screen.

### iPhone Duo

Every screen works on the closed phone's outer display and the open inner
one, and keeps your place when the phone folds or unfolds. Partly folded,
layouts move off the fold:

- **Detail pages** — held wide, the poster fills one page and the details
  scroll on the other.
- **Player** — in tabletop the picture sits above the fold and the controls
  below; in book pose the controls move to the right-hand page.
- **Home, grids and sign-in** — Home's hero ends at the fold in tabletop,
  grid columns and filter pills split around it in book pose, and messages
  and the user picker sit clear of it.
- **Toolbars** — every button has a symbol, so nothing is lost when the bars
  move into the Duo's vertical side bar.

The UI tests run on the iPhone Duo Simulator in every pose
(see [Testing](#testing)).

### Apple TV

The Apple TV app (tvOS 26 or later) shares the iOS app's networking,
playback and view models, with an interface built for the Siri Remote:

- **A sidebar shell** — Home's full-screen hero carousel and rails, library
  grids with the same cascading filters, detail pages with episode rows and
  Next Up, and Search with the system keyboard and dictation.
- **Who's Watching?** — each Apple TV user signs in to their own Jellyfin
  account, by password or Quick Connect, and every account signed in is
  remembered for a one-press switch.
- **Top Shelf** — Continue Watching, then Next Up, then Recently Added, with
  Play and More Info straight from the Home Screen.
- **Playback** — the same AetherEngine route as iOS, switching the TV to the
  title's dynamic range and frame rate (Dolby Vision, HDR10, HDR10+ and HLG
  read correctly on device); a transport of its own with scrubbing,
  skip-segment buttons and a Next Up countdown; a swipe-down panel for Info,
  Audio (with the audio offset) and Subtitles; Atmos and DTS:X heights to
  an Atmos receiver ([Spatial Audio](#spatial-audio)); and Now Playing on a
  paired iPhone.
- **Accessibility** — VoiceOver throughout, including the player's
  controls, and Reduce Motion, Reduce Transparency and Increase Contrast
  honoured.

### Downloads

Downloads are an iPhone and iPad feature; the Apple TV app has none.

- **Per-title and per-episode downloads**, plus bulk **season/whole-show**
  download and delete, from the same detail screens as live content.
- **Quality control**: a device-wide default (4K/1080p/720p/480p tier ×
  High/Normal/Data Saver preset) in Settings, or a **long-press on any
  download button** to override resolution/quality for that one download
  only — never upscales past the source, and picks the actual achieved
  bitrate rung rather than the requested one when a low-resolution source
  caps the output below what was asked for. The bitrate ladder is
  calibrated against what Disney+, Prime Video and Netflix actually ship,
  and the default tier is chosen per device class (720p on iPhone, 1080p on
  iPad) from the angular resolution each can actually resolve — see
  [DOWNLOADS.md](DOWNLOADS.md). Every Kbps value in that ladder can also be
  customized per device (Profile → Downloads → Advanced), with a one-tap
  reset back to the shipped default per value or for the whole ladder at
  once.
- **No pointless re-encoding**: a source that already fits the requested
  tier has its video track copied into the download untouched rather than
  re-encoded, avoiding a second generation of lossy compression.
- **Reliable background transfer**: real `URLSessionDownloadTask` background
  sessions (survive backgrounding, resume after relaunch), a configurable
  simultaneous-downloads limit, and HTTP-status validation on completion so
  a transcode error response can never masquerade as a successful download.
- **A fully offline app**: the Downloads tab, its own show/season grouping,
  and a local detail page work from a cold launch with zero network —
  metadata, artwork, cast/crew, and (where available) skip-segment data are
  all captured at download time, not fetched on demand.
- **Local watch-progress sync**: resume position and watched state update
  locally while offline and push back to the Jellyfin server automatically
  once the app is foregrounded with connectivity again.
- **Subtitle handling**: text-based subtitle tracks download alongside the
  video; image-based tracks (PGS/VobSub/DVB — Jellyfin has no server-side
  OCR to extract them as text, and MP4 can't embed bitmap subs) are skipped
  with an explicit warning up front rather than silently dropped.
- Storage lives under `Application Support` (not `Library/Caches`), so the
  OS never silently reclaims a title you explicitly chose to keep offline.

See `Core/Downloads`/`Features/Downloads` for the implementation, and
[Known limitations](#known-limitations) below for what this doesn't cover
yet.

### Spatial Audio

On iPhone, iPad and Apple TV (iOS and tvOS 26 or later), in Profile →
Spatial Audio.

- **Height channels kept, losslessly.** No Apple device can send a TrueHD
  or DTS-HD MA bitstream to a receiver, so a TrueHD Atmos or DTS:X track
  normally plays as a re-encoded 5.1 or 7.1 bed, its heights folded down or
  lost. Dionysus can instead decode the Atmos objects or the DTS:X heights,
  render them into your speaker layout and send that as uncompressed
  multichannel PCM: the Apple TV wraps it in Dolby MAT for an Atmos receiver
  or soundbar, so the overhead speakers play, and iPhone and iPad play it as
  Spatial Audio on AirPods. Over AirPlay it goes as Apple's compressed
  Spatial Audio format (APAC) instead, the form AirPlay carries with its
  heights; Dionysus switches between the two if AirPlay is picked or dropped
  mid-film.
- **What the receiver shows.** Dolby Atmos, Multichannel PCM or LPCM,
  depending on the receiver and the track; each means the heights are
  there. A TrueHD Atmos film normally shows as Atmos. A DTS:X film may show
  as either: some receivers light Atmos for any Dolby MAT stream, others show
  multichannel PCM. It never shows as DTS:X, since the track is decoded
  before it leaves the device.
- **Your speaker layout.** Dolby Atmos renders into 5.1.2, 5.1.4, 7.1.2,
  7.1.4 or 9.1.6; DTS:X into 7.1.4 or 9.1.6, the layouts that carry its
  four heights one to one. 7.1.4 is the default, and the one recommended
  for AirPods.
- **A choice per format, off by default.** It only helps a system with
  height speakers or Spatial Audio headphones, and decoding the objects is
  more work for the device; Dolby Atmos and DTS:X each have their own switch.
- **Where it applies.** Direct play of a TrueHD Atmos or DTS:X track, on
  either of the engine's routes. Dolby Digital Plus Atmos already reaches a
  receiver with its objects and needs none of this; a server transcode or a
  download plays as before. Playback Stats shows the form it's sent in
  ("TRUEHD Atmos → PCM 7.1.4"), the layout and how many objects play
  overhead (for DTS:X, its height channels) while it's working.
- Rendered by [AetherEngine](https://github.com/superuser404notfound/AetherEngine)'s
  object-audio components: LibTrueHD for TrueHD Atmos, and FFmpeg's own
  DTS decoder for DTS:X.

## Status

Navigation, screens, and the networking/playback plumbing are in place with
placeholder content where noted. With Xcode 27.1, the app builds clean end
to end — package resolution (AetherEngine and its dependencies),
compilation, and linking all succeed with no errors — and both the unit and
UI test suites pass (see [Testing](#testing)). Real device testing (see
`TESTING.md`) has confirmed direct-play HDR/Dolby Vision video with
passthrough audio, the Downloads feature end-to-end (queueing, background
transfer, resume, bulk season download, quality overrides, offline playback,
sync-back), and Allow Transcoding live streaming (both AVC and HEVC
transcode targets, seeking, Picture in Picture) — all driven by extensive
live iPhone testing, not just unit tests. Areas still resting on unit-test
coverage alone rather than confirmed live: non-Dolby-Vision HDR formats on
other devices, and some seeking/scrubbing edge cases.

**v1.2.0** is the first App Store release, for iPhone, iPad and Apple TV
under one App Store record (Universal Purchase). Every release builds, tests,
signs and uploads both apps from one tag. The Apple TV app has been checked
on an Apple TV 4K (3rd generation) on tvOS 27: HDR10, Dolby Vision, HDR10+
and HLG playback, the Top Shelf and Now Playing on a paired iPhone.

## Known limitations

- **Downloads always come out HDR→SDR and AAC-LC stereo**, regardless of the
  source. The HDR loss is a hard limitation of Jellyfin's server-side
  transcoder (no HDR-to-HDR tone-mapping); the audio downmix is a deliberate
  v1 simplification. Live/direct-play is unaffected either way. See
  [DOWNLOADS.md](DOWNLOADS.md#limitations) for the full detail.
- **Subtitles are unstyled in Picture in Picture.** The PiP window shows the
  system's own caption rendering of whichever track is selected, because the
  app's subtitle overlay isn't inside the layer AVKit captures — the track is
  handed to AVKit as a native rendition instead. In-app playback is
  unaffected, styled or not.
- **There's no Mac app**; macOS hasn't started.
- **On the Apple TV, the Top Shelf follows whoever last used Dionysus**, not
  the Apple TV user currently selected: the system gives the extension the
  default user's keychain whichever user is active. After a user switch it
  shows the previous person's rows until Dionysus is opened.
- **tvOS's own user switching is unreliable** (a system bug, fixed in 26.6
  and reported again on 27): a cold launch can run as the wrong Apple TV
  user. Profile → Follow Apple TV Users can be turned off to keep switching
  inside the app instead.
- **On tvOS 26, a library grid can draw an unfocused poster lifted** while
  focus is in the sidebar or the filter row (the poster just left, or every
  poster after a sort or filter change), until focus moves back into the
  grid. It's the system poster following SwiftUI's focus; tvOS 27 fixed it,
  and every Apple TV on 26 can update.
- **Audio/music libraries aren't supported yet** — browsing/playing music is
  future scope, so a server's Music library and its
  contents (tracks, albums, artists) are suppressed throughout the app:
  hidden from Home's library rail and excluded server-side from Continue
  Watching/library grids, with a clear "not supported" state on the rare
  path that still reaches one (e.g. a "More Like This" rail, since
  Jellyfin's own `/Similar` endpoint can't be scoped by type) rather than
  the broken video-player attempt this used to cause. This extends to
  playlists too: an audio-only playlist is filtered out of the Playlists
  grid and shows the same "not supported" state if reached directly, and
  any audio/music track inside an otherwise mixed-media playlist is
  filtered out of that playlist's own item list and playback queue — a
  mixed movie/episode playlist itself is fully supported (see Features
  above). Every suppression site is marked `AUDIO SUPPRESSION:` in the
  code for easy removal/rewiring once real audio support lands.
- Rail/grid curation logic (what shows up on Home, in what order) is an
  explicit placeholder, not final UX.

## Requirements

- Xcode 27.1 (AetherEngine is built and tested only with Xcode 27, and the
  iPhone Duo's fold needs the iOS 27.1 SDK)
- iOS/iPadOS 18 or later to run it (AetherEngine 7.x's platform floor), or
  tvOS 26 or later for the Apple TV app
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- A Jellyfin server to point the app at

## Building

The Xcode project itself (`DionysusPlayer.xcodeproj`) is generated from
[`project.yml`](project.yml) rather than committed, so the project structure
stays a readable diff instead of an opaque `.pbxproj`. To build:

```sh
xcodegen generate
open DionysusPlayer.xcodeproj
```

Then let Xcode resolve Swift Package dependencies (AetherEngine) and build
the `DionysusPlayer` scheme.

The Apple TV app is the `DionysusTV` scheme in the same project (tvOS 26 or
later; same bundle ID as the iOS app, for Universal Purchase). Building it
also builds and embeds its Top Shelf extension, `DionysusTVTopShelf`. From
the command line:

```sh
xcodebuild build -project DionysusPlayer.xcodeproj -scheme DionysusTV \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)'
```

## Testing

Two layers, neither of which touches a real Jellyfin server.

`DionysusPlayerTests` covers the MVVM layer — ViewModels, the Jellyfin
networking client, models, and persistence — via a fake-server pattern
(`URLProtocol` stubbing). Run it from Xcode with the `DionysusPlayer` scheme
(**Cmd+U**), or:

```sh
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

`DionysusPlayerUITests` drives the real app in the Simulator with XCUITest,
against an in-process stub server and a fake playback engine, so journeys
like "sign in → open a title → play it" are deterministic and run in CI. A
smoke subset gates every PR on an iPhone, an iPad and the iPhone Duo (closed
and open); the full suite runs nightly, on PRs into `stable` and on release
tags, on iOS 27, on the iOS 18 floor, and on the Duo in all four poses.

```sh
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer \
  -testPlan UITests-Smoke \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

The Apple TV app has the same two layers: `DionysusTVTests` (the shared
test files) and `DionysusTVUITests`, whose smoke plan gates every PR and
whose full plan gates every release. Its unit tests run with:

```sh
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusTV \
  -testPlan TVUnitTests \
  -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)'
```

For debugging, `dionysus://` links open any screen, title or playback on
either app in the Simulator, without tapping through to it:

```sh
Scripts/deeplink.sh 'dionysus://play/<itemID>?t=1:02:03&stats=1'
```

They're for debugging and tests only: nothing in the app makes or shares
one, and they never change data. Every link is listed in
[`TESTING.md`](TESTING.md#deep-links-for-debugging-and-tests).

See [`TESTING.md`](TESTING.md) for the full strategy, the UI harness, and
known gaps (snapshot tests and `AetherPlaybackEngine`'s own adapter code).

## Architecture

```
DionysusPlayer/
├── App/            Entry point, root app state machine
├── Core/
│   ├── Models/          Server config, credentials, domain models
│   ├── Networking/      Jellyfin REST API client & DTOs
│   ├── Playback/        Playback engine protocol + AetherEngine adapter
│   ├── Persistence/     Keychain-backed session storage, on-device search history
│   └── Downloads/       Offline downloads — SwiftData model, file store,
│                        download/sync managers (see below)
├── Features/
│   ├── Onboarding/      Splash, first-run welcome, and the flow that hosts
│   │                    server setup and sign-in as one scene
│   ├── ServerSetup/     Server setup stage — LAN discovery or address entry
│   ├── Login/           Sign-in stage — user list, password, Quick Connect
│   ├── Home/            Hero banner, library rail, and content rails
│   ├── Collection/      Grid of a library/collection's items
│   ├── AssetDetails/    Movie/Show detail — hero header, Play/Resume/Restart,
│   │                    tabbed About/Cast & Crew/Details area
│   ├── Player/          AetherEngine-backed playback UI (online and offline)
│   ├── Search/          Jellyfin search, results list
│   ├── Downloads/       Offline-downloaded content — list, per-show/season
│   │                    grouping, and a fully local detail page
│   └── Profile/         Server/account settings, build version footer
└── Shared/         Reusable components (poster cards, async images, nav)

DionysusTV/         The Apple TV app — its own UI over the iOS app's Core
                    and view models
DionysusTVTopShelf/ The Apple TV app's Top Shelf extension
```

Playback sits behind a small protocol (`PlaybackEngine` wraps AetherEngine)
so the engine can evolve, or be swapped for previews and tests, without
touching feature code. Networking is one actor, `JellyfinAPIClient`, speaking
plain REST/JSON; tests drive it through a mock `URLProtocol`.

## Localization

The app's user-facing strings go through Apple's
[String Catalog](https://developer.apple.com/documentation/xcode/localizing-and-varying-text-with-a-string-catalog)
mechanism (`DionysusPlayer/Resources/Localizable.xcstrings`), the current
standard replacement for `.strings`/`.stringsdict` files. Only English is
populated so far — no other language is enabled yet — but the mechanism is
wired up:

- SwiftUI call sites (`Text("...")`, `Button("...")`, `.navigationTitle("...")`,
  etc.) use plain string literals, which Xcode auto-extracts into the
  catalog because of their `LocalizedStringKey` parameter type.
- ViewModel/model-layer strings (errors, curated rail titles, and similar
  non-SwiftUI text) use `String(localized: "...")` instead, since
  `LocalizedStringKey` is a SwiftUI-only convenience type.
- Server/user-supplied content (item titles, library names, cast names, ...)
  and industry-standard technical terms/formatted data (codec names, HDR
  formats, timecodes, "S1:E4"-style labels) are deliberately left as plain
  strings — see the doc comments at each such call site for the reasoning.

**The catalog only fills in from Xcode.app's own IDE build**, not from a
`xcodebuild` CLI build — extracting newly-added strings into
`Localizable.xcstrings` is an Xcode source-editor integration, not a step
the command-line build system runs. Open the project in Xcode and build once
(**Cmd+B**) to populate it. From there, a translation vendor consumes the
catalog via `Product ▸ Export Localizations…` (or
`xcodebuild -exportLocalizations -localizationPath <dir> -exportLanguage <lang>`)
to get an XLIFF file, and returns a translated one to import back in.
Adding a language later is a matter of adding it to the catalog's
`localizations` in Xcode and importing the vendor's translations — no code
changes.

## Store screenshots

[`store-screenshots/`](store-screenshots) holds two copies of the
screenshot sets, the same slides captured against two servers:

- [`demo-jellyfin-org/`](store-screenshots/demo-jellyfin-org), against the
  [Jellyfin demo server](https://demo.jellyfin.org/stable). These are the
  images shown on this page. They are not uploaded to App Store Connect,
  since not every title on the demo server is free to show in a store
  listing.
- [`apple-app-store/`](store-screenshots/apple-app-store), against the
  developer's App Review server, whose library is only Blender Foundation
  films under Creative Commons licences
  ([`docs/store/review-server.md`](docs/store/review-server.md)). These are
  the ones uploaded to App Store Connect.

Neither shows a personal library or credentials. Each holds one folder per
required size (`appstore-iphone-69`, `appstore-iphone-65`,
`appstore-ipad-13`, six PNGs each; `appstore-iphone-duo`, six at the size of
the display each shows; and `appstore-appletv`, seven at 1920×1080), at
exact store pixel dimensions and with no alpha channel, which App Store
Connect rejects, plus the raw captures in `raw/`. Every slide is a real
screenshot of the running app, framed and captioned to match the brand
palette in [`BrandColors.swift`](DionysusPlayer/Shared/BrandColors.swift).

Producing a set is two steps:

1. **Capture the raw screenshots** — manual, via Simulator. For each of
   iPhone and iPad, in both light and dark appearance where the slide calls
   for it: boot a Simulator, `xcrun simctl status_bar <udid> override
   --time "9:41" --batteryLevel 100 ...` for a clean status bar, sign in
   against that set's server, and capture Home, the Movies grid, an asset
   detail page, the player (landscape — `xcrun simctl` has no orientation
   flag, so rotate via the Device ▸ Orientation menu and screenshot; with
   Xcode 27's Device Hub the PNG comes out upright, while the older
   Simulator app needed `sips -r 270` to put it back), Downloads with a mix of
   complete/in-progress items, and Home again in the opposite appearance.
   Name them to match `Scripts/store-screenshots/gen.py`'s `SLIDES` list
   (`01-home.png` … `06-light.png`) into `<raw>/iphone/` and `<raw>/ipad/`.
   Use iOS 27 Simulators (the current set: iPhone 18 Pro Max, 1320×2868, and
   iPad Air 13-inch (M4), 2048×2732): Xcode's MCP device tools, which drive
   the taps, only accept iOS 27 runtimes.

   For the iPhone Duo, name the captures to match `gen.py`'s `DUO_SLIDES`
   into `<raw>/duo/`: the inner display held wide (2853×2007) or tall
   (2007×2853), or the outer display (1398×2034). Set poses with
   `Scripts/duo-pose/set-duo-pose.sh` (or Duology's `duo-pose`), and capture
   one display at a time with `xcrun simctl io <udid> screenshot
   --display=primary-1` (inner) or `--display=primary` (outer); both save
   upright and both show the `status_bar override`. Xcode's taps only land
   inside the outer display's 466×678pt area, so navigate on the closed
   phone, then unfold: the app keeps its screen. Launch fresh on the closed
   phone rather than signing in there, or the app stays tall when unfolded.

   For the Apple TV, sign the tvOS Simulator in to the set's server and
   capture with `xcrun simctl io <udid> screenshot` (no status bar or
   rotation to deal with): Home's hero, the Movies grid, a movie page, a
   show page, the player paused with its swipe-down panel on Info, Search
   with results, and Who's Watching?. Name them to match `gen.py`'s
   `TV_SLIDES` into `<raw>/appletv/`. The captures used for each copy are
   kept in its `raw/` folder (for example
   [`store-screenshots/demo-jellyfin-org/raw/`](store-screenshots/demo-jellyfin-org/raw)), the Apple
   TV's downscaled to 1920×1080, so a set can be re-rendered without
   capturing again.
2. **Render the store PNGs**:
   ```sh
   ./Scripts/render-store-screenshots.sh store-screenshots/apple-app-store/raw store-screenshots/apple-app-store
   ```
   This builds `Scripts/store-screenshots/shot.swift` (a headless WKWebView
   snapshot tool — no Chrome/Node dependency) and runs `gen.py` to lay each
   raw screenshot into a CSS-drawn device frame (none for the Apple TV,
   whose screenshot is the whole screen) over a brand-gradient background
   with a headline/subcopy pair, then renders each slide to an opaque PNG
   at the exact size App Store Connect expects (the Duo's open phone gets a
   faint crease where the fold is; a slide marked `pose="book"` or
   `pose="tabletop"` in `DUO_SLIDES` shows the phone folded in 3D instead,
   projected with Pillow, so `pip3 install Pillow` first). Each set renders only if its raw folder
   is there, so one set can be redone on its own; the closing report lists
   each file's size and whether it has an alpha channel.

Update the headline/subcopy text or the backdrop palette in `gen.py`
directly; re-run the render script to regenerate. See that file's own
comments for the slide list and layout parameters.

## License

GPLv3 (see [LICENSE](LICENSE)), with an added App Store/DRM exception under
GPLv3 §7 permitting distribution through the Apple App Store and similar
platforms despite their code-signing and DRM restrictions — source
obligations are otherwise unaffected.
[AetherEngine](https://github.com/superuser404notfound/AetherEngine), the
playback engine dependency, is separately licensed under LGPL-3.0 with its
own equivalent App Store/DRM exception.
[swift-ass-renderer](https://github.com/mihai8804858/swift-ass-renderer) and
[swift-libass](https://github.com/mihai8804858/swift-libass), which render
styled ASS/SSA subtitles, are MIT; the native libraries swift-libass vendors
carry their own licences (libass ISC, HarfBuzz MIT, FreeType FTL, fontconfig
MIT, libpng, and FriBidi LGPL-2.1+ — all GPLv3-compatible).
[LibTrueHD](https://github.com/superuser404notfound/LibTrueHD), which
AetherEngine pulls in for TrueHD Atmos, is MIT with Apache-2.0 crates
compiled in; DTS:X is decoded by FFmpeg itself (FFmpegBuild patches its
DTS decoder to read the height channels), under FFmpeg's LGPL-2.1-or-later.
Every library that ships in the app has its notices in
[THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES): AetherEngine; FFmpeg, dav1d,
zimg and libzvbi (through FFmpegBuild); libdovi; LibTrueHD; the six native
subtitle libraries; and the Swift packages. The License page shows them
after the app's own licence, each under the library's name.

See [PRIVACY.md](PRIVACY.md) for the app's privacy policy — also reachable
in-app from Profile.
