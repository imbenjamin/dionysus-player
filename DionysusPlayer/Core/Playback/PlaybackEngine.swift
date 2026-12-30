import Foundation
import SwiftUI
import UIKit

/// Everything `PlayerViewModel` needs from a playback engine.
///
/// Sits between the app and AetherEngine so feature code depends on a small,
/// stable surface rather than a third-party library, and so a fake can be
/// swapped in for SwiftUI previews.
@MainActor
protocol PlaybackEngine: AnyObject {
    var onStateChange: ((PlaybackState) -> Void)? { get set }
    /// Called at the engine's own cadence with `(currentTime, duration)`, in seconds.
    var onTimeUpdate: ((TimeInterval, TimeInterval) -> Void)? { get set }
    /// Called whenever the decoded subtitle cue list changes. Not filtered to
    /// the current moment — the list covers a window ahead of the playhead, and
    /// `SubtitleOverlayView` filters it against `onSourceTimeUpdate`.
    var onSubtitleCuesChange: (([SubtitleCueDisplay]) -> Void)? { get set }
    /// The source-PTS playhead, at the engine's clock cadence. Subtitle cue
    /// times are stamped on this axis, which diverges from `onTimeUpdate`'s
    /// AVPlayer axis across producer restarts. Its own callback so subtitle
    /// observers don't unpack a tuple they half ignore.
    var onSourceTimeUpdate: ((TimeInterval) -> Void)? { get set }
    /// Called whenever the selected subtitle track changes, including when the
    /// engine picks one itself (a forced track at load). `nil` means subtitles
    /// are off. Its own callback because a styled-ASS track has to be resolved
    /// to a script the moment it is selected, by whichever path selected it.
    var onSubtitleTrackChange: ((Int?) -> Void)? { get set }
    /// Mirrors `AVPictureInPictureController.isPictureInPicturePossible`,
    /// driving the PiP button's enabled state. Permanently `false` on
    /// AetherEngine's software route, which has no native player layer for
    /// `AVPictureInPictureController(playerLayer:)` — enough to make the button
    /// self-disable with no separate route check.
    var onPictureInPicturePossibleChange: ((Bool) -> Void)? { get set }
    /// Whether a PiP window is showing this session's video. `PlayerView` swaps
    /// the video surface for a placeholder while it is `true`.
    var onPictureInPictureActiveChange: ((Bool) -> Void)? { get set }
    /// Every value AetherEngine publishes for `sourceTimeFollowsPicture`:
    /// whether `onSourceTimeUpdate` is known to be on the picture. Always
    /// `true` except on a server transcode, where it turns `false` at load and
    /// at every time jump, and `true` once a presented line of the selected
    /// rendition has re-measured the playhead's lead. A repeated `false` is
    /// another jump. See `ASSSeekHold`.
    var onSourceTimeFollowsPictureChange: ((Bool) -> Void)? { get set }

    /// Fonts the container carries as attachments, for rendering an authored
    /// ASS track that names one. AetherEngine reads a Matroska file's on a
    /// second reader once the first frame is up (AE#1129), so this is empty at
    /// `load()`'s return and fills later, announced by
    /// `onFontAttachmentsChange`. It stays empty on any route with no local
    /// demux of the original container: a server-side transcode (the app plays
    /// the server's fMP4 HLS) and offline playback (the downloaded file is MP4,
    /// which has no attachment streams).
    ///
    /// Those two routes are served instead by `PlayerViewModel.fetchASSFonts()`,
    /// from Jellyfin's attachment route or a download's stored sidecars. This
    /// property wins whenever it has anything — see
    /// `PlayerViewModel.assFonts(engineAttachments:fetched:)`.
    var fontAttachments: [ASSFontAttachment] { get }
    /// Called after `fontAttachments` changes, read off the property itself,
    /// and once when first observed. A reload in place empties it and fills
    /// it again.
    var onFontAttachmentsChange: (() -> Void)? { get set }

    var audioTracks: [PlaybackTrack] { get }
    var subtitleTracks: [PlaybackTrack] { get }
    /// The detected video format ("Dolby Vision P8.1", "HDR10"), for display.
    /// `nil` for SDR and before load.
    var videoFormatDescription: String? { get }

    /// Coded pixel dimensions of the source video; `nil` while loading and for
    /// audio-only sources. `SubtitleOverlayView` needs it to derive the
    /// on-screen picture rect, as opposed to the surface's possibly letterboxed
    /// container, when placing image and `\pos`-anchored cues. Pulled rather
    /// than pushed: it settles once per load, before the first cue can arrive.
    var videoNaturalSize: CGSize? { get }

    /// Display-width multiplier for non-square source pixels:
    /// `videoNaturalSize.width * this` is the width the picture presents at
    /// (64/45 for 720×576 at 16:9). 1 for square pixels, before load and when
    /// unknown. `SubtitleOverlayView` needs it for the displayed picture's
    /// shape, which the layer draws and the coded size alone gets wrong on
    /// anamorphic video.
    var videoPixelAspectRatio: Double { get }

    /// How `makeSurface()`'s surface fills its space. Settable at any time,
    /// including before `load(url:)`: the underlying `videoGravity` applies to
    /// whichever render layer is bound, loaded or not.
    var zoomMode: VideoZoomMode { get set }

    /// A diagnostics snapshot read from live engine state. Not cached —
    /// `PlaybackStatsOverlay` polls it on its own timer, so every read must
    /// reflect the engine now rather than at playback start.
    var stats: PlaybackStats { get }

    /// `externalSubtitles` are sidecar files to register alongside the load, so
    /// they appear in `subtitleTracks` beside the embedded ones.
    ///
    /// `knownAtmosAudioTrackIndices` are track indices Jellyfin's
    /// `MediaStream.audioSpatialFormat` already identified as carrying Atmos.
    /// AetherEngine's `TrackInfo.isAtmos` fires only for the EAC3 JOC profile
    /// marker and has no equivalent for TrueHD's MAT 2.0 extension, so a
    /// TrueHD/Atmos track is flagged only via this server-reported hint.
    ///
    /// `isRemoteHLS` is `true` only for a server-chosen HLS transcode, which
    /// maps to `LoadOptions.nativeRemoteHLS` and hands the playlist to AVPlayer
    /// instead of AetherEngine's FFmpeg demuxer. `false` for every other load,
    /// including offline.
    ///
    /// The overloads below default the arguments callers may have nothing to
    /// pass for.
    ///
    /// `audioOffset` is the lip-sync offset in seconds, positive delaying
    /// audio, passed as AetherEngine's `LoadOptions.audioDelaySeconds` so the
    /// first frame plays in sync (`AudioOffsetController.loadSeconds`).
    ///
    /// `spatialAudio` is AetherEngine's `objectAudioRendering`: one value for
    /// the session and for both TrueHD Atmos and DTS:X, which is why
    /// `PlayerViewModel` predicts the track it will play before loading.
    ///
    /// `nightAudio` starts the session with Night Audio's compressor
    /// (`LoadOptions.audioShaping`), rather than rebuilding once it plays.
    ///
    /// `startPosition` mounts the session there (a resume), landing exactly
    /// on every route; `nil` starts at 0:00. Loading at 0:00 and seeking
    /// afterwards waited for playback to begin at the top first, about 3 s
    /// on an Apple TV (#567).
    func load(
        url: URL, externalSubtitles: [ExternalSubtitleSource], knownAtmosAudioTrackIndices: Set<Int>,
        isRemoteHLS: Bool, audioOffset: TimeInterval, spatialAudio: SpatialAudioRendering, nightAudio: Bool,
        startPosition: TimeInterval?
    ) async throws
    /// What the session was loaded (or last rebuilt) with.
    var spatialAudio: SpatialAudioRendering { get }
    /// Rebuilds the session at the current position with another rendering,
    /// keeping the selected audio track and play/pause state
    /// (`reloadAtCurrentPosition(applying:)`). A no-op when it's unchanged.
    func setSpatialAudio(_ rendering: SpatialAudioRendering) async throws

    /// Turns Night Audio's compressor on or off while playing
    /// (`AetherEngine.setAudioShaping`). Not awaited: the engine rebuilds at
    /// the playhead on a task of its own and folds a change that lands
    /// meanwhile into it. It also stands for the next load.
    func setNightAudio(_ on: Bool)
    /// Whether the compressor is shaping the session (`audioShapingState`).
    var nightAudioState: NightAudioState { get }
    /// Every change of `nightAudioState`, including a load's own.
    var onNightAudioStateChange: ((NightAudioState) -> Void)? { get set }
    /// The player's volume, 0...1 (`AetherEngine.volume`): Night Mode's
    /// Volume Limit. It carries over to the next load.
    var outputVolume: Float { get set }
    func play()
    func pause()
    func togglePlayPause()
    /// `exact: false` lets a route land on a nearby keyframe (AV1 on the
    /// software route, up to 10s either way) so the picture comes back sooner.
    /// A jump to a place that means something passes `true`: the end of an
    /// intro, a chapter mark, a resume point.
    func seek(to time: TimeInterval, exact: Bool) async
    func stop()

    func selectAudioTrack(id: Int)
    /// `nil` disables subtitles.
    func selectSubtitleTrack(id: Int?)

    /// Changes the audio offset while playing (`AetherEngine.setAudioDelay`).
    /// A no-op where `isAudioOffsetAvailable` is false.
    func setAudioOffset(_ seconds: TimeInterval)
    /// Whether the offset can be applied on the current route: AetherEngine's
    /// loopback and software routes, not a server transcode's AVPlayer bypass.
    var isAudioOffsetAvailable: Bool { get }
    /// Every change of `isAudioOffsetAvailable`, including AetherEngine's own
    /// reroutes mid-session.
    var onAudioOffsetAvailabilityChange: ((Bool) -> Void)? { get set }

    /// Whether AVKit should draw the selected subtitle track itself, as a
    /// native rendition, instead of leaving it to the app's own overlay.
    ///
    /// On for PiP, where the app's overlay isn't inside the captured layer —
    /// `AetherPlaybackEngine` drives that itself on PiP start/stop, and callers
    /// need not.
    ///
    /// What callers DO need it for is the server-transcode route. There the
    /// app's sidecars are declared as real HLS renditions (AetherEngine's
    /// #316), so *selecting* a track implicitly hands the drawing to AVPlayer —
    /// correct for a track the app renders from AetherEngine's cues, which that
    /// path publishes none of, and wrong for an authored-ASS one, where libass
    /// draws the same script on top and the viewer gets two sets of subtitles.
    /// `PlayerViewModel` hands that track to `setNativeSubtitleCapture(true)`
    /// once libass owns the paint, which stops AVKit drawing it without
    /// deselecting it, and turns this off for one on any other route.
    func setNativeSubtitleRendering(_ active: Bool)

    /// The server-transcode alternative to `setNativeSubtitleRendering(false)`
    /// for a track libass draws. The native rendition stays selected so AVKit
    /// keeps timing it, but draws nothing.
    ///
    /// That timing is the only reliable measure of where the picture is on
    /// that route, and AetherEngine corrects `sourceTime` from it — see
    /// `ASSSeekHold`. In PiP AVKit draws the rendition itself again, since the
    /// app's overlay isn't in the captured layer, and stops when PiP ends.
    func setNativeSubtitleCapture(_ active: Bool)

    /// A no-op when PiP isn't possible, so callers need no guard of their own.
    func startPictureInPicture()
    func stopPictureInPicture()

    /// Populates the system Now Playing info for this session.
    ///
    /// `artwork` is used as-is: this layer loads no images, so a caller wanting
    /// artwork fetches it (see `RemoteImageLoader`) and passes the result.
    /// Elapsed time and duration are not parameters — the system session merges
    /// those from the player. Safe before or after `load()`, and harmless on a
    /// route with no Now-Playing session.
    func setNowPlayingInfo(title: String, subtitle: String?, artwork: UIImage?)

    /// Type-erased SwiftUI surface that renders this engine's video output.
    func makeSurface() -> AnyView
}

extension PlaybackEngine {
    /// Protocol requirements can't carry default arguments, so these overloads
    /// stand in for them.
    func load(url: URL) async throws {
        try await load(url: url, externalSubtitles: [], knownAtmosAudioTrackIndices: [], isRemoteHLS: false, audioOffset: 0)
    }

    /// External subtitles, no Atmos hints.
    func load(url: URL, externalSubtitles: [ExternalSubtitleSource]) async throws {
        try await load(url: url, externalSubtitles: externalSubtitles, knownAtmosAudioTrackIndices: [], isRemoteHLS: false, audioOffset: 0)
    }

    /// No server-transcode hint: offline playback, and tests not exercising the
    /// transcode path.
    func load(url: URL, externalSubtitles: [ExternalSubtitleSource], knownAtmosAudioTrackIndices: Set<Int>) async throws {
        try await load(url: url, externalSubtitles: externalSubtitles, knownAtmosAudioTrackIndices: knownAtmosAudioTrackIndices, isRemoteHLS: false, audioOffset: 0)
    }

    /// No Spatial Audio or Night Audio: callers not exercising them.
    func load(url: URL, externalSubtitles: [ExternalSubtitleSource], knownAtmosAudioTrackIndices: Set<Int>, isRemoteHLS: Bool, audioOffset: TimeInterval) async throws {
        try await load(
            url: url, externalSubtitles: externalSubtitles, knownAtmosAudioTrackIndices: knownAtmosAudioTrackIndices,
            isRemoteHLS: isRemoteHLS, audioOffset: audioOffset, spatialAudio: .off, nightAudio: false,
            startPosition: nil
        )
    }

    /// No audio offset: tests and callers not exercising it.
    func load(url: URL, externalSubtitles: [ExternalSubtitleSource], knownAtmosAudioTrackIndices: Set<Int>, isRemoteHLS: Bool) async throws {
        try await load(url: url, externalSubtitles: externalSubtitles, knownAtmosAudioTrackIndices: knownAtmosAudioTrackIndices, isRemoteHLS: isRemoteHLS, audioOffset: 0)
    }
}
