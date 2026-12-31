# Playback and subtitles

Loaded when working in `DionysusPlayer/Core/Playback/` or
`DionysusPlayer/Features/Player/`. The root `CLAUDE.md` has the engine
abstraction (`PlaybackEngine`, change the protocol and both conformers) and
how playback negotiates with the server; the Apple TV player's host is in
`DionysusTV/CLAUDE.md`.

## The fold (iPhone Duo)

`PlayerView` and `PlayerControlsOverlay` each read the fold
(`onActiveFoldChange`) and lay out through `PlayerFoldLayout`: tabletop puts
the picture above the fold and the whole overlay, top row and logo included,
below it; book pose moves the transport and scrubber to the trailing page.
Each reads it on its outermost frame, after the padding it drives: reading it
from `topSection`'s position fed back into that padding and locked the main
thread when folding back from tabletop. The root `CLAUDE.md`, "iPhone Duo: the
fold", has the rest.

## Seeking: exact or nearest keyframe

Since AetherEngine 7.54.0 a plain seek of AV1 on the software route lands on
the nearest keyframe (up to 10 s either way, at most half the seek's distance,
never past the playhead), which brings the picture back in well under a second
on an A15 Apple TV. Every other route is exact either way. **A jump to a place
that means something passes `exact: true`** (`PlaybackEngine.seek(to:exact:)`):
Skip Intro/Credits and a chapter, where a late landing would skip what the
viewer hasn't seen. A scrub, a 10 s skip and Restart stay plain.

**A resume isn't a seek: the load mounts there** (`load(...,
startPosition:)`, #567), exactly on every route (the native route's mount
seek has zero tolerance, the software route skips to the start PTS). Loading
at 0:00 and seeking afterwards waited for the top to start playing first,
about 3.4 s of a 4.5–5.3 s resume on an A15 Apple TV. Measured after the
fix (Bedroom, 2026-12-21, Release build, load to playing): auto-advance
into a part-watched 4K episode 1.9 s, and 3.5 s when the first segment
after the resume point was a 14.6 MB high-bitrate one; a resume launched
from the Home Screen 3.6 s, of which about 2.9 s is the TV switching to
HDR at 23.976 Hz (auto-advance skips it, the mode already matches). A
dionysus:// link's `t=` or chapter and the offline overlay's recovery go
the same way.

## Picture in Picture

PiP is wired for AetherEngine's native (AVPlayer) route only, which covers
HEVC/H.264, effectively all real content. `AetherPlaybackEngine` owns the
`AVPictureInPictureController`, built around `AetherEngine.nativePlayerLayer`
and rebuilt whenever `engine.$currentAVPlayer` re-emits, behind an
`NSObject` delegate proxy (`PictureInPictureDelegateProxy`):
`AetherPlaybackEngine` can't conform to the Objective-C delegate itself
without giving up its throwing `init()`. On PiP start and stop it calls
AetherEngine's `setNativeSubtitleRendering(_:)`, which hands the selected
subtitle track to AVKit as a native WebVTT rendition, since the app's own
`SubtitleOverlayView` isn't inside the captured layer. The software
(sample-buffer) route (AV1, VP9, interlaced, legacy sources) has no PiP: the
button is simply absent there, since `isPictureInPicturePossible` never turns
true without a controller.

## Now Playing

**`AetherPlaybackEngine` sets `engine.ownsVideoNowPlayingSession = true`
before `load()`**: the app draws its own transport rather than using
`AVPlayerViewController` (which gets Now Playing from AVKit, and must *not*
also opt in; see AetherEngine's doc comment), and without it the lock screen
and Control Center show nothing. Opting in makes the host wire the transport
commands: `AetherPlaybackEngine` registers play, pause and the 10s skips on
`engine.videoNowPlayingSession.remoteCommandCenter` (re-registered on the same
`$currentAVPlayer` signal PiP rebuilds on), and `PlayerViewModel.start()`
stages title and subtitle (`railTitle`/`railSubtitle`) with
`engine.setNowPlayingInfo(title:subtitle:artwork:)` at once, the artwork
following once `RemoteImageLoader` fetches it. (The Apple TV player is the
opposite case: it runs in an `AVPlayerViewController`, so its engine is made
with `ownsNowPlayingSession: false` and the same call stages the info as the
item's `externalMetadata` for AVKit instead; `NowPlayingMetadata`, and
`DionysusTV/CLAUDE.md`'s player section.)

**The software route publishes its own** (`engine.ownsSoftwareNowPlaying`,
set on both platforms since AetherEngine 7.48.0): it has no AVPlayer, so
neither the native session nor AVKit had anything to publish, and the lock
screen, Control Center and the Apple TV's iPhone card showed nothing for a
title on it. Which titles those are depends on the device: an iPhone 16 Pro
decodes AV1 and H.264 High 10 in hardware and plays them natively, where an
Apple TV 4K takes the software route for AV1; VC-1 is software everywhere, so
Ocean's Thirteen (LAN server) is the title to check it with (the lock
screen and Control Center card confirmed on an iPhone 16 Pro, 2026-10-30). The engine writes the shared
`MPNowPlayingInfoCenter` from the same staging (`setVideoNowPlayingInfo` over
`setExternalMetadata`) and serves play, pause, the 10s skips and scrubbing
from `MPRemoteCommandCenter.shared()` itself, so the app registers nothing
for it.

## Up Next on a download

Offline, `startOffline` resolves `nextEpisode` from the downloads
(`DownloadedNextEpisode`: the immediate next episode only, no gaps skipped),
and `NextUpOverlay` puts **Delete & Play Next** in Play Now's place
(`offersDeleteAndPlayNext`). **The countdown never deletes**: deleting is
destructive, so only the tap passes `deletingFinished` through
`PlayerView.onRequestNextDownload`, and the page deletes after the player
has closed and saved progress. The rule, what a download records for it and
the page's side are in `DOWNLOADS.md`, "Up Next offline". The card's buttons
stack at accessibility text sizes, where the thumbnail is also capped.

**The card (and Skip Intro's pill) sits above the scrubber's measured top**
(`BottomChromeTopKey`, never lower than 110pt), and the card's text is capped
at `accessibility1` (#494): at AX XXXL it was as tall as the space above the
scrubber and covered the transport wherever it sat.

## Episodes (#33)

**An episode played on its own gets an episode list in the player**
(`PlayerEpisodeListViewModel`, made by `PlayerViewModel` only when
`offers(item:trailerTitle:playbackQueue:)` allows): never a movie, a trailer
or a playlist session (a pick would leave the queue with nothing next;
Benjamin, 2026-12-17), and only when the show has another episode to offer.
Streaming, it is the whole show in one request, missing (`Virtual`) episodes
skipped, as season tabs opening on the playing episode's season (every time:
the season browsed resets as the list closes); a download
lists the show's other downloads only, never the server's. iOS draws it as
`EpisodeListOverlay`, under its own button in the chapter picker's row; the
Apple TV as the panel's Episodes tab (`DionysusTV/CLAUDE.md`). The playing
episode is marked "Playing" and picking it does nothing.

**A pick is a row play, not an advance**: the version rule is a row's
(`MediaVersionResolver`), so a title with two versions and no resume point
asks, even where auto-advance would have carried the label over. **iOS hands
off**: the player closes and saves progress as Close does, then the page
starts the pick (`PlayerView.onRequestEpisode`, wired by `ShowDetailView`; a
download through `onRequestNextDownload(id, false)`, which never deletes), so
any version question shows on the page. **The Apple TV plays it in place**
(`TVPlayerHostController.playChosenEpisode`), asking over the player as
auto-advance does. A pick that answers 404 shows the usual error.

## Reporting a stop

**A stop is reported only after a start** (`PlayerViewModel.stop()`).
Jellyfin's `UserDataManager.UpdatePlayState` (10.11) writes a reported
position straight to the resume point, so closing the player while it was
still loading reported 0 and wiped it; omitting the position is worse, since
the server then marks the item played. `start()` also checks for cancellation
before playing, so a close during the load can't play, or report a start,
after the stop it raced. While offline, `stop()` skips the report
altogether (`ConnectivityMonitor.shared.isOffline`): the request could only
time out, and every close control looked dead for 20 seconds.

## Audio offset

A global lip-sync offset (Profile → Playback) and a per-title override (the
player's Audio panel), −500…+500 ms in 10 ms steps, in `AudioOffsetStore`
(device-wide, not per user: it corrects the device's audio chain; on tvOS
that means the keychain every Apple TV user shares, since `UserDefaults` is
per user there) and applied
by `AudioOffsetController` (`viewModel.audioOffset`), which both players'
panels draw from. The load passes it as `audioDelaySeconds`, so the first
frame is in sync; a live change calls `setAudioDelay`.

- **Where it applies:** AetherEngine's `.loopback` and `.software` routes
  (`AetherPlaybackEngine.isAudioOffsetAvailable(on:)`), following
  `$videoRoute` through mid-session reroutes. `.none` is skipped
  (`audioOffsetAvailability(on:)`): the route reads it while a session is
  rebuilt, including by each offset change, and treating it as "unavailable"
  made the controls blink out and took focus off them. A change that settles
  while unavailable waits and applies when the route returns. **Not on a server transcode**:
  AVPlayer owns `.remoteBypass` and offers no audio delay (an `AVAudioMix`
  needs an `AVAssetTrack`, which HLS doesn't vend), Jellyfin's transcode
  request has no offset parameter, and AetherEngine sends only
  HEVC-in-MPEG-TS VOD through its own ingest (AE#268). The controls hide.
- **A title follows the global value until it's given its own.** The panel
  opens on This Title; All Titles edits the global value and drops the
  title's own; Reset to Global (This Title only) drops it too.
- **A change settles for 0.75 s before reaching the engine**
  (`settleDelay`): each one costs a session-preserving reload on `.loopback`
  (about 0.3 s of held picture), a seek on `.software`. It saves at once, and
  closing the panel applies what's waiting (`flush()`).
- **On iOS it's a page of its own under Audio** when the title has a choice of
  tracks, reached from an "Audio Offset" row below
  them; with one track it sits on the Audio page itself. `+`/`−` repeat
  while held (`.buttonRepeatBehavior`).
- **The software route runs slightly offset on an eARC chain** (Living Room,
  2026-10-18), the reason this exists; the upstream report waits on a
  measured value.

## Spatial Audio (TrueHD Atmos and DTS:X)

Apple platforms can't bitstream TrueHD or DTS-HD, so AetherEngine decodes
them and, in the app's bridge mode (the engine default, `.surroundCompat`),
re-encodes to Dolby Digital Plus: the height channels are lost. Two settings
(Profile → Spatial Audio, both off by default, per device like the audio
offset: `SpatialAudioStore`) render them instead into a speaker bed
(`LoadOptions.objectAudioRendering = .render(layout)`, since AetherEngine
7.50.0). The bed goes out as lossless 24-bit PCM, which tvOS wraps in Dolby
MAT for an Atmos receiver and iOS plays as Spatial Audio, and as lossy Apple
Positional Audio (APAC) where AirPlay is in the route at load: PCM reached
AirPlay as stereo. It needs the `TrueHDObjectAudio`/`DTSXObjectAudio` traits
(`Packages/AetherEngineWithObjectAudio`, root `CLAUDE.md`). Design:
`docs/superpowers/specs/2026-10-19-spatial-audio-resume-season-tiles-design.md`.

- **Replaced APAC rather than joining it**: APAC or
  PCM is how the bed travels, not something a viewer can choose well, and
  `.render` makes the one call that matters (AirPlay). PCM also drops the
  APAC encode, about a core, which on the A15 Apple TV was the half of the
  work behind #850. The cost is disk: 1.15 Mbit/s per bed channel (~13.8
  for 7.1.4) in the Read-Ahead Buffer's segments. If a sink misbehaves on
  PCM, the fallback is a hidden Advanced switch forcing `.apac`, not a third
  option.
- **An AirPlay change mid-session rebuilds the bed**
  (`AetherPlaybackEngine.observeAudioRoute()`): `.render` decides at load
  only, so picking a HomePod mid-film left PCM going to AirPlay. A route
  change that adds or drops an AirPlay port reloads in place, mounted
  playing or paused as it was (`spatialBedNeedsRebuild`). Not across an
  external-playback edge (the video AirPlayed to a TV): AetherEngine reloads
  the session itself there, which re-chooses the bed. Shipped untested on
  hardware (no AirPlay device to hand).
- **One rendering per session, for both formats.** `objectAudioRendering` is
  `.off` or `.render(layout)` and applies to TrueHD Atmos and DTS:X alike, so
  two toggles with their own layouts need the format known before load.
  `PlayerViewModel.start()` predicts the track (`SpatialAudioRules`: the
  remembered choice, else the default, swapped for a same-language
  Atmos/DTS:X track when rendering would be on for it, as the engine's own
  pick does), loads with that format's layout, and once the remembered track
  is applied rebuilds once if the playing track needs another
  (`setSpatialAudio`, `reloadAtCurrentPosition(applying:)`, at the resume
  point the load mounted). An audio switch to a track needing another rendering rebuilds the
  same way first; the switch itself then replays the loaded options.
- **The rendering's rebuild goes before the audio switch, never after.** The
  reload keeps the playing track by itself (`LoadOptions` has no public track
  override), and AetherEngine's `selectAudioTrack` is a rebuild of its own on
  a task: a reload started while it's pending cancels it and rebuilds on the
  old track. So `PlayerViewModel.selectAudioTrack` queues the switch behind
  the rebuild (two rebuilds for a switch that changes the rendering), and
  `stop()`/`start()` cancel one still queued. `FakePlaybackEngine.audioEvents`
  pins the order.
- **Engine track ids aren't `MediaStream.index`**: external streams shift
  Jellyfin's numbering. `PlayerViewModel.physicalIndex(of:in:)` and
  `audioStream(forEngineTrackID:in:)` translate, shared with the Atmos hint.
- **Where it can't apply, nothing is rendered or rebuilt**: a server
  transcode (AVPlayer never sees the track), offline (downloads are
  HEVC/MP4), and the engine's own refusals (non-48 kHz, DTS:X's object
  presentations, OS below 26), which keep the bridge with the audio intact.
  The software route renders too since AetherEngine 7.48.0, and its own
  track pick prefers Atmos/DTS:X as the prediction assumes. DTS:X renders into 7.1.4 and 9.1.6 only, so its picker offers
  nothing else. The settings are hidden below iOS 26 and where a trait isn't
  built in (`SpatialAudioSupport`).
- **Playback Stats shows the bed's form in the audio Decoder row**
  (AetherEngine's own label: "TRUEHD Atmos → PCM 7.1.4", "DTS:X → APAC
  9.1.6"), **and a "Spatial Audio" row while it plays**, from
  `LiveTelemetry.objectAudio` ("7.1.4 · 13 objects, 4 overhead"; DTS:X shows
  its height channels): the one in-app sign the route was taken. tvOS's
  engine loops a silent Atmos stream so soundbars light their indicator
  (`AtmosOutputActivator`), only while every output is HDMI; nothing to do in the app.
- **What a receiver shows** (the help page lists all three): Dolby Atmos, Multichannel PCM or LPCM, never DTS:X. tvOS
  sends the bed as Dolby MAT, which some sinks show as Atmos on their own;
  AetherEngine's silent Atmos stream (above) lights the rest for TrueHD
  Atmos, and never runs for DTS:X, so a DTS:X film may show as multichannel
  PCM (measured: Gravity shows Atmos, Apollo 13 "Multi In").
- **The section's footer is one sentence, and the rest is a page of its
  own** (`SpatialAudioHelp`): iOS's footer ends in
  Learn More…, which opens a sheet; the Apple TV's section ends in an About
  Spatial Audio row, since focus never reaches a footer there. Nothing on it
  may call the feature beta: App Review rejects a store build with a feature
  labelled beta (guideline 2.2; `SpatialAudioHelpTests` keeps it out).
- **Stalls on the A15 Apple TV were AetherEngine #850, fixed in 7.48.0.** If
  they come back, the Read-Ahead Buffer can't help: the segment producer is
  the limit, not the network. Check a Release build first: a Debug build's
  unoptimised engine runs the Atmos render at ~0.2x real time.

## Night Mode

One switch over three saved levels, like Night Shift (#363; design in `docs/superpowers/specs/2026-11-16-night-mode-design.md`):
Night Audio, Volume Limit and Brightness, stored per device
(`NightModeStore`: `UserDefaults` on iOS, the shared keychain on tvOS) and
shown in the player (a moon button on iOS, the Night tab on the Apple TV) and
in Profile → Playback → Night Mode.

**There is one stored on/off value, always the one in force.** The switch
sets it and the schedule sets it at each boundary; there is no separate
override. A manual flip lasts until the next boundary, turning the schedule
off keeps the value, and turning it on (or editing a time) changes nothing
until a boundary passes. `NightModeScheduleRules` is the pure function of
(schedule, last boundary applied, now): the latest boundary since the last
one applied wins, so boundaries missed while the app wasn't running collapse
at launch. A window may cross midnight; equal times never trigger (the page
says so). `NightModeController` owns the value, wakes at the next boundary so
one that passes mid-playback applies at once, and re-evaluates on foreground
and on `significantTimeChangeNotification`.

- **Night Audio is `AudioShaping(compressor: .night)`**, passed at load
  (`LoadOptions.audioShaping`) and changed with `setAudioShaping`. It decodes
  the audio to PCM, so **passthrough is traded for it** (Dolby Digital Plus
  Atmos included, which the channel bridge plays as 5.1), and the panel's
  note says so.
- **It keeps the Spatial Audio render** (AetherEngine 7.82.0): with
  `objectAudioRendering` on and no channel cap, the engine shapes the
  rendered TrueHD Atmos or DTS:X bed itself, heights included (its
  formats.md, "Atmos keeps its heights under shaping"). So a load passes
  Spatial Audio as usual and toggling Night Audio is the shaping's rebuild
  alone. Before 7.82.0 shaping replaced the render, and the view model
  loaded with Spatial Audio off and rebuilt it when Night Audio ended.
- **On a server transcode (`.remoteBypass`) it can't apply**: AVPlayer owns
  the audio, `audioShapingState` reads `.unavailable` and the row says "Not
  available when transcoding". The next stream that can, gets it.
- **Toggling it holds the picture** while the engine rebuilds at the
  playhead: AetherEngine quotes 0.3 s, **1 to 2 s measured on the Living Room
  Apple TV** (accepted). Repeated calls fold.
- **A switch the schedule makes mid-play eases in and says so**
 : the dimming fades and the volume ramps over 2 s
  (`nightModeTransitionDuration`; the views animate to
  `videoDimFadeSeconds`, and `rampVolume` steps `engine.volume` 20 times a
  second), and a capsule in the toast's style says "Night Mode starting as
  scheduled" or "… ending as scheduled" for 2.5 s, announced to VoiceOver
  (`NightModeNotice`, drawn by `NightModeNoticeOverlay` in each player, since
  `ToastHost` sits under the full-screen player). The controller hands each
  change its cause (`NightModeChange`); a change by hand applies at once,
  says nothing and cancels a running ramp. Night Audio's rebuild can't ease
  and starts at once. Only an open player follows the controller, so the
  notice never shows elsewhere. The dim layer is always mounted on both
  apps, or the ~10 Hz re-renders cut its fade.
- **Volume Limit is `engine.volume`**, replayed on every load. The design
  feared it might not reach audio passed undecoded to a receiver. **Measured
  (Living Room, 2026-11-16): it applies on every route**, because the Apple
  TV decodes everything to multichannel PCM before HDMI (the AVR shows "Multi
  In" even for stream-copied E-AC-3); seen on Nobody 2 (DD+ stream copy), Life
  of Brian (TrueHD) and Gravity (TrueHD Atmos rendered to a bed). So no note
  ships.
- **Brightness is a black layer** (opacity `1 - brightness`) in `PlayerView`
  above `SubtitleOverlayView` and below Playback Stats, the controls and
  every overlay, so subtitles dim and the controls never do. It is framed to
  the picture (`foldLayout.videoHeight`, so tabletop dims the picture only),
  ignores hits and is hidden from accessibility. **Picture in Picture isn't
  dimmed** (the window is the system's). It dims Dolby Vision evenly
  (checked on Gravity). The Apple TV's layer is in `TVPlayerOverlay`
  (`DionysusTV/CLAUDE.md`, "The swipe-down panel").
- **Device checks of the Atmos render need a Release build**: a Debug build
  ran Gravity at about 0.2x real time and stalled. Night Mode itself works in
  Debug. A development-signed Release build is `xcodebuild -configuration
  Release CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development"
  PROVISIONING_PROFILE_SPECIFIER="" DEVELOPMENT_TEAM=<team>`.
- **Both levels are one row on both apps**, `[0%] [−] value [+] [100%]`
  (`NightModeLevelRow`): −/+ step 5% and repeat while held, a button that would do nothing
  is dimmed. Under VoiceOver (`@VoiceOverEnabled`) a row is **one adjustable
  element** (5% a swipe) with "Set to 0%" and "Set to 100%" as actions. The
  levels can be set while Night Mode is off and show greyed.
- **Tests.** `NightModeController.isolated()` (in `DionysusPlayerTests`) is a
  controller over in-memory storage with no wakes, so a view model under test
  never reads the device's own; `UITestHarness` clears `NightModeStore` between
  launches. The `transcode` stub scenario puts the fake engine on the
  server-transcode route. Journeys read what was applied from Playback Stats'
  "Night Mode" row, which lists only the parts off their normal value (and is
  absent when none is, Night Mode off included); the dimming layer has no identifier on
  either app. `TESTING.md` lists the journeys, and the `-UITestShowTimeZone`
  probe the schedule's time-zone check uses.

## Read-Ahead Buffer

**How far ahead a direct-play file is loaded is a setting** (Profile →
Playback → Advanced, both apps; `ReadAheadBufferStore`): 30 s to 10 min in
30 s steps, 5 min by default, read at each load and passed as
`LoadOptions.forwardBufferSegments` (counted in the 1 s segments the
start levers below ask for, so 5 min is 300). AetherEngine's own default, about 40 s, ran dry on a 4K remux over
powerline and Wi-Fi: a direct-play remux has one fixed
bitrate, so the buffer is its only cushion, where a streaming service drops
quality instead. Players for local libraries buffer in minutes (Infuse,
Kodi's raised caches); ExoPlayer's 50 s and AVPlayer's own are tuned for
adaptive streams. Segments are disk-backed (~750 MB for 5 min of 4K) and the
engine caps the window at a quarter of free space. It does nothing on a
server transcode (`nativeRemoteHLS`), where AVPlayer buffers against the
server itself. Playback Stats' "Buffered" KB is what lies ahead in the
engine's segment cache (`SessionCacheStatus.currentForwardBytes`, since
AetherEngine 7.45.0); before, it read `liveTelemetry.cachedBytes`, which
also counts the already-watched segments kept for seeking back. The seconds
figure is AVPlayer's own, only a few segments. **On the software route**
(AV1, VC-1 and the like on device; every direct-play session on the
Simulator) the seconds are the engine's packet cache ahead of the playhead
(`bufferedPosition − currentTime`), which fills to the Read-Ahead Buffer, and
there is no KB: the engine publishes only that cache's resident size, played
packets included.

**Closing the player keeps its segments for a Resume**
(`LoadOptions.retainsSessionCacheAfterStop`, AetherEngine 7.71.0, AE#1095):
the next load of the same URL with equal options plays from disk and fetches
only what is missing. One stopped session is kept per process, in the disk it
had while playing; any other load deletes it, and so does process exit. The
direct-play URL carries no per-play id, so a Resume matches; a Spatial Audio
rebuild or a changed setting changes the options and starts cold. Native
loopback only: the engine ignores it on a server transcode and the software
route.

**Direct play turns on AetherEngine's start and seek levers** (7.83.0, all
off upstream; ignored on a server transcode). Numbers are the engine's own,
taken on a Mac against a throttled origin, none on an Apple TV:

- `vodSegmentDuration` 1 s (`ReadAheadBufferStore.secondsPerSegment`, which
  the read-ahead count divides by, so the two can't drift): a start or a
  seek outside the buffer waits for whole segments. A resume went from 4.8
  to 3.5 s at 50 Mbit/s and 1.5 to 1.1 s at 300. The engine won't cut
  shorter than a file's keyframe interval (or 4 s without a keyframe index),
  so a file with sparse keyframes buffers further than the setting says,
  within the disk budget. A session kept for Resume from a 4 s build isn't
  reused, once.
- `vodStartsPromptly`: playback starts, and goes on after a seek, once 1.5 s
  is buffered and filling at 1.5x, rather than when AVPlayer trusts the
  link. Pays on a remote server (a seek at 50 Mbit/s: 4.0 to 2.8 s with the
  1 s cut); a link that collapses right after starting can stall.
- `boundsResumedHeadFetch`: a resume asks for 4 MB of head instead of 32,
  so the seek to the resume point reuses the connection. Pays behind a TLS
  proxy; costs a request only when the open reads past 4 MB. It keys on the
  load's `startPosition`, so it did nothing until a resume was mounted
  rather than sought (#567).
- Left off: `sourceTailPrefetchBytes` (an MKV's index past 64 KB costs one
  more request at open; 512 KB on every open measured 0.06 s).

**A direct-play session downloads each source byte once**
(`LoadOptions.sharesSourceBytes`, AetherEngine 7.85.0, off upstream): the
subtitle and attachment readers and every reopen after a seek read what the
session already fetched before asking the server. Upstream measured 210 MB
instead of 290 MB at 18 Mbit/s with subtitles and seeks, but at its default
subtitle reach; ours is 0, which already avoids the largest duplicate, so
expect less. It holds up to 64 MB in memory (`sourceByteStoreMemoryBytes`) and
spills to the session cache's disk budget; `stop()` drops it. Not yet measured
on an Apple TV. It names the session, so `reloadAtCurrentPosition` can't
change it. Ignored on a server transcode.

**A server transcode gets 90 s to show its first frame**
(`LoadOptions.nativeRemoteHLSReadinessBudgetSeconds`, AE#1123), twice the
engine's default: a Jellyfin 4K HDR conversion during a library scan took
45 s, and the engine then ended the session. Only a session where nothing
happens at all waits that long.

## Deinterlacing

**Every load asks for decomb** (`LoadOptions.deinterlaceDecomb`,
AetherEngine 7.80.0, AE#1230): 1080i and 480i shot as whole pictures (studio
shows, progressive SD series) keep the vertical detail bwdif halves wherever
something moves, and true interlace looks as before. It needs an A14 or later
GPU (Apple TV 4K from the 3rd generation); elsewhere, and if the filter
fails, the engine runs `bwdif_videotoolbox` as before. Upstream leaves it off
by default until it has been compared with bwdif on a TV, so a device check
on an interlaced title is owed; it costs about twice bwdif per 1080i frame
(M1 Max), untimed on an Apple TV (`[Deinterlace] timing` in the log).

## After the app comes back from the background

**A paused title keeps its decode pipeline in the background**
(`engine.retainsVideoPipelineWhenBackgrounded`, AetherEngine 7.48.0, set on
both platforms; 2026-10-30), so coming back to it costs no rebuild. The
system may still invalidate the decoders while the app is suspended (the
software route rebuilds a lost VideoToolbox session itself; the native
route's recovery is AVPlayer's). A session playing as the app leaves, or resumed
from the lock screen while away, still gets the background teardown:
AetherEngine releases its decode pipeline after the grace window
(`backgroundTeardownGraceSeconds`), and reloading on return is the host's job
(`reloadAtCurrentPosition()`'s doc comment). The
player reloads on `didBecomeActive` (with a fallback inside `play()`), and
**mounts the rebuild paused** (`reloadAtCurrentPosition { $0.autoplay = false }`,
AetherEngine#460): pausing after an autoplaying reload wedged the native route
on a permanent spinner. A paused mount publishes no clock, so
`pausedRebuildAnchor` stands in for the engine's zeroed one until a real tick,
seek or load; without it the scrubber read 0:00 and the progress reporter
saved that as the resume point. Duration is bridged from `engine.$duration`'s
own publisher, since the clock's ticks stop while paused.

## Subtitles

Two renderers, split by codec. **ASS/SSA goes to libass**
(`ASSSubtitleRenderSession`, on the `swift-ass-renderer` package); everything
else (SubRip, WebVTT, teletext, PGS and other bitmaps) renders through
`SubtitleOverlayView`'s own SwiftUI path on the cues AetherEngine publishes.

- **`LoadOptions.preserveASSMarkup` is deliberately not set.** The app fetches
  the complete `.ass` script itself (Jellyfin extracts any stream, embedded
  ones included, at `JellyfinAPIClient.subtitleURL`; `DownloadManager` stores
  every non-bitmap track as a sidecar), so AetherEngine's cue path stays as it
  is for every track. The flag is unnecessary here, not dangerous: it is
  gated by codec on the embedded path too, in `EmbeddedSubtitleDecoder.init`,
  which narrows it once into a stored property (now `emitsRawASSLines`).
  Don't re-raise AetherEngine#587, which upstream refuted by measurement.
- **The engine is told the app offsets no subtitle**
  (`engine.maximumSubtitleOffsetSeconds = 0`, AetherEngine 7.62.1): at the
  default 60 s, an embedded subtitle on direct play started a second reader
  that downloaded the video again (about 244 MB a minute against 105 for
  1080p, AE#1015) to decode cues for an earlier offset. A bitmap track still
  reads the 15 s behind each seek landing (AE#1022), so a line a seek lands
  inside shows. **A subtitle offset control would have to raise it** to the
  offset's range, or its cues won't be there.
- **A whole script, loaded once, never `reloadTrack` per cue.**
  `swift-ass-renderer` exposes only whole-script load and reload, and
  `reloadTrack` frees the current track synchronously, so feeding it a growing
  script blinks the subtitle off on every rebuild. It reloads only on a
  geometry change (0.4–1.7ms for a 218KB script), without clearing the
  outgoing frame.
- **Engine track ids match nothing on the server**, so a selected track is
  mapped back by *ordinal*, two ways. A track AetherEngine demuxed pairs with
  its `MediaStream` among *embedded ASS* entries
  (`jellyfinStream(forTrack:engineTracks:mediaStreams:)`); a sidecar the app
  registered pairs with what it was built from, among *externals*
  (`registeredSidecar(forTrack:engineTracks:registered:)`, shared by the
  streaming and offline paths). Both sides must be filtered identically:
  counting the wrong tracks serves another track's script, which reads as a
  bad file. `ASSSubtitleMappingTests` pins both.
- **On a transcode, the container's text tracks must be registered as
  sidecars.** The server's HLS carries no rendition for them, so nothing
  demuxes them, and every embedded SubRip and ASS track vanished from the
  picker until `externalSubtitleStreams(from:isRemoteHLS:)` registered them.
  Jellyfin says which: asked with this app's `DeviceProfile` it answers
  `MediaStream.deliveryMethod == "External"` for exactly those (and `"Encode"`
  for bitmaps it burns in). That is **not** `isExternal`, which says where the
  stream lives (an embedded ASS track on a transcode is `isExternal: false`
  with `deliveryMethod: "External"`). The route gate matters as much: direct
  play reports the same `"External"` where the engine already lists the
  tracks, so registering there shows every track twice (both checked on
  10.11.11). AetherEngine supports sidecars on the `nativeRemoteHLS` bypass
  since 6.14.0.
- **A cold fetch can take over a minute.** Jellyfin extracts an embedded track
  on demand and caches it (70s for a 4K remux, 0.03s after), so the request
  carries its own 180s timeout (`URLSession`'s 60s default cut it off), and
  until the script lands the cue path renders the track unstyled.

### Timing on a transcode

**libass is timed off AVPlayer's own subtitle timing, not the raw playhead.**
On a transcode AVPlayer's item time runs *ahead of the picture* after a seek:
Jellyfin restarts the transcode at the keyframe before the requested segment,
and AVPlayer anchors its timeline to the first segment it loads (measured
0.8–8.3s on one film). It keeps that anchor across job restarts, so segment
timestamps can't recover it (tried). AVPlayer's timing of the WebVTT rendition
AetherEngine injects for the same track does know it, and since AetherEngine
7.15.2 (#616, filed and verified by this app) the engine measures the lead
and publishes `sourceTime` without it. **Don't add a host-side offset**: it
would subtract the lead twice. Three things remain the app's job:

- **The rendition must stay selected**, or the engine has nothing to measure;
  an app-owned `AVPlayerItemLegibleOutput` suppresses its drawing
  (`setNativeSubtitleCapture`). Two traps, both found on device: an output
  that starts suppressing while AVPlayer is drawing a line freezes that line
  on screen for good, so the rendition is deselected *before* the output
  attaches; and a (re)attached output re-delivers the line on screen as new.
- **The engine re-measures only when a line starts**, so between a seek
  landing and that line `sourceTime` still carries the previous lead (up to
  1.8s off on device). `ASSSeekHold` paints nothing in that window, gated on
  the engine's `clock.sourceTimeFollowsPicture` (7.16.0, added at this app's
  request). The engine re-assigns `false` at every jump, so the sink must not
  deduplicate it.
- **The hold gives up after 5s of playback**, since the flag only turns true
  on a line the WebVTT rendition carries, and libass may have others to draw.
  That time is summed from small item-time steps, so a pause never releases
  the hold and a seek never counts towards it.

Direct play and offline need none of this: there `sourceTime` is the source
PTS.

### Bitmap cues and anamorphic video

`SubtitleOverlayView` places every cue against the *displayed* picture
(`pictureRect`): the coded size (`videoNaturalSize`) times AetherEngine's
pixel aspect ratio (`videoPixelAspectRatio`, from `sourceVideoPixelAspectRatio`),
so 720×576 at 64:45 is a 16:9 picture. A bitmap cue (PGS, DVB, DVD) maps as
`SubtitleImage.canvasSize` documents (`imageCueFrame`): the canvas,
in coded pixels, goes onto the coded frame width-aligned and centred (a
cropped-video rip's canvas is taller than its video), then that rect scales
onto the picture per axis. Since AetherEngine 7.56.0 (DVB) and 7.59.0 (DVD)
those planes report the coded frame as their canvas, which then covers the
picture exactly, anamorphic video included. Square pixels, nearly everything, are
unchanged; `SubtitlePictureGeometryTests` and `PlacedSubtitleJourneyTests`'
`anamorphicVideo` journey pin both.

### ASS/SSA Subtitles

Profile → Playback → Advanced → ASS/SSA Subtitles, on by default
(`styledASSSubtitlesEnabledDefault`), is an escape hatch for a script whose
typesetting fights the phone. The one gate is
`PlayerViewModel.handleSubtitleTrackChange`'s `isStyledASSEnabled()`; off, an
ASS track renders like SubRip, unstyled. It's read at each track selection.
`isStyledASSEnabled` reads `object(forKey:)` before `bool(forKey:)`, which
reports `false` for a key never written and would ship the feature off for
everyone who never opened Settings.

### Subtitle Style

Profile → Playback → Subtitle Style (both platforms) picks how
`SubtitleOverlayView` draws a **text** cue: **Match
System**, the default, or **Dionysus**, the app's own look
(`SubtitleTextStyle.dionysus`). System reads Settings › Accessibility ›
Subtitles & Captioning through AetherEngine's `SubtitleCaptionStyle` (7.48.0)
in `SystemCaptionStyle`, which also follows changes while a title plays.

- **A field the user left alone keeps the Dionysus look**, as AetherEngine
  documents for a host drawing its own overlay (a field is set only where it
  differs from the system's default). So someone who never opened that page
  sees no difference, which is why System is the default: it changes
  only what someone chose there on purpose.
- **The background restyles the Dionysus panel** (one rounded panel per cue,
  not the system's per-line strip), and the system's window is a second panel
  behind it. Edge styles are approximated with shadows. Text colour follows
  the system's precedence against a cue's own colour
  (`SubtitleTextStyle.runColor`); a cue's font is never read.
- **Not restyled**: bitmap subtitles, and styled ASS through libass, which
  keeps the author's typesetting. Native-route Picture in Picture draws its
  WebVTT rendition in AVKit, which follows the system style in either mode.

### Geometry

libass gets a frame from the picture's top edge to the bottom of the overlay,
with `ass_set_margins` describing the bar below the picture and
`ass_set_use_margins` on, the documented way to put subtitles in the
letterbox. Dialogue moves into the bar; `\pos` signs stay on the picture.

- **The drawable region is the picture intersected with the safe area**, its
  bottom raised for the transport. The overlay ignores the safe area to sit
  over full-bleed video, so nothing else keeps subtitles off the rounded
  corners and sensor housing (a screenshot can't show it; only the device
  can). The insets come from the window: a `GeometryReader` inside an
  `ignoresSafeArea` view reports zeroes (measured).
- **The margins are signed; in landscape the bottom one is negative**, which
  libass documents as a cropped picture: the picture fills the screen and the
  frame stops short of the chrome. Clamping to zero mapped every `\pos` sign
  into a too-short rectangle (a sign at y 20–34 against 29–49, 30% small).
  `ASSSubtitleGeometryTests` pins both orientations.
- **Landscape needs `ass_set_font_scale`.** libass scales a regular event to
  the smaller of the frame and the video area, a positioned one to the video
  area. In landscape the frame is the smaller, so dialogue rendered 7% small
  at rest and 28% with the controls up (measured by rendered width).
  `Geometry.fontScale` (`max(1, pictureHeight / frameHeight)`) restores
  dialogue, `\pos` and `\an8` and is exactly 1 in portrait. Positioned events
  are unaffected (measured). `ass_set_storage_size` is not this knob (aspect
  ratio and blur only).
- **No top margin.** `use_margins` relocates every *regular* event into the
  margins, top-aligned ones included, so a top margin sent an `\an8` sign
  into the bar above the picture (y 9–23 against a picture at 324). The cost
  is that a bare `\an5` centres in the frame and sits low; `\an8` is common in
  typesetting and a bare `\an5` rare (usually with `\pos`, which is exempt).
- **The bottom clearance is measured**: `PlayerControlsOverlay` publishes its
  chrome's top edge through `BottomChromeTopKey`, since the chrome's height
  varies (the chapter and format row comes and goes) and it respects the safe
  area while the overlay doesn't.

### Fonts

**On direct play the engine reads a file's fonts after the first frame**
(AetherEngine 7.75.0, AE#1129; #511), so tens of megabytes of them never hold
up the start (upstream measured 94 MB taking one from 1.0 s to 12.1 s). The
script usually lands first and renders in fallback faces;
`PlaybackEngine.onFontAttachmentsChange` (`$fontAttachments`) re-renders it
in the file's own when they arrive. An empty list there is a reload in place
re-reading them, and the faces loaded stay. Direct play never fetches fonts
from the server, even while the engine's read is pending: the server holds
the same faces. If the engine's read fails (it logs
`[Attachments] side read failed`), the script stays in fallback faces.

**Embedded fonts are registered with CoreText, not fontconfig.**
`engine.fontAttachments` (from AetherEngine's probe, whatever
`preserveASSMarkup` says) are written to a temp directory and registered with
`CTFontManagerRegisterFontsForURL` at `.process` scope; the fontconfig
provider would resolve embedded faces at the cost of every system one.
Teardown unregisters exactly what it registered.

**Two routes have nothing to probe and fetch the fonts instead**: a server
transcode (nothing local demuxes the source) and offline (MP4 has no
attachment streams). `MediaSourceInfo.mediaAttachments` lists them on every
route (checked on 10.11.11), so live playback fetches
`/Videos/{id}/{source}/Attachments/{index}` and `DownloadManager` stores them
as sidecars at enqueue. Build that URL from ids: `MediaAttachment.deliveryUrl`
is filled only when the request carried a `DeviceProfile`.

- **The engine's own attachments win whenever it has any**
  (`assFonts(engineAttachments:fetched:)`). Not a merge: on direct play both
  lists hold the same faces, and merging registers each twice.
- **Fonts never gate the script.** The script is applied the moment it lands
  and the fonts re-apply when they arrive (one extra parse), on every route.
  `StyledSubtitleJourneyTests`' `.slowSubtitleFonts` journey pins it on a
  transcode and failed against a build that waited; `PlayerViewModelTests`
  pins direct play's wait for the engine.
- **Not every attachment is a font** (cover art is common).
  `JellyfinAPIClient.isFontAttachment` takes codec, MIME type or extension as
  sufficient, with WOFF the one veto, since `CTFontManager` can't register it.
- **Attachments are rare** (4 of 932 MKVs in the library this was built
  against), so all of this must cost nothing when there are none.
