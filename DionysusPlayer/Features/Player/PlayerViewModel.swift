import CoreGraphics
import Foundation
import OSLog
import Observation
import os

@MainActor
@Observable
final class PlayerViewModel {
    private static let logger = Logger(subsystem: "com.dionysus.player", category: "PlayerViewModel")

    private(set) var state: PlaybackState = .idle
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var item: MediaItem?
    /// Set only when this session plays a trailer file (#34): its title, in
    /// place of the item's, and the mark that nothing follows it.
    let trailerTitle: String?
    /// What the player and Now Playing call this session.
    var displayTitle: String { trailerTitle ?? item?.railTitle ?? "" }
    /// The offline path's local-file logo, set only by `startOffline`.
    /// `item.logoImageURL` is structurally `nil` there — the synthetic
    /// `BaseItemDto` carries no `imageTags` — so `PlayerControlsOverlay.titleRow`
    /// checks this first. `nil` on the live path, and for an offline item with no
    /// downloaded logo, which falls back to title text.
    private(set) var offlineLogoURL: URL?
    private(set) var errorMessage: String?
    /// What recovery `errorMessage` allows; `nil` exactly when it is. Drives
    /// `PlayerView`'s Retry-versus-Close branch.
    private(set) var failureCategory: PlaybackFailure.Category?
    /// Decoded subtitle cues, unfiltered: a window ahead of the playhead, not
    /// only what is active. `SubtitleOverlayView` filters against `sourceTime`.
    private(set) var subtitleCues: [SubtitleCueDisplay] = []
    /// The source-PTS playhead `subtitleCues` are stamped against, separate from
    /// `currentTime`'s AVPlayer clock, which diverges across producer restarts.
    private(set) var sourceTime: TimeInterval = 0
    /// Renders authored ASS/SSA styling. Owns its own frame state;
    /// `SubtitleOverlayView` paints what it produces and suppresses its own text
    /// rendering while `isRenderingStyledASS`.
    let assRenderSession = ASSSubtitleRenderSession()
    /// True while the selected subtitle track is ASS/SSA and libass owns the
    /// paint for it.
    private(set) var isRenderingStyledASS = false
    /// Bumped whenever libass produces a new frame, so the overlay's body
    /// re-runs (the session itself is deliberately not `@Observable`).
    private(set) var assFrameGeneration = 0
    /// The time libass renders at, and the one its accessibility text is read
    /// at: `sourceTime`, whenever `assSeekHold` isn't holding it back.
    private(set) var assRenderTime: TimeInterval = 0
    /// True while a transcode's styled track doesn't yet know where the picture
    /// is — just after a seek, until the first line starts. The overlay paints
    /// nothing rather than a line at the wrong moment.
    private(set) var isStyledASSTimingPending = false
    /// Only on a server transcode, where the engine's playhead is briefly off
    /// the picture after every seek. See `ASSSeekHold`.
    private var assSeekHold: ASSSeekHold?
    /// The engine's latest `sourceTimeFollowsPicture`, kept so a hold created
    /// mid-session starts from it.
    private var sourceTimeFollowsPicture = true
    /// Whether this session plays a server transcode through AVPlayer, the one
    /// route whose styled track needs `assSeekHold`.
    private var isRemoteHLSSession = false
    /// Guards against a slow script fetch landing after the user has moved on
    /// to a different track.
    private var assScriptTask: Task<Void, Never>?
    /// The media streams this session is playing, kept so a subtitle track
    /// selected later can be mapped back to its Jellyfin `MediaStream`.
    private var mediaStreams: [MediaStream] = []
    /// The Jellyfin streams this session handed the engine as external
    /// sidecars, in the order they were handed over — which is what makes the
    /// ordinal in `registeredSidecar(forTrack:engineTracks:registered:)`
    /// meaningful. Empty on a direct play with no sidecar files.
    private var externalSubtitleStreams: [MediaStream] = []
    /// The attachments the active source declares, kept for the same reason
    /// `mediaStreams` is: they are only needed once an authored-ASS track is
    /// selected, which can be long after `start()`.
    private var mediaAttachments: [MediaAttachment] = []
    /// Fonts fetched from the server or read off a download, for the routes
    /// where AetherEngine has none of its own. Never consulted when the engine
    /// does — see `assFonts`.
    private var fetchedASSFonts: [ASSFontAttachment] = []
    /// Coalesces the font fetch: the engine re-announces a track selection
    /// whenever it republishes the track list, and every announcement would
    /// otherwise start its own download of the same faces. Same shape as
    /// `JellyfinAPIClient`'s in-flight re-authentication task.
    private var assFontTask: Task<[ASSFontAttachment], Never>?
    /// The fetched script, held until the overlay reports its geometry.
    private var assScript: String?
    /// The track `assScript` belongs to, so a re-emitted selection for the same
    /// track doesn't re-fetch.
    private var loadedASSTrackID: Int?
    /// The track a fetch is currently in flight for. Separate from
    /// `loadedASSTrackID`, which is only set once the script has landed: the
    /// engine re-announces the selection whenever it republishes the track
    /// list, and a cold fetch can run for over a minute, so without this the
    /// announcement would cancel and restart the request every time — a cold
    /// track could never finish loading.
    private var fetchingASSTrackID: Int?
    private var assGeometry: ASSSubtitleRenderSession.Geometry?

    /// Drives the PiP button's enabled state.
    private(set) var isPictureInPicturePossible = false
    /// While `true`, `PlayerView` shows a placeholder over the video surface.
    private(set) var isPictureInPictureActive = false

    /// The item following this one, for `NextUpOverlay`. `nil` until the
    /// fire-and-forget lookup in `start()` resolves, and once there is nothing
    /// left to play.
    ///
    /// `loadNextUpItem(for:images:)` resolves it two ways. With a non-empty
    /// `playbackQueue` it is the next member — a local lookup, no network call,
    /// and not restricted to episodes, since a Playlist's next member can be a
    /// Movie. Otherwise, for an episode, `JellyfinAPIClient.nextEpisode(...)`
    /// rather than `nextUp(...)`, which can't answer this reliably mid-playback.
    private(set) var nextEpisode: MediaItem?
    /// The show's episodes, for the player's Episodes button (iOS) and tab
    /// (Apple TV), #33. `nil` unless `PlayerEpisodeListViewModel.offers`
    /// allows it; offline, also `nil` with no other episode downloaded.
    private(set) var episodeList: PlayerEpisodeListViewModel?
    /// Set by the Up Next card's Cancel button. Once true,
    /// `nextUpSecondsRemaining` stays `nil` for the rest of this item's playback
    /// even if a backward scrub re-enters the countdown window — cancelling the
    /// countdown rather than dismissing once.
    private(set) var isNextUpDismissed = false

    /// Whether `PlayerView` should close itself once the engine reports
    /// `.ended`, rather than leaving the last frame on screen. True whenever
    /// Up Next won't take over: nothing to play next, the countdown turned off,
    /// or the user cancelled it.
    ///
    /// Deliberately ignores `isPictureInPictureActive`, which suppresses the
    /// countdown only until PiP ends — `nextUpSecondsRemaining` recomputes to
    /// `0` then and advances, so closing here would pre-empt the next episode.
    var closesWhenPlaybackEnds: Bool {
        nextEpisode == nil || isNextUpDismissed || nextUpPreferenceStore.countdownSeconds == nil
    }

    /// Skippable time ranges, fetched fire-and-forget in `start()` alongside
    /// `nextEpisode`. Empty rather than `nil` both before that resolves and when
    /// there are none; nothing downstream distinguishes the two.
    private(set) var mediaSegments: [PlaybackSegment] = []

    /// Chapter markers driving the segmented scrubber, magnetic snap,
    /// current-chapter button and picker. Unlike `mediaSegments`, these ride
    /// along on the item DTO `start()` already fetches, so they are set
    /// synchronously with `item`. Offline sessions read them from the download's
    /// snapshot.
    ///
    /// Empty means no chapter UI at all, including Jellyfin's
    /// single-dummy-chapter case — a rule that lives in `MediaItem.chapters`.
    private(set) var chapters: [Chapter] = []

    /// The chapter the playhead is inside: the last starting at or before
    /// `currentTime`, `nil` with no chapters. Computed rather than cached, unlike
    /// `endCreditsSegment`: it is read only from view code already re-rendering
    /// on `currentTime`, and a `last(where:)` over a short list costs less than
    /// keeping a second value in sync.
    var currentChapter: Chapter? {
        chapters.chapter(at: currentTime)
    }

    let engine: PlaybackEngine
    /// The lip-sync offset for this title: the Audio panel's value, scope and
    /// Reset, and when a change reaches the engine (`AudioOffsetController`).
    let audioOffset: AudioOffsetController
    let itemID: String
    let startFromBeginning: Bool
    /// A Playlist's ordered, audio-filtered members; empty for every ordinary
    /// presentation. When non-empty it wins outright over the per-series lookup
    /// in `loadNextUpItem(for:images:)`: Jellyfin has no server-side "continue
    /// this playlist", and the whole list is already in memory.
    let playbackQueue: [MediaItem]
    /// The version the caller requested: the version prompt's answer, or a
    /// remembered preference for a Resume. `nil` lets `start()` fall back to the
    /// server's default.
    let requestedMediaSourceID: String?
    /// What a `dionysus://play` link asked of this session (#406), until the
    /// first load applies it; never written to track memory.
    @ObservationIgnored private var pendingLinkOverrides: PlaybackLinkOverrides?
    /// What the link's parts came to, said in one toast once the first load
    /// has finished, however it finished.
    @ObservationIgnored private var linkNotices: [String] = []
    /// The link asked for Playback Stats: both players open with it showing,
    /// and show its button for this session even where the setting hides it.
    let linkShowsStats: Bool
    #if DEBUG
    /// A DEBUG link's mode and bitrate (#406), kept for every load of this
    /// session (a retry too) but never the next title's, and never stored.
    @ObservationIgnored private let linkStreaming: PlaybackLinkOverrides?
    #endif

    /// The version `start()` actually played, resolved from `playbackInfo`:
    /// `requestedMediaSourceID` when it matched a source, else the server's
    /// default. Reported with every progress and stop call so the session
    /// reflects the real file rather than what was asked for.
    private(set) var activeMediaSourceID: String?

    /// The label of the version playing ("1080p", "Director's Cut"), for
    /// Playback Stats' Version row and for continuing in the same version on
    /// the next item (#289). `nil` unless the title has more than one version.
    ///
    /// Read from the item's own `mediaSources`, never `playbackInfo`'s: a
    /// `/PlaybackInfo` request naming a `MediaSourceId` answers with that one
    /// source, and `MediaVersion.versions(of:)` labels by comparing them all
    /// (an edition name is the difference between two filenames). Left `nil`
    /// offline for now.
    private(set) var activeVersionLabel: String?

    /// `nextEpisode`'s versions, once known: from its own `mediaSources`, or
    /// fetched when the listing it came from didn't carry them. `nil` until
    /// then, and if that fetch fails.
    private var nextItemVersions: (itemID: String, versions: [MediaVersion])?

    /// What the next item should play, worked out the way a continuing
    /// session should (`MediaVersionChoice.continuation`): its remembered pick,
    /// else the version labelled as the one playing now, else ask. `nil` until
    /// `nextEpisode` and its versions are known; the Apple TV's in-place
    /// advance reads it before moving on.
    ///
    /// Computed rather than stored, so it is right whichever of the next
    /// item's versions and this session's `activeVersionLabel` arrives last.
    var nextItemVersionChoice: MediaVersionChoice? {
        guard let nextEpisode, let nextItemVersions, nextItemVersions.itemID == nextEpisode.id else { return nil }
        return .continuation(
            versions: nextItemVersions.versions,
            preferredSourceID: versionPreferenceStore.preferredMediaSourceID(forItem: nextEpisode.id, userID: userID),
            previousLabel: activeVersionLabel
        )
    }

    /// The negotiated `PlaybackInfoResponse.playSessionId`, meaningful only in
    /// "Allow Transcoding" mode where the server allocates a session; `nil` in
    /// Direct Play Always. Reported with every start, progress and stop call so
    /// the server can track and kill the right transcode job.
    private(set) var activePlaySessionID: String?

    /// The resolved source's video stream — Jellyfin's server-side probe result,
    /// `videoRangeType` in particular — which `PlaybackStatsOverlay` shows
    /// alongside AetherEngine's own `sourceColorFormat`. Set once in `start()`.
    private(set) var sourceVideoStream: MediaStream?
    /// The resolved source's default audio stream, for the same reason
    /// `sourceVideoStream` exists: on the `nativeRemoteHLS` bypass route
    /// AetherEngine probes neither audio nor video, so
    /// `PlaybackStatsOverlay`'s "Source Channels" row would stay blank.
    ///
    /// Falls back to the first stream when none is marked default — rare, and
    /// this is a diagnostics display rather than the actual track selection.
    private(set) var sourceAudioStream: MediaStream?
    /// The server's version string, fetched lazily by `refreshServerVersion()`
    /// rather than in `start()`: diagnostics-only, and not worth a round trip at
    /// playback startup.
    private(set) var serverVersion: String?
    /// The live session the server tracks for this device, refreshed by
    /// `PlaybackStatsOverlay` while visible. `nil` until the first fetch.
    private(set) var streamingSession: SessionInfoDto?

    private let client: JellyfinAPIClient
    private let userID: String
    private let trackPreferenceStore: TrackPreferenceStore
    private let nextUpPreferenceStore: NextUpPreferenceStore
    private let streamPreferenceStore: StreamPreferenceStore
    private let spatialAudioStore: SpatialAudioStore
    /// The remembered version picks, read for the next item's
    /// `nextItemVersionChoice`.
    private let versionPreferenceStore: MediaVersionPreferenceStore
    /// The Spatial Audio settings this session was loaded with, read once at
    /// `start()` (a change applies from the next title). Nil where the
    /// engine never renders: a server transcode and offline.
    private var sessionSpatialAudio: SpatialAudioSettings?
    /// The rebuild an audio switch asked for, if one is running.
    private var spatialAudioCorrection: Task<Void, Never>?
    /// The player's Night Mode panels bind to it.
    let nightMode: NightModeController
    /// The black layer's opacity over the picture: Night Mode's Brightness.
    private(set) var videoDimOpacity: Double = 0
    /// How long the views take to reach `videoDimOpacity`: the schedule's
    /// fade, or nil (at once) for a change by hand and at a load. Set with
    /// the opacity, so each change carries its own.
    private(set) var videoDimFadeSeconds: Double?
    /// Whether Night Audio's compressor is shaping this session, as the
    /// engine reports it.
    private(set) var nightAudioState: NightAudioState = .off
    /// Held here because the controller holds its observers weakly.
    @ObservationIgnored private var nightModeObservation: NightModeObservation?
    /// The Night Audio the engine was last given, by a load or a change.
    @ObservationIgnored private var engineNightAudio = false
    /// Shown over the picture while the schedule's switch eases in; nil the
    /// rest of the time. Only an open player follows the controller, so it
    /// never shows elsewhere.
    private(set) var nightModeNotice: NightModeNotice?
    /// How long a scheduled switch takes to dim and to reach its volume
    /// (Benjamin, 2026-11-17). Settable so tests needn't wait it out.
    @ObservationIgnored var nightModeTransitionDuration: Duration = .seconds(2)
    /// How long the notice stays: the toast's own time, so it outlasts the
    /// fade it explains.
    @ObservationIgnored var nightModeNoticeDuration: Duration = ToastCenter.visibleDuration
    /// The running volume ramp; a newer change cancels it.
    @ObservationIgnored private var volumeRamp: Task<Void, Never>?
    @ObservationIgnored private var noticeDismissal: Task<Void, Never>?
    #if DOWNLOADS
    /// Set via the download-taking convenience `init`. When non-nil, `start()`,
    /// `stop()` and progress reporting route through the local-only offline
    /// paths rather than the network. `itemID` should still be
    /// `downloadedItem.itemID` — the same Jellyfin item, played from a local
    /// file — and `client`/`userID` remain valid to pass through.
    @ObservationIgnored private var downloadedItem: DownloadedItem?
    @ObservationIgnored private var downloadStore: DownloadStore?
    /// `true` for a session playing an offline download.
    /// `PlaybackStatsOverlay`'s Streaming section reads it to show "Download" as
    /// the play method and skip the network-only rows.
    var isOfflinePlayback: Bool { downloadedItem != nil }
    #else
    /// Always `false`: this platform has no downloads.
    var isOfflinePlayback: Bool { false }
    #endif
    /// The next download's own artwork for `NextUpOverlay` (#274): its thumb,
    /// else backdrop, else poster, as a local file. Set only by
    /// `startOffline`; `nil` on the live path and on tvOS, whose card loads
    /// `nextEpisode`'s remote image instead.
    private(set) var nextEpisodeImageFileURL: URL?
    /// Whether the Up Next card offers Delete & Play Next in Play Now's place
    /// (#274): an offline session with a next download cued. Streamed sessions
    /// never delete anything.
    var offersDeleteAndPlayNext: Bool { isOfflinePlayback && nextEpisode != nil }
    /// Set by `markFinishedByViewer()`: the offline progress write counts the
    /// episode watched whatever the playhead says.
    @ObservationIgnored private var isFinishedByViewer = false

    /// Delete & Play Next (#274) says the viewer is done with this episode,
    /// and its download is about to go. The card shows from the credits'
    /// start, which can come before the 90% `offlineWatchedThreshold`, and
    /// without this the deleted episode would sync "in progress" and sit in
    /// Continue Watching on every device. Call before `stop()`; offline only,
    /// since a streamed session's watched state is the server's call.
    func markFinishedByViewer() {
        isFinishedByViewer = true
    }
    private var progressReportTask: Task<Void, Never>?
    /// Resolved in `start()`/`startOffline()` once `activeMediaSourceID` is known.
    /// Existential rather than concrete, since `startOffline()` installs
    /// `OfflineTrickplayThumbnailProvider` and everything downstream needs only
    /// `thumbnail(atSeconds:)`.
    private var trickplayProvider: (any ScrubThumbnailProviding)?

    var audioTracks: [PlaybackTrack] { engine.audioTracks }
    var subtitleTracks: [PlaybackTrack] { engine.subtitleTracks }
    var videoFormatDescription: String? { engine.videoFormatDescription }
    /// The picture's coded size, which `SubtitleOverlayView` needs to work out
    /// where the picture actually is inside a full-bleed overlay.
    ///
    /// AetherEngine's own probe first, with Jellyfin's server-side one as the
    /// fallback — for exactly the reason `sourceVideoStream` above exists: on
    /// the `nativeRemoteHLS` bypass nothing local ever demuxes the source, so
    /// the engine reports no natural size for the whole session.
    ///
    /// `videoRect(in:)` treats a `nil` as "the picture fills the overlay",
    /// which was harmless while that route had no subtitles to place and badly
    /// wrong the moment it did: libass scaled the script to the whole screen
    /// instead of to the picture, and a transcode's dialogue came out roughly
    /// three times too large. Only the ASPECT of this is used downstream, and a
    /// Jellyfin transcode preserves it, so the source's own dimensions are the
    /// right answer even when the delivered video has been scaled down.
    var videoNaturalSize: CGSize? {
        if let size = engine.videoNaturalSize { return size }
        guard let width = sourceVideoStream?.width, let height = sourceVideoStream?.height,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    /// The engine's pixel aspect ratio, which goes with `videoNaturalSize`'s
    /// coded size. Its fallback, Jellyfin's coded dimensions, has no ratio
    /// beside it, so that path stays square-pixelled as it was.
    var videoPixelAspectRatio: Double {
        engine.videoNaturalSize == nil ? 1 : engine.videoPixelAspectRatio
    }
    /// A fresh snapshot per access, uncached: `PlaybackStatsOverlay` polls it on
    /// its own timer only while visible, so there is nothing to keep in sync.
    var stats: PlaybackStats {
        var stats = engine.stats
        stats.nightMode = PlaybackStatsReport.describeNightMode(nightMode.effect, nightAudioState: nightAudioState)
        return stats
    }

    /// The total `NextUpOverlay`'s ring computes a remaining fraction against,
    /// since an elapsing count has no notion of its starting point.
    ///
    /// Whichever total governs the countdown in effect:
    /// `endCreditsCountdownTotalSeconds` once this item has an end-credits
    /// segment, else the configured preference. Before
    /// `nextUpCountdownAnchorTime` has a value, falls back to the flat
    /// `endCreditsCountdownSeconds` cap — nothing shows the ring then anyway,
    /// `nextUpSecondsRemaining` being `nil` until there is an anchor.
    var nextUpTotalCountdownSeconds: Int? {
        guard endCreditsSegment != nil else { return nextUpPreferenceStore.countdownSeconds }
        guard let total = endCreditsCountdownTotalSeconds else { return Self.endCreditsCountdownSeconds }
        return Int(total.rounded())
    }

    /// Cap on the end-credits countdown, which replaces the configured
    /// preference entirely once such a segment exists (see
    /// `nextUpSecondsRemaining`). 5 s under `-UITestShortPlayerTimers`, for
    /// journeys that wait the countdown out.
    private static var endCreditsCountdownSeconds: Int {
        #if DEBUG
        if UITestConfiguration.shortensPlayerTimers { return 5 }
        #endif
        return 10
    }

    /// The last `.outro` segment chronologically. Jellyfin has no separate
    /// opening- versus closing-credits type, so an item with a mid-content
    /// credits roll and true end credits reports two; only the later one counts
    /// as the end credits. `nil` for most content, and before `mediaSegments`
    /// resolves.
    ///
    /// Cached by `loadMediaSegments(for:)` rather than recomputed per read:
    /// `updateNextUpCountdownAnchor()` reads it on every engine tick, ~10x a
    /// second for the whole session, plus once or twice more per render.
    /// `mediaSegments` is set once and never mutated, so there is exactly one
    /// moment this can change and no staleness risk.
    private var endCreditsSegment: PlaybackSegment?

    /// The playhead the end-credits countdown is timed from, distinct from
    /// `endCreditsSegment.startSeconds`: scrubbing past where a
    /// from-the-segment's-start countdown would have finished computed an
    /// already-negative `remaining` on landing, silently auto-advancing with no
    /// countdown UI shown.
    ///
    /// `updateNextUpCountdownAnchor()` sets this the moment `currentTime`
    /// re-enters the segment, from playback or a seek landing inside it, and
    /// `seek(to:)` clears it first, so any explicit jump re-anchors where it
    /// lands rather than reusing a stale anchor. `nil` outside the segment.
    private var nextUpCountdownAnchorTime: TimeInterval?

    /// `endCreditsCountdownSeconds`, capped to the duration remaining from the
    /// anchor, so a segment or scrub landing inside the final ten seconds reaches
    /// `0` at the asset's true end rather than implying a target past it. `nil`
    /// before there is an anchor.
    private var endCreditsCountdownTotalSeconds: Double? {
        guard let anchor = nextUpCountdownAnchorTime else { return nil }
        return max(0, min(Double(Self.endCreditsCountdownSeconds), duration - anchor))
    }

    /// Called from `onTimeUpdate` on every engine tick. A rising-edge detector:
    /// once set, the anchor is left alone as `currentTime` moves forward through
    /// the segment, letting a countdown complete, and re-derived only when
    /// `currentTime` re-enters from outside — which `seek(to:)` arranges after
    /// any explicit jump by clearing the anchor first.
    private func updateNextUpCountdownAnchor() {
        guard let endCreditsSegment, currentTime >= endCreditsSegment.startSeconds else {
            nextUpCountdownAnchorTime = nil
            return
        }
        if nextUpCountdownAnchorTime == nil {
            nextUpCountdownAnchorTime = currentTime
        }
    }

    /// Seconds remaining while the Up Next prompt should show; `nil` otherwise —
    /// no next episode, the feature off, dismissed this session, or outside the
    /// countdown window. Derived from `duration` and `currentTime` with no
    /// `Timer` of its own: `currentTime` already ticks ~10x a second and holds
    /// steady while paused, so this updates and freezes for free.
    ///
    /// Clamped to `0` rather than excluded once `remaining` reaches it.
    /// `currentTime` doesn't reliably stop at `duration` — the transport clock
    /// keeps advancing past the item's real end — so an earlier `remaining > 0`
    /// guard let this jump from `1` straight to `nil`, skipping the exact `0`
    /// that `PlayerView`'s auto-advance trigger fires on. Reaching
    /// `advanceToNextEpisode()` is itself what clears the prompt now.
    ///
    /// Suppressed while `isPictureInPictureActive`: auto-advancing in PiP tears
    /// down the engine and the `AVPictureInPictureController` it owns, closing
    /// the PiP window with no guarantee it returns — auto-PiP only re-triggers on
    /// a fresh foreground-to-background transition, so a next episode mounting
    /// while backgrounded plays invisibly. `PictureInPictureOverlay` already
    /// covers `NextUpOverlay` then, so this only makes the state match the
    /// screen; it recomputes the moment PiP ends.
    ///
    /// **End-credits override:** an `endCreditsSegment`'s start time replaces the
    /// duration-relative trigger entirely, leaving the `countdownSeconds`
    /// preference to govern only whether Up Next is enabled. The card appears as
    /// the segment starts and counts down `endCreditsCountdownTotalSeconds`,
    /// however that compares to the preference window — a later segment stays
    /// hidden until it starts, and an earlier one fires then. This is the
    /// intended behaviour in both directions, not whichever fires first.
    ///
    /// Timed from `nextUpCountdownAnchorTime` rather than the segment's start,
    /// for the scrub-landing bug that property documents.
    ///
    /// Truncates rather than rounds up, matching
    /// `PlayerControlsOverlay.formatTime`: a fractional `remaining` rarely lands
    /// on a whole second, so rounding up read one higher than the scrubber's own
    /// remaining-time label.
    var nextUpSecondsRemaining: Int? {
        guard nextEpisode != nil, !isNextUpDismissed, !isPictureInPictureActive,
              let countdownSeconds = nextUpPreferenceStore.countdownSeconds,
              duration > 0 else { return nil }

        if endCreditsSegment != nil {
            guard let anchor = nextUpCountdownAnchorTime, let total = endCreditsCountdownTotalSeconds else { return nil }
            let remaining = total - (currentTime - anchor)
            return max(0, Int(remaining))
        }

        let remaining = duration - currentTime
        guard remaining <= Double(countdownSeconds) else { return nil }
        return max(0, Int(remaining))
    }

    /// Segment ids `skipSegment(_:)` or `dismissSkipSegment(_:)` has already
    /// been called for — see those methods' doc comments. Sticks for the
    /// rest of this item's playback, same "once acted on, don't resurrect
    /// it" treatment `isNextUpDismissed` gives the Up Next card's Cancel
    /// button. Shared by both actions rather than a second set, since
    /// either one means the same thing to `currentSkipSegment`: don't show
    /// this segment's button again.
    private var skippedSegmentIDs: Set<String> = []

    /// True from `start()` until a time update reaches `startTarget`, where
    /// the load mounts playback (the resume point, or 0:00). Until then
    /// `currentTime` may still read 0:00, not the position about to play.
    private(set) var isAwaitingStart = true

    /// Where `isAwaitingStart` waits for, set just before `start()` plays;
    /// `nil` while the load is still under way. An explicit
    /// seek before it's reached moves it (`seek(to:)`).
    private var startTarget: TimeInterval?

    /// How far short of `startTarget` still counts as arrived: a seek lands
    /// on the keyframe or HLS segment at or before its target.
    static let startTargetTolerance: TimeInterval = 10

    /// Called just before `start()` plays, with where the load mounted
    /// playback (0 from the top).
    private func awaitStart(at target: TimeInterval) {
        startTarget = target
        settleStartIfReached()
    }

    private func settleStartIfReached() {
        guard isAwaitingStart, let startTarget, currentTime >= startTarget - Self.startTargetTolerance else { return }
        isAwaitingStart = false
        self.startTarget = nil
    }

    /// The segment (any kind) containing `currentTime` right now, if any —
    /// drives `SkipSegmentOverlay`'s plain "Skip Intro"/"Skip Recap"/etc.
    /// button. Suppressed for the item's end-credits segment specifically
    /// whenever `nextUpSecondsRemaining` is covering that window instead
    /// (`PlayerView` mounts both overlays in the same bottom-trailing slot,
    /// and only one should ever be showing there); suppressed entirely
    /// during PiP — same reasoning as `nextUpSecondsRemaining`'s own guard,
    /// nothing should be interactive over `PictureInPictureOverlay`'s
    /// placeholder; and suppressed for any segment already in
    /// `skippedSegmentIDs` — the button needs to disappear the instant it's
    /// tapped, not once `currentTime` actually catches up to the seek
    /// target, which can lag behind by a buffering spell's worth of time.
    ///
    /// Nothing is offered until the session's start has landed
    /// (`isAwaitingStart`): a resume reads 0:00 through its load and seek,
    /// which put an intro starting at 0:00 under a press meant for something
    /// else (Benjamin, 2026-10-30).
    var currentSkipSegment: PlaybackSegment? {
        guard !isAwaitingStart, !isPictureInPictureActive,
              let segment = mediaSegments.first(where: { $0.startSeconds <= currentTime && currentTime < $0.endSeconds }),
              !skippedSegmentIDs.contains(segment.id)
        else { return nil }
        if segment.id == endCreditsSegment?.id, nextUpSecondsRemaining != nil {
            return nil
        }
        return segment
    }

    init(
        client: JellyfinAPIClient, userID: String, itemID: String, engine: PlaybackEngine,
        startFromBeginning: Bool = false, mediaSourceID: String? = nil,
        trackPreferenceStore: TrackPreferenceStore = TrackPreferenceStore(),
        nextUpPreferenceStore: NextUpPreferenceStore = NextUpPreferenceStore(),
        streamPreferenceStore: StreamPreferenceStore = StreamPreferenceStore(),
        audioOffsetStore: AudioOffsetStore = AudioOffsetStore(),
        spatialAudioStore: SpatialAudioStore = SpatialAudioStore(),
        versionPreferenceStore: MediaVersionPreferenceStore = MediaVersionPreferenceStore(),
        nightMode: NightModeController = .shared,
        playbackQueue: [MediaItem] = [],
        linkOverrides: PlaybackLinkOverrides? = nil,
        trailerTitle: String? = nil
    ) {
        self.trailerTitle = trailerTitle
        self.client = client
        self.nightMode = nightMode
        self.spatialAudioStore = spatialAudioStore
        self.versionPreferenceStore = versionPreferenceStore
        self.userID = userID
        self.itemID = itemID
        self.engine = engine
        self.startFromBeginning = startFromBeginning
        self.requestedMediaSourceID = mediaSourceID
        self.trackPreferenceStore = trackPreferenceStore
        self.nextUpPreferenceStore = nextUpPreferenceStore
        self.streamPreferenceStore = streamPreferenceStore
        self.playbackQueue = playbackQueue
        self.pendingLinkOverrides = linkOverrides
        self.linkNotices = linkOverrides?.notices ?? []
        self.linkShowsStats = linkOverrides?.showsStats ?? false
        #if DEBUG
        self.linkStreaming = linkOverrides?.overridesStreaming == true ? linkOverrides : nil
        #endif
        self.audioOffset = AudioOffsetController(itemID: itemID, store: audioOffsetStore) { [weak engine] milliseconds in
            engine?.setAudioOffset(AudioOffset.seconds(milliseconds))
        }

        engine.onStateChange = { [weak self] state in
            guard let self else { return }
            self.state = state
            // `PlayerView`'s error overlay reads `errorMessage`, so a terminal
            // engine failure must set it here as well as in `start()`'s catch.
            // Otherwise the video freezes on its last frame with no spinner and
            // no message, `.failed` being visible only in the stats overlay.
            if case .failed(let failure) = state {
                self.progressReportTask?.cancel()
                self.errorMessage = failure.message
                self.failureCategory = failure.category
            }
        }
        engine.onTimeUpdate = { [weak self] time, duration in
            guard let self else { return }
            self.currentTime = time
            self.duration = duration
            self.settleStartIfReached()
            self.updateNextUpCountdownAnchor()
            // Item time on a transcode, the axis `assSeekHold` counts playback on.
            if self.assSeekHold != nil {
                self.assSeekHold?.observeItemTime(time)
                self.applyASSRenderTime()
            }
        }
        engine.onSubtitleCuesChange = { [weak self] cues in self?.subtitleCues = cues }
        engine.onSourceTimeUpdate = { [weak self] sourceTime in
            guard let self else { return }
            self.sourceTime = sourceTime
            self.applyASSRenderTime()
        }
        engine.onSourceTimeFollowsPictureChange = { [weak self] follows in
            guard let self else { return }
            self.sourceTimeFollowsPicture = follows
            guard self.assSeekHold != nil else { return }
            self.assSeekHold?.observeFollowsPicture(follows)
            self.applyASSRenderTime()
        }
        engine.onPictureInPicturePossibleChange = { [weak self] possible in self?.isPictureInPicturePossible = possible }
        engine.onPictureInPictureActiveChange = { [weak self] active in self?.isPictureInPictureActive = active }
        engine.onSubtitleTrackChange = { [weak self] id in self?.handleSubtitleTrackChange(id) }
        // The engine's own fonts land after the first frame (AE#1129), usually
        // after the script: re-render in them, as fetched fonts do. An empty
        // list is a reload in place re-reading them, so the faces loaded stay.
        engine.onFontAttachmentsChange = { [weak self] in
            guard let self, !self.engine.fontAttachments.isEmpty else { return }
            self.applyPendingASSScript()
        }
        engine.onAudioOffsetAvailabilityChange = { [weak self] available in self?.audioOffset.isAvailable = available }
        audioOffset.isAvailable = engine.isAudioOffsetAvailable
        engine.onNightAudioStateChange = { [weak self] state in self?.nightAudioState = state }
        followNightMode()
        // The render session is a plain object, so it pokes the view model to
        // re-run the overlay's body.
        assRenderSession.onFrameChange = { [weak self] in self?.assFrameGeneration &+= 1 }
    }

    #if DOWNLOADS
    /// The offline entry point: the same session, played from a download.
    /// Non-nil `downloadedItem` routes it through the offline playback path.
    convenience init(
        client: JellyfinAPIClient, userID: String, itemID: String, engine: PlaybackEngine,
        startFromBeginning: Bool = false, mediaSourceID: String? = nil,
        trackPreferenceStore: TrackPreferenceStore = TrackPreferenceStore(),
        nextUpPreferenceStore: NextUpPreferenceStore = NextUpPreferenceStore(),
        streamPreferenceStore: StreamPreferenceStore = StreamPreferenceStore(),
        audioOffsetStore: AudioOffsetStore = AudioOffsetStore(),
        spatialAudioStore: SpatialAudioStore = SpatialAudioStore(),
        downloadedItem: DownloadedItem?,
        downloadStore: DownloadStore?,
        nightMode: NightModeController = .shared,
        playbackQueue: [MediaItem] = [],
        linkOverrides: PlaybackLinkOverrides? = nil,
        trailerTitle: String? = nil
    ) {
        self.init(
            client: client, userID: userID, itemID: itemID, engine: engine,
            startFromBeginning: startFromBeginning, mediaSourceID: mediaSourceID,
            trackPreferenceStore: trackPreferenceStore,
            nextUpPreferenceStore: nextUpPreferenceStore,
            streamPreferenceStore: streamPreferenceStore,
            audioOffsetStore: audioOffsetStore,
            spatialAudioStore: spatialAudioStore,
            nightMode: nightMode,
            playbackQueue: playbackQueue,
            linkOverrides: linkOverrides,
            trailerTitle: trailerTitle
        )
        self.downloadedItem = downloadedItem
        self.downloadStore = downloadStore
    }
    #endif

    /// How this load negotiates with the server: the Streaming settings, or
    /// in a DEBUG build a link's `mode`/`bitrate` (#406), said once if the
    /// link's bitrate can't apply.
    private func streamingForThisSession() -> (mode: StreamDecisionMode, maxBitrate: Int?) {
        let storedMode = streamPreferenceStore.decisionMode
        let storedMaxBitrate = streamPreferenceStore.streamingMaxBitrate.bitsPerSecond
        #if DEBUG
        if let linkStreaming {
            let streaming = linkStreaming.streaming(storedMode: storedMode, storedMaxBitrate: storedMaxBitrate)
            if let notice = streaming.notice, pendingLinkOverrides != nil { linkNotices.append(notice) }
            return (streaming.mode, streaming.maxBitrate)
        }
        #endif
        return (storedMode, storedMaxBitrate)
    }

    /// - Parameter resumeSeconds: Seeks here after loading instead of consulting
    ///   the server's possibly-stale `resumePositionSeconds`. Used to resume in
    ///   place after a connectivity-loss retry, where the caller knows exactly
    ///   where playback stopped.
    func start(resumeSeconds: TimeInterval? = nil) async {
        errorMessage = nil
        failureCategory = nil
        cancelSpatialAudioCorrection()
        if nightModeObservation == nil { followNightMode() }
        isAwaitingStart = true
        startTarget = nil
        defer { postLinkNotices() }
        #if DOWNLOADS
        if let downloadedItem {
            await startOffline(downloadedItem, resumeSeconds: resumeSeconds)
            return
        }
        #endif
        do {
            let images = await client.makeImageURLBuilder()
            // The one caller of `item(userID:itemID:)` needing `Trickplay`, for
            // `trickplayProvider` below.
            let dto = try await client.item(userID: userID, itemID: itemID, fields: JellyfinAPIClient.detailFieldsWithTrickplay)
            // AUDIO SUPPRESSION: `/Items/{itemId}` has no server-side type
            // filter, so stop here before handing an audio stream to an engine
            // built for video, should a request bypass the detail screen. Route
            // to an audio-capable engine once one exists.
            guard !dto.isAudioContent else {
                errorMessage = String(localized: "Audio and music playback aren't supported.")
                return
            }
            let mediaItem = MediaItem(dto: dto, images: images)
            item = mediaItem
            // Straight off the DTO just fetched; no separate request.
            chapters = mediaItem.chapters
            // Title and subtitle land immediately so the lock screen has
            // something; artwork trails in via `loadNowPlayingArtwork(for:)`
            // rather than blocking this.
            let text = nowPlayingText(for: mediaItem)
            engine.setNowPlayingInfo(title: text.title, subtitle: text.subtitle, artwork: nil)
            loadNowPlayingArtwork(for: mediaItem)
            loadNextUpItem(for: mediaItem, images: images)
            loadEpisodeList(for: mediaItem, images: images)
            loadMediaSegments(for: mediaItem)

            // A `DeviceProfile` is built only in "Allow Transcoding" mode; `nil`
            // leaves Direct Play Always sending a non-negotiated request.
            let deviceProfile: DeviceProfile?
            let maxStreamingBitrate: Int?
            let streaming = streamingForThisSession()
            if streaming.mode == .allowTranscoding {
                maxStreamingBitrate = streaming.maxBitrate
                deviceProfile = DeviceProfileBuilder.build(maxStreamingBitrate: maxStreamingBitrate)
            } else {
                deviceProfile = nil
                maxStreamingBitrate = nil
            }
            let playbackInfo = try await client.playbackInfo(
                itemID: itemID, userID: userID, mediaSourceID: requestedMediaSourceID,
                deviceProfile: deviceProfile, maxStreamingBitrate: maxStreamingBitrate
            )
            // The requested id may match nothing — a stale preference for a
            // removed version — so fall back to the server's default.
            let source = requestedMediaSourceID.flatMap { id in playbackInfo.mediaSources?.first { $0.id == id } }
                ?? playbackInfo.mediaSources?.first
            if let linked = pendingLinkOverrides?.mediaSourceID, source?.id != linked {
                linkNotices.append(String(localized: "This title has no such version, so the usual one is playing."))
            }
            activeMediaSourceID = source?.id
            activeVersionLabel = mediaItem.mediaVersions.first { $0.id == source?.id }?.label
            activePlaySessionID = playbackInfo.playSessionId
            sourceVideoStream = source?.mediaStreams?.first { $0.type == "Video" }
            let audioStreams = source?.mediaStreams?.filter { $0.type == "Audio" } ?? []
            sourceAudioStream = audioStreams.first { $0.isDefault == true } ?? audioStreams.first
            if let mediaSourceID = activeMediaSourceID,
               let info = TrickplayMath.bestInfo(from: mediaItem.dto.trickplay, mediaSourceID: mediaSourceID) {
                trickplayProvider = TrickplayThumbnailProvider(itemID: itemID, info: info, imageURLBuilder: images)
            }

            // `transcodingUrl`'s presence is the server's direct-play-versus-
            // transcode verdict, and it is populated only in "Allow Transcoding"
            // mode. Absent — always, in Direct Play Always — this falls back to
            // the `streamURL` builder.
            let url: URL
            let isRemoteHLS: Bool
            if let transcodingPath = source?.transcodingUrl,
               let transcodingURL = await client.resolveTranscodingURL(transcodingPath) {
                url = transcodingURL
                isRemoteHLS = true
            } else {
                guard let directURL = await client.streamURL(itemID: itemID, mediaSourceID: source?.id, container: source?.container) else {
                    errorMessage = String(localized: "Couldn't build a playback URL for this item.")
                    return
                }
                url = directURL
                isRemoteHLS = false
            }

            var externalSubtitles: [ExternalSubtitleSource] = []
            let sidecarStreams = Self.externalSubtitleStreams(
                from: source?.mediaStreams ?? [], isRemoteHLS: isRemoteHLS
            )
            if let source, let mediaSourceID = source.id {
                externalSubtitles = await Self.externalSubtitleSources(
                    itemID: itemID, mediaSourceID: mediaSourceID, streams: sidecarStreams, client: client
                )
            }
            // Kept in the order they were registered, so a track selected later
            // can be mapped back to the stream it was built from.
            self.externalSubtitleStreams = sidecarStreams
            self.mediaStreams = source?.mediaStreams ?? []
            self.mediaAttachments = source?.mediaAttachments ?? []
            // `start()` runs again on a retry and on a resume-in-place (see
            // `PlayerView`), so any cached font fetch belongs to the previous
            // attempt. Clearing it matters most for the retry: whatever made
            // playback fail plausibly failed the attachment fetch too, and
            // keeping that empty result would leave the recovered session
            // permanently unstyled.
            self.assFontTask = nil
            self.fetchedASSFonts = []
            let atmosAudioTrackIndices = Self.atmosAudioTrackIndices(from: source?.mediaStreams ?? [])
            // AetherEngine renders object audio for the whole session in one
            // layout, so the track that will play is predicted first and the
            // rendering corrected once it's known (below).
            sessionSpatialAudio = isRemoteHLS ? nil : spatialAudioStore.settings
            let spatialAudio = sessionSpatialAudio.map { settings in
                SpatialAudioRules.rendering(
                    for: SpatialAudioRules.predictedAudioStream(
                        in: mediaStreams,
                        rememberedTrackID: trackPreferenceStore.selection(forItem: itemID, userID: userID)?.audioTrack
                            .flatMap { Self.audioStream(forEngineTrackID: $0.id, in: mediaStreams) }?.index,
                        settings: settings
                    ),
                    settings: settings
                )
            } ?? .off
            // Night Audio shapes the rendered bed, so Atmos keeps its heights
            // under it (AetherEngine 7.82.0).
            let nightAudio = prepareNightModeForLoad()

            let linkStart = resolveLinkStart(chapters: mediaItem.chapters, runTimeTicks: dto.runTimeTicks)
            // An explicit `resumeSeconds` wins over the server's last-known
            // position and ignores `startFromBeginning`: this recovers an
            // already-started session rather than honouring a play-from-the-top
            // request.
            var startTime: TimeInterval = 0
            if let resumeSeconds, resumeSeconds > 0 {
                startTime = resumeSeconds
            } else if let linkStart {
                startTime = linkStart
            } else if !startFromBeginning, let resumeSeconds = mediaItem.resumePositionSeconds, resumeSeconds > 0 {
                startTime = resumeSeconds
            }

            isRemoteHLSSession = isRemoteHLS
            // Mounted at the start time, exactly: a late landing would skip
            // what the viewer hasn't seen (#567).
            try await engine.load(
                url: url, externalSubtitles: externalSubtitles, knownAtmosAudioTrackIndices: atmosAudioTrackIndices,
                isRemoteHLS: isRemoteHLS, audioOffset: audioOffset.loadSeconds,
                spatialAudio: spatialAudio, nightAudio: nightAudio,
                startPosition: startTime > 0 ? startTime : nil
            )
            let restoredAudioTrackID = pendingLinkOverrides?.choosesTracks == true
                ? applyLinkTrackSelection() : applyStoredTrackSelection()
            pendingLinkOverrides = nil
            // A rebuild keeps the position the load mounted at.
            await correctSpatialAudio(
                forEngineTrackID: restoredAudioTrackID ?? engine.audioTracks.first(where: \.isSelected)?.id
            )
            // Closed during the load: `stop()` has already
            // run and skipped its report (nothing had started), so playing or
            // reporting a start now would leave a session open behind it.
            try Task.checkCancellation()
            awaitStart(at: startTime)
            engine.play()

            hasReportedPlaybackStart = true
            try? await client.reportPlaybackStart(itemID: itemID, mediaSourceID: activeMediaSourceID, playSessionID: activePlaySessionID)
            startProgressReporting()
        } catch is CancellationError {
            // A superseded load — rapid next-episode navigation, or backing out
            // mid-load — not a playback failure.
        } catch let loadFailure as PlaybackLoadFailure {
            // `state` must reach `.failed` here, not just `errorMessage`:
            // `AetherPlaybackEngine.load(...)` suppresses the matching `.error`
            // phase it would otherwise bridge through `onStateChange`, the only
            // other place `state` becomes `.failed`. Without this it stays stuck
            // wherever the load left it, rendering
            // `PlayerControlsOverlay`'s buffering spinner over the error overlay.
            state = .failed(loadFailure.failure)
            errorMessage = loadFailure.failure.message
            failureCategory = loadFailure.failure.category
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? String(localized: "Playback failed to start.")
            failureCategory = .transient
        }
    }

    #if DOWNLOADS
    /// `start()`'s offline counterpart. Builds a `file://` URL and local
    /// `ExternalSubtitleSource`s from `DownloadFileStore`, and skips every
    /// network call `start()` makes — item fetch, `playbackInfo`,
    /// `reportPlaybackStart`, next-episode lookup — in favour of the download's
    /// stored snapshot. `nextEpisode` comes from the downloads instead
    /// (`DownloadedNextEpisode`, #274): the immediate next episode, only when
    /// it's downloaded. Progress and stop route to `writeOfflineProgress(_:)`.
    ///
    /// `item` is still populated, with a synthetic `MediaItem` built from an
    /// otherwise-empty `BaseItemDto` carrying the stored title and episode info,
    /// so `PlayerControlsOverlay`'s title row works unmodified. With no
    /// `imageTags` its image URLs all resolve to `nil`, which is why the logo
    /// comes from `offlineLogoURL` — a downloaded local file. Without that,
    /// `titleRow` fell back to title text for every download, including ones with
    /// a cached logo on disk.
    private func startOffline(_ downloadedItem: DownloadedItem, resumeSeconds: TimeInterval?) async {
        #if DEBUG
        if pendingLinkOverrides?.overridesStreaming == true {
            linkNotices.append(PlaybackLinkOverrides.downloadIgnoresStreamingNotice)
        }
        #endif
        let mediaItem = Self.offlineMediaItem(for: downloadedItem)
        item = mediaItem
        if let downloadStore,
           let next = DownloadedNextEpisode.find(after: downloadedItem, among: downloadStore.allItems()) {
            nextEpisode = Self.offlineMediaItem(for: next)
            nextEpisodeImageFileURL = (next.thumbImagePath ?? next.backdropImagePath ?? next.posterImagePath)
                .map(DownloadFileStore.url(forRelativePath:))
        }
        if let downloadStore,
           PlayerEpisodeListViewModel.offers(item: mediaItem, trailerTitle: trailerTitle, playbackQueue: playbackQueue) {
            let list = PlayerEpisodeListViewModel(offline: downloadedItem, among: downloadStore.allItems())
            episodeList = list.hasOtherEpisodes ? list : nil
        }
        // The same `logoImagePath` to file-URL resolution
        // `DownloadedAssetDetailView` uses; `nil` when this download has no logo.
        offlineLogoURL = downloadedItem.logoImagePath.map(DownloadFileStore.url(forRelativePath:))
        let text = nowPlayingText(for: mediaItem)
        engine.setNowPlayingInfo(title: text.title, subtitle: text.subtitle, artwork: nil)

        activeMediaSourceID = downloadedItem.mediaSourceID
        mediaSegments = PlaybackSegment.merged(downloadedItem.segments.map(PlaybackSegment.init(downloaded:)))
        endCreditsSegment = mediaSegments.filter { $0.kind == .outro }.max { $0.startSeconds < $1.startSeconds }
        // Empty for a download predating chapter support, or an item with no
        // chapters — the same no-chapter-UI outcome either way.
        chapters = downloadedItem.chapters.map(Chapter.init(downloaded:))
        // `nil`, so no scrub thumbnails, when this download predates trickplay
        // support or its best-effort fetch came up empty.
        if let trickplayInfo = downloadedItem.trickplayInfo {
            trickplayProvider = OfflineTrickplayThumbnailProvider(itemID: downloadedItem.itemID, info: trickplayInfo)
        }

        let videoURL = DownloadFileStore.url(forRelativePath: downloadedItem.videoFilePath)
        let externalSubtitles = downloadedItem.subtitleFiles.map { file in
            ExternalSubtitleSource(
                url: DownloadFileStore.url(forRelativePath: file.relativePath),
                name: file.displayTitle,
                language: file.language,
                isForced: file.isForced,
                isHearingImpaired: file.isHearingImpaired,
                isDefault: file.isDefault
            )
        }

        do {
            isRemoteHLSSession = false
            // Downloads are always transcoded to HEVC/MP4: nothing to render.
            sessionSpatialAudio = nil
            let linkStart = resolveLinkStart(
                chapters: chapters, runTimeTicks: downloadedItem.runtimeTicks
            )
            var startTime: TimeInterval = 0
            if let resumeSeconds, resumeSeconds > 0 {
                startTime = resumeSeconds
            } else if let linkStart {
                startTime = linkStart
            } else if !startFromBeginning, downloadedItem.resumePositionTicks > 0 {
                startTime = Double(downloadedItem.resumePositionTicks) / 10_000_000
            }
            try await engine.load(
                url: videoURL, externalSubtitles: externalSubtitles, knownAtmosAudioTrackIndices: [],
                isRemoteHLS: false, audioOffset: audioOffset.loadSeconds, spatialAudio: .off,
                nightAudio: prepareNightModeForLoad(), startPosition: startTime > 0 ? startTime : nil
            )
            if pendingLinkOverrides?.choosesTracks == true { applyLinkTrackSelection() } else { applyStoredTrackSelection() }
            pendingLinkOverrides = nil
            awaitStart(at: startTime)
            engine.play()
            startOfflineProgressReporting(downloadedItem)
        } catch is CancellationError {
            // A superseded load, not a playback failure; see `start()`.
        } catch let loadFailure as PlaybackLoadFailure {
            // `state` must reach `.failed` here too; see `start()`'s catch.
            state = .failed(loadFailure.failure)
            errorMessage = loadFailure.failure.message
            failureCategory = loadFailure.failure.category
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? String(localized: "Playback failed to start.")
            failureCategory = .transient
        }
    }

    /// A download as a `MediaItem`, from an otherwise-empty `BaseItemDto`
    /// carrying its stored title and episode info: for `item` and, offline,
    /// `nextEpisode`. Any placeholder base URL works: with no `imageTags`,
    /// nothing its builder can build is ever requested.
    private static func offlineMediaItem(for downloadedItem: DownloadedItem) -> MediaItem {
        let dto = BaseItemDto(
            id: downloadedItem.itemID,
            name: downloadedItem.title,
            type: downloadedItem.kind == .episode ? .episode : .movie,
            runTimeTicks: downloadedItem.runtimeTicks,
            seriesId: downloadedItem.seriesID,
            seriesName: downloadedItem.seriesTitle,
            indexNumber: downloadedItem.episodeNumber,
            parentIndexNumber: downloadedItem.seasonNumber
        )
        return MediaItem(dto: dto, images: ImageURLBuilder(baseURL: URL(string: "https://offline.invalid")!))
    }

    /// Fraction played at which offline playback counts an item watched. There is
    /// no server to defer that judgement to, so this stands in at Jellyfin's own
    /// common default threshold.
    private static let offlineWatchedThreshold = 0.9

    private func startOfflineProgressReporting(_ downloadedItem: DownloadedItem) {
        progressReportTask?.cancel()
        progressReportTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self else { return }
                self.writeOfflineProgress(downloadedItem)
            }
        }
    }

    /// Writes resume and watched state onto the `DownloadedItem` row and marks it
    /// `pendingSync`: the offline counterpart to the `reportPlayback*` calls,
    /// which this path must never need. `DownloadSyncManager` pushes it to the
    /// server once reconnected.
    ///
    /// `currentTime`/`duration` default to this view model's live properties,
    /// which is what the periodic call site wants. `stop()` passes pre-captured
    /// values instead, for the reason its own comment gives.
    private func writeOfflineProgress(_ downloadedItem: DownloadedItem, currentTime: TimeInterval? = nil, duration: TimeInterval? = nil) {
        let currentTime = currentTime ?? self.currentTime
        let duration = duration ?? self.duration
        guard duration > 0 else { return }
        let fraction = min(1, max(0, currentTime / duration))
        if fraction >= Self.offlineWatchedThreshold || isFinishedByViewer {
            downloadedItem.isPlayed = true
            downloadedItem.resumePositionTicks = 0
            downloadedItem.playedPercentage = 100
        } else {
            downloadedItem.resumePositionTicks = Int64(currentTime * 10_000_000)
            downloadedItem.playedPercentage = fraction * 100
        }
        // Captured here, while it is happening and possibly fully offline, rather
        // than left for the server to infer when `DownloadSyncManager` reaches it
        // days later.
        downloadedItem.lastPlayedAt = Date()
        downloadedItem.pendingSync = true
        downloadStore?.save()
    }
    #endif

    /// Fire-and-forget: fetches the poster and re-stages Now Playing with it.
    /// Title and subtitle already went in synchronously in `start()`, so this only
    /// adds artwork. A failed fetch leaves Now Playing without it, and nothing
    /// here can fail `start()`.
    private func loadNowPlayingArtwork(for item: MediaItem) {
        guard let artworkURL = item.primaryImageURL else { return }
        Task { [weak self] in
            guard let image = try? await RemoteImageLoader.shared.image(for: artworkURL) else { return }
            guard let self else { return }
            let text = self.nowPlayingText(for: item)
            self.engine.setNowPlayingInfo(title: text.title, subtitle: text.subtitle, artwork: image)
        }
    }

    /// Now Playing's lines; a trailer gets its own title and no year or runtime.
    private func nowPlayingText(for item: MediaItem) -> (title: String, subtitle: String?) {
        trailerTitle.map { ($0, nil) } ?? (item.railTitle, item.railSubtitle)
    }

    /// Resolves `nextEpisode` for the Up Next prompt, in the two modes that
    /// property documents.
    ///
    /// Queue mode resolves synchronously — the ordered array is already in memory
    /// — with no failure beyond not-found, leaving `nextEpisode` as it was, or
    /// already-last, leaving it `nil`. It wins outright over episode mode, even
    /// for an episode reached via a playlist: the playlist's explicit order is the
    /// point, and it shouldn't fall back to that episode's series position.
    ///
    /// Episode mode is fire-and-forget via `JellyfinAPIClient.nextEpisode(...)`,
    /// which can answer this where `nextUp(...)` can't. A no-op for non-episode
    /// content or an episode DTO missing `seriesId`/`seasonId`; a failed fetch
    /// leaves `nextEpisode` `nil`.
    private func loadNextUpItem(for item: MediaItem, images: ImageURLBuilder) {
        guard trailerTitle == nil else { return }
        if !playbackQueue.isEmpty {
            guard let index = playbackQueue.firstIndex(where: { $0.id == item.id }),
                  index + 1 < playbackQueue.count else { return }
            nextEpisode = playbackQueue[index + 1]
            loadNextItemVersions(for: playbackQueue[index + 1])
            return
        }

        guard item.kind == .episode, let seriesID = item.dto.seriesId, let seasonID = item.dto.seasonId else { return }
        let userID = self.userID
        Task { [weak self] in
            guard let dto = try? await self?.client.nextEpisode(
                currentEpisodeID: item.id, seriesID: seriesID, seasonID: seasonID, userID: userID
            ) else { return }
            let next = MediaItem(dto: dto, images: images)
            self?.nextEpisode = next
            self?.loadNextItemVersions(for: next)
        }
    }

    /// Fire-and-forget, like `loadNextUpItem(for:images:)`: a failed fetch
    /// shows in the list, which offers Retry.
    private func loadEpisodeList(for item: MediaItem, images: ImageURLBuilder) {
        guard PlayerEpisodeListViewModel.offers(item: item, trailerTitle: trailerTitle, playbackQueue: playbackQueue),
              let seriesID = item.dto.seriesId else { return }
        let list = PlayerEpisodeListViewModel(
            client: client, userID: userID, seriesID: seriesID, currentEpisodeID: item.id, images: images
        )
        episodeList = list
        Task { await list.load() }
    }

    /// Fills `nextItemVersions` for `nextItemVersionChoice`. A season's
    /// episode listing and a playlist's members come without `MediaSources`
    /// (`defaultFields`), so those are fetched, the field alone; a failed
    /// fetch leaves the choice `nil`, and each platform then decides afresh
    /// (`MediaVersionResolver.continuation`, iOS's page and the Apple TV's
    /// `decideNextVersion`), never playing the server's default unasked.
    private func loadNextItemVersions(for next: MediaItem) {
        if let sources = next.dto.mediaSources {
            nextItemVersions = (next.id, MediaVersion.versions(of: sources))
            return
        }
        let userID = self.userID
        Task { [weak self] in
            guard let dto = try? await self?.client.item(userID: userID, itemID: next.id, fields: "MediaSources") else { return }
            self?.nextItemVersions = (next.id, MediaVersion.versions(of: dto.mediaSources ?? []))
        }
    }

    /// The Up Next prompt's Cancel button; `isNextUpDismissed` covers why this
    /// sticks for the rest of the item rather than hiding the card once.
    func dismissNextUp() {
        isNextUpDismissed = true
    }

    /// Fire-and-forget, like `loadNextUpItem(for:images:)`'s episode mode, but
    /// not episode-only: movies get Skip Intro too. A failed fetch, including an
    /// older server without the Media Segments feature, leaves `mediaSegments`
    /// empty — a bonus rather than a requirement, like external subtitles.
    ///
    /// Also derives `endCreditsSegment` here, which that property explains.
    private func loadMediaSegments(for item: MediaItem) {
        Task { [weak self] in
            guard let dtos = try? await self?.client.mediaSegments(itemID: item.id) else { return }
            let segments = PlaybackSegment.merged(dtos.compactMap(PlaybackSegment.init(dto:)))
            self?.mediaSegments = segments
            self?.endCreditsSegment = segments.filter { $0.kind == .outro }.max { $0.startSeconds < $1.startSeconds }
        }
    }

    /// `SkipSegmentOverlay`'s button: records the segment as skipped, which hides
    /// the button at once through `currentSkipSegment` rather than waiting for
    /// the seek to land, then jumps to the segment's end via `seek(to:)`.
    func skipSegment(_ segment: PlaybackSegment) {
        skippedSegmentIDs.insert(segment.id)
        seek(to: segment.endSeconds, exact: true)
    }

    /// `SkipSegmentOverlay`'s swipe-to-dismiss and its VoiceOver close button.
    /// Records the segment as `skipSegment(_:)` does, so the button stays gone
    /// for this segment's window, but does not seek: dismissing means stop
    /// offering to skip, not skip anyway.
    func dismissSkipSegment(_ segment: PlaybackSegment) {
        skippedSegmentIDs.insert(segment.id)
    }

    /// Maps a resolved source's external subtitle streams into
    // MARK: - Authored ASS styling

    private static let assLog = Logger(subsystem: "com.dionysus.player", category: "ass-subtitles")

    /// Resolve a newly selected subtitle track to a complete ASS script, or tear
    /// the libass renderer down when the selection isn't an authored-ASS track.
    ///
    /// Only ASS/SSA goes to libass. Everything else — SubRip, WebVTT, teletext,
    /// bitmap — keeps rendering through `SubtitleOverlayView`'s own path on
    /// AetherEngine's cues, unchanged.
    private func handleSubtitleTrackChange(_ id: Int?) {
        guard let id else {
            assScriptTask?.cancel()
            fetchingASSTrackID = nil
            clearStyledASS()
            return
        }
        // Already serving, or already fetching, this track — the engine re-emits
        // the selection on its own reloads and on every track-list republish.
        guard id != loadedASSTrackID, id != fetchingASSTrackID else { return }

        // The track list is republished separately from the selected index, so a
        // selection can briefly name a track that isn't in the list yet. That is
        // not "the selection isn't ASS" — leaving the current state alone lets
        // the next emission resolve it.
        guard let track = engine.subtitleTracks.first(where: { $0.id == id }) else { return }

        Self.assLog.debug("subtitle track -> \(id) codec=\(track.codec ?? "nil") external=\(track.isExternal)")
        assScriptTask?.cancel()
        // Drop the outgoing renderer before anything else, including when the
        // new track is itself ASS. Jellyfin extracts an embedded track on
        // demand and the first request for a large file can take over a minute,
        // so without this the PREVIOUS track's styled lines would stay on
        // screen for the whole fetch — wrong subtitles, not merely unstyled
        // ones. Cleared, `SubtitleOverlayView` falls back to its own path on
        // AetherEngine's cues, which are already flowing for the newly selected
        // track, and upgrades to styled when the script lands.
        clearStyledASS()
        // The single gate for the setting. Disabled, an ASS track is treated
        // exactly like a SubRip one — `clearStyledASS()` above has already
        // handed the screen back to `SubtitleOverlayView`'s own path on
        // AetherEngine's cues, so the track still renders, just unstyled.
        guard Self.isAuthoredASS(track.codec), Self.isStyledASSEnabled() else {
            fetchingASSTrackID = nil
            return
        }
        fetchingASSTrackID = id
        assScriptTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.fetchingASSTrackID == id { self.fetchingASSTrackID = nil } }
            let started = CFAbsoluteTimeGetCurrent()
            let source = await self.assScriptSource(for: track)
            guard let source, let script = await Self.loadScript(from: source) else {
                Self.assLog.error("ass script unavailable for track \(id)")
                if !Task.isCancelled { self.clearStyledASS() }
                return
            }
            guard !Task.isCancelled,
                  self.engine.subtitleTracks.first(where: \.isSelected)?.id == id else { return }
            Self.assLog.debug("ass script loaded for track \(id): \(script.count)B, \(self.engine.fontAttachments.count) embedded fonts, fetch \(String(format: "%.1f", CFAbsoluteTimeGetCurrent() - started))s")
            self.assScript = script
            self.loadedASSTrackID = id
            self.isRenderingStyledASS = true
            self.applyPendingASSScript()
            // libass now owns the paint, so AVKit must not also draw this
            // track. It would be drawing it on a server transcode: the app's
            // sidecars are declared as real HLS renditions there, so selecting
            // one hands the drawing to AVPlayer, and the viewer got the system
            // caption and the authored one at once.
            //
            // On that route the rendition stays selected with its drawing
            // suppressed rather than deselected, because AVPlayer's timing of
            // it is what AetherEngine measures the picture against (see
            // `ASSSeekHold`).
            //
            // Deliberately only once the script has actually landed. Turning it
            // off at selection would leave a failed or still-running fetch with
            // nothing drawing at all — and on that route there is nothing to
            // fall back to, since AetherEngine publishes no cues for a track
            // AVPlayer is rendering.
            //
            // PiP is unaffected: AVKit draws the rendition itself there,
            // because the app's overlay isn't inside the captured layer, and
            // `AetherPlaybackEngine` hands it back on either route.
            if self.isRemoteHLSSession {
                self.assSeekHold = ASSSeekHold(followsPicture: self.sourceTimeFollowsPicture)
                self.engine.setNativeSubtitleCapture(true)
            } else {
                self.engine.setNativeSubtitleRendering(false)
            }
            self.applyASSRenderTime()

            // Fonts follow the script rather than gating it. On direct play
            // the engine reads them itself, after the first frame, and
            // `onFontAttachmentsChange` re-renders in them; the server holds
            // the same faces, so nothing is fetched there, even while the
            // engine's read is pending. Only a route with no local demux
            // reaches a fetch, and there a script whose faces are still
            // downloading is better rendered now in a fallback face and
            // re-rendered in its own when they land than withheld for as long
            // as the fonts take — which, for a CJK release shipping several
            // megabytes of faces over a slow link, is a long time to show
            // nothing.
            guard self.engine.fontAttachments.isEmpty, !self.engineReadsTheContainer else { return }
            let fonts = await self.resolveFetchedASSFonts()
            guard !fonts.isEmpty, !Task.isCancelled, self.loadedASSTrackID == id else { return }
            Self.assLog.debug("ass fonts resolved for track \(id): \(fonts.count)")
            self.fetchedASSFonts = fonts
            self.applyPendingASSScript()
        }
    }

    private func clearStyledASS() {
        assScript = nil
        loadedASSTrackID = nil
        isRenderingStyledASS = false
        assRenderSession.teardown()
        if assSeekHold != nil {
            assSeekHold = nil
            engine.setNativeSubtitleCapture(false)
        }
        applyASSRenderTime()
    }

    /// Drives libass to the current playhead, through `assSeekHold` when
    /// there is one. libass renders at a time rather than publishing a cue
    /// list, so it runs on the same clock the overlay filters cues against.
    private func applyASSRenderTime() {
        let renderTime = assSeekHold.map { $0.renderTime(for: sourceTime) } ?? sourceTime
        let isPending = renderTime == nil
        // Guarded: this runs on every clock tick, and an `@Observable` write
        // re-renders the overlay even when the value hasn't changed.
        if isStyledASSTimingPending != isPending { isStyledASSTimingPending = isPending }
        guard let renderTime else { return }
        assRenderTime = renderTime
        assRenderSession.setTime(renderTime)
    }

    /// Hands the script and the current overlay geometry to libass together.
    /// Called from both sides, because either can arrive second: the script
    /// lands from a fetch, the geometry from `SubtitleOverlayView`'s layout.
    func setASSGeometry(_ geometry: ASSSubtitleRenderSession.Geometry) {
        Self.assLog.debug("geometry frame=\(geometry.frame.debugDescription) video=\(geometry.video.debugDescription) safeArea=(t\(geometry.safeArea.top) l\(geometry.safeArea.left) b\(geometry.safeArea.bottom) r\(geometry.safeArea.right)) drawable=\(geometry.drawable.debugDescription)")
        assGeometry = geometry
        if assRenderSession.isActive {
            assRenderSession.updateGeometry(geometry)
        } else {
            applyPendingASSScript()
        }
    }

    private func applyPendingASSScript() {
        guard let assScript, let assGeometry else { return }
        assRenderSession.load(script: assScript, fonts: assFonts, geometry: assGeometry)
    }

    /// Whether AetherEngine demuxes the original container, and so reads its
    /// fonts itself: every route but a server transcode and offline playback.
    private var engineReadsTheContainer: Bool {
        #if DOWNLOADS
        if downloadedItem != nil { return false }
        #endif
        return !isRemoteHLSSession
    }

    /// The fonts to render the current script in.
    private var assFonts: [ASSFontAttachment] {
        Self.assFonts(engineAttachments: engine.fontAttachments, fetched: fetchedASSFonts)
    }

    /// AetherEngine's own probe wins whenever it has anything, and `fetched`
    /// is the fallback for the routes where it never will.
    ///
    /// Not a merge. On a direct play the two are the same faces read out of the
    /// same container, so merging would register every one of them twice; and
    /// the engine's copy is already in memory, where the fallback costs a
    /// download or a disk read. The engine having *any* attachment is taken as
    /// it having demuxed the container — a file with fonts never probes to an
    /// empty list, so there is no case where it holds some of them and the
    /// server holds the rest.
    ///
    /// Static and pure so the rule can be asserted directly; the instance
    /// property `assFonts` is the only caller.
    static func assFonts(
        engineAttachments: [ASSFontAttachment], fetched: [ASSFontAttachment]
    ) -> [ASSFontAttachment] {
        engineAttachments.isEmpty ? fetched : engineAttachments
    }

    /// Where the selected track's script can be read from.
    ///
    /// A downloaded item already has every non-bitmap track on disk as a
    /// sidecar. Streaming, Jellyfin will extract any subtitle stream — embedded
    /// included — through `JellyfinAPIClient.subtitleURL`.
    ///
    /// Either way the selected track has to be mapped back to the right script,
    /// and neither side can be matched by id — see
    /// `downloadedSubtitleFile(forTrack:engineTracks:subtitleFiles:)` and
    /// `jellyfinStream(forTrack:engineTracks:mediaStreams:)` for why each is an
    /// ordinal instead.
    ///
    /// Non-private so tests can resolve a track without driving a real libass
    /// load: offline this is fully deterministic and touches no network, and
    /// the defect worth catching here (every track resolving to the same
    /// script) lives in this wiring rather than in either mapping.
    func assScriptSource(for track: PlaybackTrack) async -> ASSScriptSource? {
        #if DOWNLOADS
        if let downloadedItem {
            guard let file = Self.registeredSidecar(
                forTrack: track, engineTracks: engine.subtitleTracks,
                registered: downloadedItem.subtitleFiles
            ), Self.isAuthoredASSPath(file.relativePath) else { return nil }
            return .localFile(DownloadFileStore.url(forRelativePath: file.relativePath))
        }
        #endif
        guard let mediaSourceID = activeMediaSourceID else { return nil }
        // Two kinds of track reach here and they map differently. A track the
        // engine demuxed out of the container is paired with its `MediaStream`
        // by ordinal among embedded ASS entries; a sidecar THIS app registered
        // is paired with the stream it was built from, by ordinal among
        // externals. Before the transcode path registered anything, an external
        // ASS track simply had no mapping and silently rendered unstyled.
        let stream = track.isExternal
            ? Self.registeredSidecar(
                forTrack: track, engineTracks: engine.subtitleTracks, registered: externalSubtitleStreams
            )
            : Self.jellyfinStream(
                forTrack: track, engineTracks: engine.subtitleTracks, mediaStreams: mediaStreams
            )
        guard let stream else { return nil }
        return await client.subtitleURL(
            itemID: itemID, mediaSourceID: mediaSourceID, streamIndex: stream.index, codec: stream.codec
        ).map(ASSScriptSource.remote)
    }

    /// The fonts for this source, fetched at most once per session.
    ///
    /// Coalesced through a stored `Task` rather than a "did I already?" flag:
    /// the engine re-announces the selected track on every track-list
    /// republish, and `handleSubtitleTrackChange` cancels the previous fetch
    /// without waiting for it to finish, so two of these can genuinely overlap.
    /// A flag set before the first `await` would hand the second caller an
    /// empty list; awaiting the same task hands it the same answer.
    private func resolveFetchedASSFonts() async -> [ASSFontAttachment] {
        if let assFontTask { return await assFontTask.value }
        let task = Task<[ASSFontAttachment], Never> { [weak self] in
            await self?.fetchASSFonts() ?? []
        }
        assFontTask = task
        return await task.value
    }

    /// Where the fonts an authored script names come from when AetherEngine
    /// has none — which is every route that never demuxes the original
    /// container:
    ///
    /// - **A server-side transcode.** The app plays the server's fMP4 HLS
    ///   through AVPlayer, so nothing local reads the source MKV; and MP4
    ///   carries no attachments even if it did.
    /// - **Offline.** The downloaded file is MP4 for the same reason, so
    ///   `DownloadManager` stores the attachments as sidecars at enqueue and
    ///   they are read back from disk here.
    ///
    /// Streaming, this is the `/Videos/{id}/{source}/Attachments/{index}`
    /// route. A failure is dropped rather than propagated: a missing face
    /// renders the script in a fallback one, which is how the app behaved
    /// before any of this and is not worth failing a subtitle over.
    private func fetchASSFonts() async -> [ASSFontAttachment] {
        #if DOWNLOADS
        if let downloadedItem {
            return Self.assFonts(fromDownloaded: downloadedItem.fontFiles)
        }
        #endif
        guard let mediaSourceID = activeMediaSourceID else { return [] }
        var fonts: [ASSFontAttachment] = []
        // Serial rather than a task group: a container carries a handful of
        // faces (1-4 across every attachment-bearing file in the library this
        // was measured on), and each one the server has to extract is work it
        // does one job at a time anyway.
        for attachment in JellyfinAPIClient.fontAttachments(in: mediaAttachments) {
            guard !Task.isCancelled,
                  let url = await client.attachmentURL(
                      itemID: itemID, mediaSourceID: mediaSourceID, index: attachment.index
                  ) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = Self.fontRequestTimeout
            guard let (data, response) = try? await Self.fetch(request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  !data.isEmpty else { continue }
            fonts.append(ASSFontAttachment(
                // The container's own name for the face. Only ever written
                // back out to a temp file for `CTFontManagerRegisterFontsForURL`
                // — which reads the face name out of the font's own tables, not
                // the path — so a container with no name for an attachment can
                // take one derived from its index.
                filename: attachment.fileName ?? "attachment-\(attachment.index)",
                data: data
            ))
        }
        return fonts
    }

    #if DOWNLOADS
    /// Reads a download's stored font sidecars back into memory.
    ///
    /// A file that has gone missing is skipped rather than failing the set: the
    /// row and its files can diverge (a half-deleted download, a restore that
    /// brought the database back without the sidecars), and one absent face
    /// costs a fallback for that face alone.
    static func assFonts(fromDownloaded files: [DownloadedFontFile]) -> [ASSFontAttachment] {
        files.compactMap { file in
            guard let data = try? Data(
                contentsOf: DownloadFileStore.url(forRelativePath: file.relativePath)
            ) else { return nil }
            return ASSFontAttachment(filename: file.fileName, data: data)
        }
    }
    #endif

    /// The player's own fetches (fonts, subtitle scripts) on `.shared`, with
    /// the trust delegate per task so a pinned server's certificate is honoured
    /// (#466); `.shared` stays, since the tests' `MockURLProtocol` reaches only it.
    nonisolated static func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await URLSession.shared.data(for: request, delegate: ServerTrustDelegate.forTasks(on: .shared))
    }

    /// Shorter than `scriptRequestTimeout`, deliberately. The same on-demand
    /// extraction is behind both, but the script IS the subtitle while the
    /// fonts are only how it looks — and since the fetch no longer gates the
    /// script (see `handleSubtitleTrackChange`), a font the server is slow to
    /// produce costs nothing but itself.
    private static let fontRequestTimeout: TimeInterval = 60

    /// What this app registered for an engine subtitle track, by ordinal.
    ///
    /// The one rule behind both sidecar paths — a download's stored files and a
    /// transcode's fetched streams. Neither can be matched by id: AetherEngine
    /// assigns its own ids to the sidecars a host registers, and they share no
    /// arithmetic with `DownloadedSubtitleFile.index` or `MediaStream.index`,
    /// which are Jellyfin's. What does hold is order — the engine reports the
    /// sidecars in the order they were handed to `load(...)` — so the nth
    /// external track is the nth registered thing.
    ///
    /// Embedded tracks are excluded from the count on purpose. A downloaded MP4
    /// can carry its own, and a direct-played container certainly does;
    /// counting them shifts the ordinal exactly as a bitmap stream shifts
    /// `jellyfinStream`'s.
    ///
    /// `nil` when the track isn't one of ours, and when the two sides disagree
    /// about how many sidecars exist — a registration that silently dropped one
    /// would slide every ordinal after it, which is the difference between
    /// showing no subtitle and confidently showing the wrong one.
    static func registeredSidecar<Registered>(
        forTrack track: PlaybackTrack,
        engineTracks: [PlaybackTrack],
        registered: [Registered]
    ) -> Registered? {
        guard track.isExternal else { return nil }
        let externalTracks = engineTracks.filter(\.isExternal)
        guard externalTracks.count == registered.count,
              let ordinal = externalTracks.firstIndex(where: { $0.id == track.id }) else { return nil }
        return registered[ordinal]
    }

    /// The Jellyfin `MediaStream` an engine subtitle track came from.
    ///
    /// By ordinal rather than by id: AetherEngine numbers an embedded track by
    /// its `AVStream` index while Jellyfin numbers the same track by its own
    /// `MediaStream.index`, and the two disagree — confirmed live on two files,
    /// engine id 2 against Jellyfin index 3 on one and id 5 against index 6 on
    /// another. Both lists preserve container order, so the nth embedded ASS
    /// track on one side is the nth on the other.
    ///
    /// Both sides are filtered to embedded ASS/SSA before counting. Filtering
    /// on BOTH properties matters: a file can carry external sidecars and
    /// bitmap tracks interleaved with the ASS ones, and counting those would
    /// shift the ordinal. External tracks need no mapping at all — this app
    /// registered them from these very streams.
    ///
    /// `nil` when the track isn't an embedded ASS one, or when the two lists
    /// disagree about how many there are, which is not a case to guess at.
    static func jellyfinStream(
        forTrack track: PlaybackTrack, engineTracks: [PlaybackTrack], mediaStreams: [MediaStream]
    ) -> MediaStream? {
        let embeddedTracks = engineTracks.filter { !$0.isExternal && isAuthoredASS($0.codec) }
        guard let ordinal = embeddedTracks.firstIndex(where: { $0.id == track.id }) else { return nil }
        let embeddedStreams = mediaStreams.filter {
            $0.type == "Subtitle" && $0.isExternal != true && isAuthoredASS($0.codec)
        }
        guard ordinal < embeddedStreams.count else { return nil }
        return embeddedStreams[ordinal]
    }

    /// Whether authored ASS/SSA tracks render through libass at all.
    ///
    /// Read at each track selection rather than captured once, so the setting
    /// applies from the next selection onward without the player having to be
    /// torn down. Settings are unreachable while the player is up — it is a
    /// `fullScreenCover` and they live in a tab behind it — so that is as live
    /// as this can be observed to be.
    ///
    /// Takes its `UserDefaults` so a test can pass its own rather than mutate
    /// the shared domain, and so the UI suite's argument-domain override works
    /// unchanged.
    static func isStyledASSEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        // `object(forKey:)` rather than `bool(forKey:)`: the latter reports
        // false for "never set", which would invert the default.
        guard defaults.object(forKey: styledASSSubtitlesEnabledStorageKey) != nil else {
            return styledASSSubtitlesEnabledDefault
        }
        return defaults.bool(forKey: styledASSSubtitlesEnabledStorageKey)
    }

    static func isAuthoredASS(_ codec: String?) -> Bool {
        switch codec?.lowercased() {
        case "ass", "ssa": return true
        default: return false
        }
    }

    /// `DownloadedSubtitleFile` records no codec, but its file was named by
    /// `JellyfinAPIClient.subtitleFileExtension(forCodec:)`, so the extension is
    /// the codec.
    static func isAuthoredASSPath(_ relativePath: String) -> Bool {
        isAuthoredASS((relativePath as NSString).pathExtension)
    }

    /// Scripts are small once they exist (tens to hundreds of KB) and are
    /// fetched once per track selection, so this is a plain one-shot load
    /// rather than anything cached.
    ///
    /// The timeout is the point. Jellyfin extracts an embedded subtitle stream
    /// on demand and caches the result, so the FIRST request for a track in a
    /// large file pays for the extraction: 70.6s measured against a 4K remux
    /// here, versus 0.03s for every request after it. `URLSession`'s default
    /// 60s request timeout cuts that off just before it finishes, which reads
    /// as "this track has no styling" rather than as a timeout.
    private static let scriptRequestTimeout: TimeInterval = 180

    private static func loadScript(from source: ASSScriptSource) async -> String? {
        do {
            switch source {
            case .localFile(let url):
                return try String(contentsOf: url, encoding: .utf8)
            case .remote(let url):
                var request = URLRequest(url: url)
                request.timeoutInterval = scriptRequestTimeout
                let (data, response) = try await Self.fetch(request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                return String(data: data, encoding: .utf8)
            }
        } catch {
            return nil
        }
    }

    /// The subtitle streams this app has to hand the engine as sidecars.
    ///
    /// Always the genuinely external ones — a `.srt` sitting beside the video
    /// in the library, which is nowhere inside the container.
    ///
    /// **Plus, on a server-side transcode, the container's own text tracks.**
    /// The app plays the server's HLS through AVPlayer, and that playlist
    /// carries no subtitle rendition for them, so nothing demuxes them and they
    /// vanish from the picker entirely — every embedded SubRip and ASS track,
    /// not just the styled ones. Jellyfin says so itself: asked with this app's
    /// `DeviceProfile`, it answers `deliveryMethod: "External"` for exactly
    /// those streams (and `"Encode"` for the bitmap ones it burns in), which is
    /// the server telling the client to fetch them. Confirmed against 10.11.11.
    ///
    /// The route gate is load-bearing, not caution. Direct play reports the
    /// same `"External"` for the same embedded streams, where AetherEngine has
    /// demuxed them and lists them already — registering sidecars there would
    /// show every track in the picker twice.
    ///
    /// Order is the stream list's, and is what
    /// `registeredSidecar(forTrack:engineTracks:registered:)` maps back on.
    static func externalSubtitleStreams(
        from mediaStreams: [MediaStream], isRemoteHLS: Bool
    ) -> [MediaStream] {
        mediaStreams.filter { stream in
            guard stream.type == "Subtitle" else { return false }
            if stream.isExternal == true { return true }
            return isRemoteHLS && stream.deliveryMethod == "External"
        }
    }

    /// `ExternalSubtitleSource`s for the load. `JellyfinAPIClient.subtitleURL`
    /// covers why the URL is built from ids rather than read off the stream. An
    /// unresolvable URL is skipped rather than failing the load; external
    /// subtitles are a bonus, not a requirement.
    static func externalSubtitleSources(
        itemID: String, mediaSourceID: String, streams: [MediaStream], client: JellyfinAPIClient
    ) async -> [ExternalSubtitleSource] {
        var sources: [ExternalSubtitleSource] = []
        for stream in streams {
            guard let url = await client.subtitleURL(
                itemID: itemID, mediaSourceID: mediaSourceID, streamIndex: stream.index, codec: stream.codec
            ) else { continue }
            sources.append(ExternalSubtitleSource(
                url: url,
                name: stream.title,
                language: stream.language,
                isForced: stream.isForced ?? false,
                isHearingImpaired: stream.isHearingImpaired ?? false,
                isDefault: stream.isDefault ?? false,
                formatHint: stream.codec
            ))
        }
        return sources
    }

    /// Audio track indices Jellyfin's probe flagged as Dolby Atmos, forwarded as
    /// `knownAtmosAudioTrackIndices` so the picker can flag a track AetherEngine
    /// can't detect itself — TrueHD's Atmos extension. Reads
    /// `audioSpatialFormat` rather than text-matching the codec or title, which
    /// that field documents as less reliable.
    ///
    /// Returns physical indices matching `PlaybackTrack.id`, not
    /// `MediaStream.index` verbatim: Jellyfin numbers external streams into the
    /// same sequence as embedded ones, though they carry no bytes in the
    /// container AetherEngine demuxes, so a source with one external subtitle at
    /// index 0 reports every embedded audio stream one higher than AetherEngine
    /// numbers it. Subtracting the count of preceding external streams recovers
    /// the physical index.
    static func atmosAudioTrackIndices(from mediaStreams: [MediaStream]) -> Set<Int> {
        Set(mediaStreams
            .filter { $0.type == "Audio" && $0.audioSpatialFormat == "DolbyAtmos" }
            .map { physicalIndex(of: $0.index, in: mediaStreams) })
    }

    /// A stream's position in the container AetherEngine demuxes, which is its
    /// engine track id: Jellyfin numbers external streams into the same
    /// sequence, so each one before it shifts `index` one higher.
    nonisolated static func physicalIndex(of index: Int, in mediaStreams: [MediaStream]) -> Int {
        index - mediaStreams.filter { $0.isExternal == true && $0.index < index }.count
    }

    /// The audio `MediaStream` an engine track id names.
    static func audioStream(forEngineTrackID id: Int, in mediaStreams: [MediaStream]) -> MediaStream? {
        mediaStreams.first { $0.type == "Audio" && $0.isExternal != true && physicalIndex(of: $0.index, in: mediaStreams) == id }
    }

    /// Rebuilds the session with the rendering the playing track needs, when
    /// the loaded one differs: a mispredicted track at start, or an audio
    /// switch between formats. A failure keeps playing as loaded.
    private func correctSpatialAudio(forEngineTrackID id: Int?) async {
        guard let settings = sessionSpatialAudio else { return }
        let needed = SpatialAudioRules.rendering(
            for: id.flatMap { Self.audioStream(forEngineTrackID: $0, in: mediaStreams) }, settings: settings
        )
        guard needed != engine.spatialAudio, !Task.isCancelled else { return }
        do {
            try await engine.setSpatialAudio(needed)
        } catch {
            Self.logger.error("Spatial Audio rebuild failed, playing as loaded: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// For tests: waits for the rebuild an audio switch started.
    func awaitSpatialAudioCorrection() async {
        await spatialAudioCorrection?.value
    }

    /// A rebuild queued for one session mustn't run against the next.
    private func cancelSpatialAudioCorrection() {
        spatialAudioCorrection?.cancel()
        spatialAudioCorrection = nil
    }

    // MARK: - Night Mode

    private func followNightMode() {
        let effect = nightMode.effect
        engine.outputVolume = effect.volume
        videoDimFadeSeconds = nil
        videoDimOpacity = effect.dimOpacity
        nightModeObservation = nightMode.observeEffect { [weak self] change in self?.applyNightMode(change) }
        #if DEBUG
        UITestHarness.scheduleNightModeSwitchIfAsked(nightMode)
        #endif
    }

    /// Applies Night Mode as a load is about to start, returning the Night
    /// Audio to load with.
    private func prepareNightModeForLoad() -> Bool {
        let effect = nightMode.effect
        cancelVolumeRamp()
        engine.outputVolume = effect.volume
        videoDimFadeSeconds = nil
        videoDimOpacity = effect.dimOpacity
        engineNightAudio = effect.nightAudio
        return effect.nightAudio
    }

    /// The levels cost nothing to change; Night Audio is a rebuild at the
    /// playhead, which the engine runs on its own and folds repeats into.
    ///
    /// A change by hand applies at once. The schedule's eases in over
    /// `nightModeTransitionDuration` and says so, since it arrives
    /// unannounced mid-film: the dimming fades (the views animate it) and the
    /// volume ramps. Night Audio's rebuild can't ease, and starts at once.
    private func applyNightMode(_ change: NightModeChange) {
        let effect = change.effect
        if case .schedule(let turnsOn) = change.cause {
            rampVolume(to: effect.volume)
            videoDimFadeSeconds = Self.seconds(nightModeTransitionDuration)
            videoDimOpacity = effect.dimOpacity
            showNightModeNotice(NightModeNotice(turnsOn: turnsOn))
        } else {
            cancelVolumeRamp()
            engine.outputVolume = effect.volume
            videoDimFadeSeconds = nil
            videoDimOpacity = effect.dimOpacity
        }
        guard effect.nightAudio != engineNightAudio else { return }
        engineNightAudio = effect.nightAudio
        engine.setNightAudio(effect.nightAudio)
    }

    /// Steps `engine.outputVolume` to `target` over
    /// `nightModeTransitionDuration`, 20 steps a second, from wherever it is
    /// (a ramp still running included). The engine has no ramp of its own;
    /// at that rate the steps aren't heard.
    private func rampVolume(to target: Float) {
        cancelVolumeRamp()
        let start = engine.outputVolume
        let steps = max(Int(Self.seconds(nightModeTransitionDuration) * 20), 1)
        let interval = nightModeTransitionDuration / steps
        volumeRamp = Task { [weak self] in
            for step in 1...steps {
                try? await Task.sleep(for: interval)
                guard let self, !Task.isCancelled else { return }
                self.engine.outputVolume = start + (target - start) * Float(step) / Float(steps)
            }
        }
    }

    private func cancelVolumeRamp() {
        volumeRamp?.cancel()
        volumeRamp = nil
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// Shows the notice, replacing one still up, and says it to VoiceOver,
    /// which can't reach a capsule that leaves on its own.
    private func showNightModeNotice(_ notice: NightModeNotice) {
        noticeDismissal?.cancel()
        nightModeNotice = notice
        VoiceOverAnnouncement.post(notice.message)
        let duration = nightModeNoticeDuration
        noticeDismissal = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.nightModeNotice = nil
        }
    }

    // MARK: - A link's overrides (#406)

    /// Selects the tracks a link asked for, for this session only (not
    /// recorded, unlike `selectAudioTrack`/`selectSubtitleTrack`), over the
    /// remembered ones, which still apply to whatever the link leaves alone
    /// or names but the title doesn't have. Returns the audio track playing,
    /// for the Spatial Audio correction. Runs on the first load only.
    @discardableResult
    private func applyLinkTrackSelection() -> Int? {
        guard let overrides = pendingLinkOverrides else { return applyStoredTrackSelection() }
        var audioTrackID: Int?
        if let index = overrides.audioStreamIndex {
            audioTrackID = PlaybackLinkOverrides.audioTrackID(
                forStreamIndex: index, mediaStreams: mediaStreams, engineTracks: engine.audioTracks
            )
            if audioTrackID == nil {
                linkNotices.append(String(localized: "This title has no audio track \(index), so the usual one is playing."))
            }
        }
        // The remembered choices first, where the link leaves a kind alone
        // or names a track that isn't there, then the link's on top.
        let restored = applyStoredTrackSelection()
        if let audioTrackID {
            engine.selectAudioTrack(id: audioTrackID)
        }
        switch overrides.subtitle {
        case nil:
            break
        case .off:
            engine.selectSubtitleTrack(id: nil)
        case .stream(let index):
            if let id = PlaybackLinkOverrides.subtitleTrackID(
                forStreamIndex: index, mediaStreams: mediaStreams, sidecars: externalSubtitleStreams,
                engineTracks: engine.subtitleTracks
            ) {
                engine.selectSubtitleTrack(id: id)
            } else {
                linkNotices.append(String(localized: "This title has no subtitle track \(index), so the usual choice applies."))
            }
        }
        return audioTrackID ?? restored ?? engine.audioTracks.first(where: \.isSelected)?.id
    }

    /// The link's start, in seconds, once the title's chapters and runtime
    /// are known; nil when there is none or it doesn't fit (said in a
    /// notice), leaving the resume position to apply. Read before the load,
    /// which mounts at it; the caller ends the link's overrides once the
    /// tracks are applied after it, since they belong to the first load only.
    private func resolveLinkStart(chapters: [Chapter], runTimeTicks: Int64?) -> TimeInterval? {
        guard let start = pendingLinkOverrides?.start else { return nil }
        let duration = runTimeTicks.flatMap { $0 > 0 ? TimeInterval($0) / 10_000_000 : nil }
        let resolved = PlaybackLinkOverrides.startSeconds(for: start, chapters: chapters, duration: duration)
        if let notice = resolved.notice { linkNotices.append(notice) }
        return resolved.seconds
    }

    /// One toast for everything a link's parts came to, once.
    private func postLinkNotices() {
        guard let message = PlaybackLinkOverrides.combined(linkNotices) else { return }
        linkNotices = []
        ToastCenter.shared.post(.notice(message))
    }

    /// Restores the tracks last explicitly picked for this item, overriding what
    /// `engine.load(...)` defaulted to — including
    /// `AetherPlaybackEngine`'s forced-subtitle auto-select, documented as a
    /// one-time default an explicit selection overrides. Does nothing with no
    /// stored preference, leaving that default in place.
    ///
    /// A stored track is restored only when one with the same id and title still
    /// exists: ids are physical container positions, so the same id can point at
    /// a different track after a layout change. A mismatch is skipped rather than
    /// passed through.
    ///
    /// Returns the audio track id it selected, if it selected one.
    @discardableResult
    private func applyStoredTrackSelection() -> Int? {
        guard let selection = trackPreferenceStore.selection(forItem: itemID, userID: userID) else { return nil }
        var restoredAudioTrackID: Int?
        if let audioTrack = selection.audioTrack,
           engine.audioTracks.contains(where: { $0.id == audioTrack.id && $0.title == audioTrack.title }) {
            engine.selectAudioTrack(id: audioTrack.id)
            restoredAudioTrackID = audioTrack.id
        }
        switch selection.subtitlePreference {
        case .unset:
            break
        case .off:
            engine.selectSubtitleTrack(id: nil)
        case .track(let subtitleTrack):
            if engine.subtitleTracks.contains(where: { $0.id == subtitleTrack.id && $0.title == subtitleTrack.title }) {
                engine.selectSubtitleTrack(id: subtitleTrack.id)
            }
        }
        return restoredAudioTrackID
    }

    func togglePlayPause() {
        engine.togglePlayPause()
    }

    /// Explicit, for the Apple TV's scrub: a swipe or hold pauses, and a
    /// commit plays, whatever the state was. iOS only toggles.
    func play() {
        engine.play()
    }

    func pause() {
        engine.pause()
    }

    /// Clears `nextUpCountdownAnchorTime` before seeking. This is the one choke
    /// point every explicit jump goes through — scrubber, skip buttons,
    /// VoiceOver's adjustable action — and each must re-anchor the end-credits
    /// countdown where it lands rather than reuse a stale one. `exact` as in
    /// `PlaybackEngine.seek(to:exact:)`: a chapter or a segment's end passes
    /// `true`; a scrub or a 10s skip lands wherever is quickest.
    func seek(to time: TimeInterval, exact: Bool = false) {
        nextUpCountdownAnchorTime = nil
        if isAwaitingStart, startTarget != nil { startTarget = time }
        Task { await engine.seek(to: time, exact: exact) }
    }

    func selectAudioTrack(id: Int) {
        // A switch between formats whose settings differ (Atmos ↔ DTS:X, or
        // to a format that's off) needs another rendering, and it goes
        // first: AetherEngine's switch is a rebuild of its own that a later
        // rebuild cancels, keeping the old track, while one that follows the
        // rendering's rebuild carries the new rendering with it.
        let previous = spatialAudioCorrection
        spatialAudioCorrection = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            await self.correctSpatialAudio(forEngineTrackID: id)
            guard !Task.isCancelled else { return }
            self.engine.selectAudioTrack(id: id)
        }
        guard let track = engine.audioTracks.first(where: { $0.id == id }) else { return }
        trackPreferenceStore.recordAudioSelection(
            TrackPreferenceStore.TrackChoice(id: track.id, title: track.title), forItem: itemID, userID: userID
        )
    }

    func selectSubtitleTrack(id: Int?) {
        engine.selectSubtitleTrack(id: id)
        guard let id else {
            trackPreferenceStore.recordSubtitleSelection(nil, forItem: itemID, userID: userID)
            return
        }
        guard let track = engine.subtitleTracks.first(where: { $0.id == id }) else { return }
        trackPreferenceStore.recordSubtitleSelection(
            TrackPreferenceStore.TrackChoice(id: track.id, title: track.title), forItem: itemID, userID: userID
        )
    }

    func setZoomMode(_ mode: VideoZoomMode) {
        engine.zoomMode = mode
    }

    func startPictureInPicture() {
        engine.startPictureInPicture()
    }

    /// `true` once `start()` has resolved a trickplay track for the active source.
    /// `PlayerControlsOverlay` gates the scrub-preview bubble on this, the same
    /// self-disabling treatment the PiP button gets. `false` for unscanned
    /// content, and before `start()` resolves.
    var supportsScrubThumbnails: Bool { trickplayProvider != nil }

    /// Passthrough to `trickplayProvider.thumbnail(atSeconds:)`. A `nil` means
    /// keep showing the last still, and is rare here: a miss needs a request or
    /// decode failure, not the not-yet-resident case AetherEngine's cache had.
    func scrubThumbnail(atSeconds seconds: Double) async -> CGImage? {
        await trickplayProvider?.thumbnail(atSeconds: seconds)
    }

    /// Fetches `serverVersion` once and caches it, short-circuiting on later
    /// calls, so `PlaybackStatsOverlay` can call it on every poll tick.
    func refreshServerVersion() async {
        // Offline playback has no server to ask, so this never dispatches a
        // doomed request.
        guard !isOfflinePlayback, serverVersion == nil else { return }
        serverVersion = try? await client.publicSystemInfo().version
    }

    /// Refreshes `streamingSession` from the server's live view of this device's
    /// session. Leaves the last known value on screen on failure rather than
    /// blanking the Streaming section over one dropped request. A no-op offline,
    /// where there is no live session to report on.
    func refreshStreamingSession() async {
        guard !isOfflinePlayback else { return }
        if let session = try? await client.currentSession(deviceID: DeviceIdentity.deviceID) {
            streamingSession = session
        }
    }

    /// Set once `start()` has reported a start to the server; `stop()` reports
    /// a stop only after one.
    private var hasReportedPlaybackStart = false

    /// `handingOff`: the engine plays the next item next, for another view
    /// model, so it is left running for that item's `load()` to replace this
    /// one (the Apple TV's Next Up, `TVPlayerHostController`). Only the stop
    /// is reported.
    func stop(handingOff: Bool = false) async {
        // Already saved; the next load reads it, so only the engine call goes.
        audioOffset.cancelPending()
        progressReportTask?.cancel()
        cancelSpatialAudioCorrection()
        nightModeObservation?.cancel()
        nightModeObservation = nil
        cancelVolumeRamp()
        noticeDismissal?.cancel()
        nightModeNotice = nil
        #if DOWNLOADS
        if let downloadedItem {
            // Captured before `engine.stop()`, which synchronously zeroes
            // AetherEngine's clock and duration. Those reach
            // `self.currentTime`/`.duration` through `observeEngine()`'s sinks,
            // which defer to the next run-loop turn, so reading them afterwards
            // sees pre-stop values only by that scheduling detail.
            let capturedTime = currentTime
            let capturedDuration = duration
            engine.stop()
            writeOfflineProgress(downloadedItem, currentTime: capturedTime, duration: capturedDuration)
            return
        }
        #endif
        let ticks = Int64(currentTime * 10_000_000)
        if !handingOff { engine.stop() }
        // Skipped while known-offline rather than awaited: a guaranteed failure
        // still costs `sendRaw`'s 20s timeout, stalling every caller of `stop()`
        // including `PlayerView.tearDown()`, so any close affordance sat doing
        // nothing for up to 20 seconds before dismissing.
        //
        // Keyed on live connectivity rather than `isOfflinePlayback`: a download
        // takes the branch above, and this one only runs for a live session whose
        // server became unreachable mid-session.
        // Nothing reported as started, nothing to stop. Jellyfin writes a
        // reported position straight to the resume point, so the 0 of a player
        // closed while loading wiped it (and omitting the position marks the
        // item played), in `UserDataManager.UpdatePlayState`.
        if hasReportedPlaybackStart, !ConnectivityMonitor.shared.isOffline {
            try? await client.reportPlaybackStopped(itemID: itemID, positionTicks: ticks, mediaSourceID: activeMediaSourceID, playSessionID: activePlaySessionID)
        }
    }

    private func startProgressReporting() {
        progressReportTask?.cancel()
        progressReportTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self else { return }
                let ticks = Int64(self.currentTime * 10_000_000)
                let isPaused = self.state == .paused
                // Best-effort and silent: a real connectivity loss surfaces
                // through `ConnectivityMonitor` on the next load, and one missed
                // heartbeat self-heals — the next tick retries and `stop()` still
                // attempts a final save. Logged for a diagnostic trail.
                do {
                    try await self.client.reportPlaybackProgress(
                        itemID: self.itemID, positionTicks: ticks, isPaused: isPaused,
                        mediaSourceID: self.activeMediaSourceID, playSessionID: self.activePlaySessionID
                    )
                } catch {
                    Self.logger.debug("reportPlaybackProgress failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }
}
