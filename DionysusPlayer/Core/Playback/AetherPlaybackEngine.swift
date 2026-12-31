import AVKit
import Combine
import Foundation
import MediaPlayer
import SwiftUI
import UIKit
import AetherEngine
import os

/// `PlaybackEngine` implemented on AetherEngine.
///
/// Adapts its Combine publishers and `TrackInfo`/`VideoFormat`/`PlaybackState`
/// shapes onto the app's smaller protocol, so feature code never touches
/// AetherEngine's types directly.
@MainActor
final class AetherPlaybackEngine: PlaybackEngine {
    private static let logger = Logger(subsystem: "com.dionysus.player", category: "AetherPlaybackEngine")

    private let engine: AetherEngine
    private var cancellables: Set<AnyCancellable> = []
    /// Repairs a paused session that AetherEngine's background grace-window
    /// teardown left with no pipeline to resume (see `observeAppLifecycle()`).
    private var didBecomeActiveObserver: NSObjectProtocol?
    /// Rebuilds a rendered Spatial Audio bed when AirPlay joins or leaves the
    /// route mid-session (see `observeAudioRoute()`).
    private var audioRouteObserver: NSObjectProtocol?
    /// The route the session's Spatial Audio bed was chosen for: nil before a
    /// load and after `stop()`.
    private var spatialBedRoute: SpatialBedRoute?
    private var spatialBedRebuildTask: Task<Void, Never>?
    /// The end state `recoverSessionIfNeeded(desiredState:)`'s in-flight reload
    /// applies once it resolves.
    private enum SessionRecoveryDesiredState { case play, pause }
    private var sessionRecoveryDesiredState: SessionRecoveryDesiredState = .pause
    private var sessionRecoveryTask: Task<Void, Never>?
    /// Whether the current `load()`'s session has ever reported ready. Reset
    /// by every `load()`, set by the `engine.$isSessionReady` sink. What tells
    /// `recoverSessionIfNeeded` a session torn down in the background apart
    /// from one that simply hasn't come up yet — see `needsSessionRecovery`.
    private var hasSessionBeenReady = false
    /// Playhead a session rebuilt *paused* on foreground return sits at. Nothing
    /// in AetherEngine publishes it until that session plays again, so this
    /// stands in for the engine's zeroed clock in both time bridges below until
    /// a real tick, a seek or a fresh load supersedes it — see
    /// `recoverSessionIfNeeded(desiredState:)`.
    private var pausedRebuildAnchor: TimeInterval?
    /// Set before `load(...)` re-throws a source-open, probe or route failure as
    /// `PlaybackLoadFailure`. AetherEngine also publishes a matching `.error` on
    /// `$playbackPhase` for the same failure, which would otherwise reach
    /// `PlayerViewModel` twice. Consumed by the next `.error` phase
    /// `observeEngine()` sees.
    private var suppressNextErrorPhase = false
    /// Guards the seek watchdog below — see `seek(to:)`.
    private var seekWatchdogTask: Task<Void, Never>?
    private var seekWatchdogGeneration = 0
    /// How long a seek may sit in `.seeking`/`.rebuffering` with the playhead
    /// stuck near the target before it counts as wedged rather than rebuffering
    /// — AetherEngine's backward-seek freeze (upstream issue #93), mitigated but
    /// not eliminated. An estimate, not a measured value.
    private static let seekWatchdogTimeout: TimeInterval = 8

    var onStateChange: ((PlaybackState) -> Void)?
    var onTimeUpdate: ((TimeInterval, TimeInterval) -> Void)?
    var onSubtitleCuesChange: (([SubtitleCueDisplay]) -> Void)?
    var onSubtitleTrackChange: ((Int?) -> Void)?
    var onSourceTimeUpdate: ((TimeInterval) -> Void)?
    var onPictureInPicturePossibleChange: ((Bool) -> Void)?
    var onPictureInPictureActiveChange: ((Bool) -> Void)?
    var onSourceTimeFollowsPictureChange: ((Bool) -> Void)?
    var onFontAttachmentsChange: (() -> Void)?
    var onAudioOffsetAvailabilityChange: ((Bool) -> Void)?
    /// Follows `engine.$videoRoute`; see `isAudioOffsetAvailable(on:)`.
    private(set) var isAudioOffsetAvailable = false
    private(set) var spatialAudio: SpatialAudioRendering = .off
    var onNightAudioStateChange: ((NightAudioState) -> Void)?
    /// Follows `engine.$audioShapingState`.
    private(set) var nightAudioState: NightAudioState = .off

    /// Remembered by the engine across loads, so a limit set before or
    /// between sessions holds.
    var outputVolume: Float {
        get { engine.volume }
        set { engine.volume = newValue }
    }

    /// Built around `engine.nativePlayerLayer`, so the native AVPlayer route
    /// only. Rebuilt from the `engine.$currentAVPlayer` sink below, which
    /// re-emits on every reload — when a stale layer needs replacing, or a
    /// session that has just gone native needs one at all.
    private var pipController: AVPictureInPictureController?
    private var pipPossibleObservation: NSKeyValueObservation?
    /// Under an AVPlayerViewController host: stages Now Playing as the item's
    /// `externalMetadata`, again whenever playback settles (see the type).
    private lazy var avKitNowPlaying = AVKitNowPlayingRepublisher { [weak self] in self?.engine.setExternalMetadata($0) }
    private var timeControlObservation: NSKeyValueObservation?
    /// `AVPictureInPictureControllerDelegate` is `NSObjectProtocol`-bound, and
    /// conforming directly would cost this class its throwing argument-less
    /// `init()`, whose signature `NSObject.init()` occupies. A small proxy
    /// avoids retrofitting inheritance for one protocol.
    private let pipDelegateProxy = PictureInPictureDelegateProxy()

    /// Set by `setNativeSubtitleCapture(_:)`, and deliberately kept across
    /// `load()`: the view model asks once per styled track, and a reload of the
    /// same session (background recovery) must pick it straight back up.
    private var nativeSubtitleCaptureRequested = false
    /// Attached to whichever item `engine.$currentAVPlayerItem` last published,
    /// while capture is requested and PiP isn't showing.
    private var legibleCueTap: LegibleCueTap?
    private var legibleCueTapAttachTask: Task<Void, Never>?
    private var legibleCueTapAttachingItem: AVPlayerItem?
    /// See `updateLegibleCueTap()`.
    private static let captionClearDelay: Duration = .milliseconds(250)

    /// Mapped on demand rather than mirrored: payloads run to tens of MB, and
    /// only a styled-ASS selection ever reads them.
    var fontAttachments: [ASSFontAttachment] {
        engine.fontAttachments.map { ASSFontAttachment(filename: $0.filename, data: $0.data) }
    }

    private(set) var audioTracks: [PlaybackTrack] = []
    private(set) var subtitleTracks: [PlaybackTrack] = []
    private(set) var videoFormatDescription: String?

    /// Read off `engine`'s stored properties, which are set once per source.
    var videoNaturalSize: CGSize? {
        guard engine.sourceVideoWidth > 0, engine.sourceVideoHeight > 0 else { return nil }
        return CGSize(width: Int(engine.sourceVideoWidth), height: Int(engine.sourceVideoHeight))
    }

    /// AetherEngine's resolved ratio (`PixelAspectPolicy`), the same one its
    /// decoders attach and the loopback fMP4's `pasp` carries, so it matches
    /// the picture the layer draws. 1 on the remote-HLS bypass, whose
    /// delivered transcode Jellyfin scales to square pixels.
    var videoPixelAspectRatio: Double {
        engine.sourceVideoPixelAspectRatio > 0 ? engine.sourceVideoPixelAspectRatio : 1
    }

    private var selectedAudioTrackID: Int?
    private var selectedSubtitleTrackID: Int?
    /// Set once per `load(...)`, read by the `$audioTracks` subscription each
    /// time AetherEngine republishes the list.
    private var knownAtmosAudioTrackIndices: Set<Int> = []

    /// Bridges to AetherEngine's `videoGravity`, which drives whichever render
    /// layer is bound: `.resizeAspect` for `.fit`, `.resizeAspectFill` for
    /// `.fill`. Read back rather than mirrored in stored state, so it can't
    /// drift from what is applied.
    var zoomMode: VideoZoomMode {
        get { engine.videoGravity == .resizeAspectFill ? .fill : .fit }
        set { engine.videoGravity = newValue == .fill ? .resizeAspectFill : .resizeAspect }
    }

    /// Reads `engine`'s properties on every access rather than mirroring them:
    /// `PlaybackStatsOverlay` polls this a couple of times a second, which
    /// doesn't justify duplicating AetherEngine's bookkeeping.
    var stats: PlaybackStats {
        let activeAudioTrack = engine.audioTracks.first { $0.id == engine.activeAudioTrackIndex }
        let sourceFormat = engine.sourceVideoStreamFormat
        let telemetry = engine.liveTelemetry
        return PlaybackStats(
            videoSize: engine.sourceVideoWidth > 0 ? "\(engine.sourceVideoWidth)×\(engine.sourceVideoHeight)" : nil,
            frameRate: engine.sourceVideoFrameRate.map { String(format: "%.3g fps", $0) },
            bitrate: engine.sourceVideoBitrate > 0 ? Self.formatBitrate(engine.sourceVideoBitrate) : nil,
            sourceColorFormat: Self.describeColorFormat(
                engine.sourceVideoFormat, dvProfile: engine.sourceDVProfile, conversion: engine.dolbyVisionConversion
            ),
            displayColorFormat: Self.describeDisplayedColor(engine.dynamicRangeState),
            // AetherEngine leaves this nil on a server transcode, where AVPlayer
            // decodes the server's HLS and the engine never sees a frame. Its
            // 7.21.0 notes ask a panel to name AVPlayer there rather than show
            // a gap — the same label it gives audio-only sessions.
            videoDecoder: engine.activeVideoDecoder ?? (engine.videoRoute == .remoteBypass ? "AVPlayer" : nil),
            audioDecoder: engine.activeAudioDecoder,
            audioChannels: Self.describeChannels(activeAudioTrack),
            backend: engine.playbackBackend.rawValue.capitalized,
            route: Self.describeVideoRoute(engine.videoRoute),
            bufferedSeconds: Self.bufferedAheadSeconds(
                backend: engine.playbackBackend,
                loadedAhead: engine.currentAVPlayerItem.flatMap { Self.bufferedAheadSeconds(item: $0, currentTime: engine.sourceTime) },
                bufferedPosition: engine.bufferedPosition, sourceTime: engine.sourceTime, currentTime: engine.currentTime
            ),
            // The forward part of the segment cache `bufferedSeconds` reads
            // above; see `forwardCacheBytes(_:)`.
            bufferedBytes: Self.forwardCacheBytes(engine.diagnostics.sessionCacheStatus),
            currentTime: engine.currentTime,
            duration: engine.duration,
            // `sourceVideoCodecName` is mapped back from AVPlayer's sample
            // type on a server transcode, so there it names the transcode, not
            // the source. It is gated on the source probe with the rest, which
            // keeps the Video section describing one stream: on a transcode
            // every one of these falls back to Jellyfin's probe of the source.
            videoCodec: sourceFormat.flatMap { StreamFormatDescription.codec($0, codecName: engine.sourceVideoCodecName) },
            container: StreamFormatDescription.container(engine.sourceContainerFormat)
                ?? (engine.videoRoute == .remoteBypass ? "HLS" : nil),
            pixelFormat: sourceFormat.flatMap(StreamFormatDescription.pixelFormat),
            colorDescription: sourceFormat.flatMap(StreamFormatDescription.color),
            decodedFormat: engine.decodedVideoFormat.map(StreamFormatDescription.decoded),
            audioProfile: activeAudioTrack?.profile,
            audioSampling: activeAudioTrack.flatMap {
                StreamFormatDescription.audioSampling(sampleRate: $0.sampleRate, bitsPerSample: $0.bitsPerSample)
            },
            liveBitrate: telemetry.flatMap(Self.describeLiveBitrate),
            networkThroughput: telemetry?.networkThroughputMbps.map { String(format: "%.1f Mbps", $0) },
            frames: telemetry.flatMap(Self.describeFrames),
            spatialAudio: telemetry?.objectAudio.map(Self.describeObjectAudio)
        )
    }

    /// `ownsNowPlayingSession: false` is the AVPlayerViewController host's
    /// setting: AVKit owns Now Playing there, and a second owner breaks it.
    init(ownsNowPlayingSession: Bool = true) throws {
        self.engine = try AetherEngine()
        pipDelegateProxy.engine = self
        // Takes ownership of the system Now-Playing session on the native video
        // path. AetherEngine defaults this off for `AVPlayerViewController`
        // hosts, where AVKit owns Now-Playing; this app renders its own
        // transport chrome, so it is the custom-UI case meant to opt in. Must
        // precede `load()`. The tvOS host is an AVPlayerViewController, so it
        // passes `false`.
        engine.ownsVideoNowPlayingSession = ownsNowPlayingSession
        // The software route (whatever the device can't decode in hardware) has no AVPlayer,
        // so neither AVKit nor the native session publishes for it; opted
        // in, the engine runs its own card and remote commands (7.48.0),
        // from the same `setNowPlayingInfo` staging. On both platforms: on
        // the Apple TV, AVKit has no player to publish for on that route.
        engine.ownsSoftwareNowPlaying = true
        // A paused title keeps its decode pipeline through a trip to the
        // background (7.48.0), so coming back costs no rebuild. The system
        // may still invalidate it while suspended, and a paused session that
        // comes back torn down is still reloaded (`observeAppLifecycle()`).
        engine.retainsVideoPipelineWhenBackgrounded = true
        // The app shifts no subtitle in time, so it declares a reach of 0
        // (AetherEngine 7.62.1). At the default 60 s, selecting an embedded
        // subtitle on a remote source started a second reader that downloaded
        // the video again (about 244 MB a minute against 105 for 1080p,
        // AE#1015), only to decode cues for an earlier offset nobody applies.
        // A bitmap track still reads the 15 s behind each seek landing
        // (AE#1022, 7.63.0), and the OCR worker behind PiP's and AirPlay's
        // bitmap renditions keeps its own prefetch.
        engine.maximumSubtitleOffsetSeconds = 0
        observeEngine()
        observeAppLifecycle()
        observeAudioRoute()
    }

    /// Whether the software route publishes Now Playing, for tests.
    var publishesSoftwareNowPlaying: Bool { engine.ownsSoftwareNowPlaying }

    /// Whether a paused session keeps its pipeline in the background, for tests.
    var retainsPausedPipelineInBackground: Bool { engine.retainsVideoPipelineWhenBackgrounded }

    /// How far either way the engine keeps subtitle cues for an offset, for tests.
    var subtitleOffsetReachSeconds: Double { engine.maximumSubtitleOffsetSeconds }

    #if os(tvOS)
    /// The tvOS player host binds the engine's own view on the software route
    /// and hands `$currentAVPlayer` to AVKit on the native one. The protocol
    /// keeps AetherEngine out of feature code; this is the one door.
    var hostEngine: AetherEngine { engine }
    #endif

    // `isolated deinit`: `didBecomeActiveObserver` is `@MainActor` state, which
    // a `nonisolated deinit` can't touch under Swift 6 strict concurrency.
    isolated deinit {
        if let didBecomeActiveObserver {
            NotificationCenter.default.removeObserver(didBecomeActiveObserver)
        }
        if let audioRouteObserver {
            NotificationCenter.default.removeObserver(audioRouteObserver)
        }
    }

    private func observeEngine() {
        // `$playbackPhase`, not the narrower `$state`: AetherEngine reports a
        // buffer underrun (`.rebuffering`) or a dropped source connection
        // (`.stalled`) while `state` stays `.playing`, so `state` alone can't
        // distinguish playing from "frames stopped, working on it". That left
        // `PlayerControlsOverlay.isBuffering` with nothing to key off when a
        // scrub landed somewhere that needed to rebuffer.
        //
        // The two bridge to separate app states (`.buffering` and
        // `.reconnecting`) so the UI can tell a healthy underrun from a dropped
        // connection, and so `PlayerViewModel` consults `ConnectivityMonitor`
        // only when a `.reconnecting` spell ends in `.failed`.
        engine.$playbackPhase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                guard let self else { return }
                // Forward progress disarms the seek watchdog (see `seek(to:)`),
                // leaving it armed only while stuck on `.seeking`/`.rebuffering`.
                switch phase {
                case .seeking, .rebuffering: break
                default: self.seekWatchdogTask?.cancel()
                }
                let bridged: PlaybackState
                switch phase {
                case .idle:              bridged = .idle
                case .loading:           bridged = .loading
                case .playing:           bridged = .playing
                case .paused:            bridged = .paused
                case .seeking:           bridged = .seeking
                case .rebuffering:       bridged = .buffering
                case .stalled:           bridged = .reconnecting
                case .ended:             bridged = .ended
                case .error(let message):
                    // A source-open, probe or route failure both throws and
                    // publishes `.error`, and `load(...)` already re-threw it as
                    // `PlaybackLoadFailure`. Skipping it here keeps
                    // `PlayerViewModel` hearing it once. Any other `.error` — a
                    // session dying after load returned — never throws and
                    // still needs bridging.
                    if self.suppressNextErrorPhase {
                        self.suppressNextErrorPhase = false
                        return
                    }
                    bridged = .failed(Self.failure(kind: self.engine.errorInfo?.kind, engineMessage: message))
                }
                MainActor.assumeIsolated {
                    self.onStateChange?(bridged)
                }
            }
            .store(in: &cancellables)

        engine.$isSessionReady
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ready in
                MainActor.assumeIsolated {
                    if ready { self?.hasSessionBeenReady = true }
                }
            }
            .store(in: &cancellables)

        engine.clock.$currentTime
            .receive(on: DispatchQueue.main)
            .sink { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Outranks the zero `load()` leaves on the clock. It has to be
                    // substituted here rather than republished once at the call
                    // site: these sinks deliver on the main queue, so the reload's
                    // own zeroing tick arrives after the recovery task has finished.
                    if let anchor = self.pausedRebuildAnchor {
                        guard time > 0 else {
                            self.onTimeUpdate?(anchor, self.engine.duration)
                            return
                        }
                        self.pausedRebuildAnchor = nil
                    }
                    self.onTimeUpdate?(time, self.engine.duration)
                }
            }
            .store(in: &cancellables)

        // `engine.duration` settles from its own sink, independent of
        // `clock.$currentTime`. A paused session produces no ticks, so a
        // duration settling after the last one needs this bridge to arrive.
        engine.$duration
            .receive(on: DispatchQueue.main)
            .sink { [weak self] duration in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.onTimeUpdate?(self.pausedRebuildAnchor ?? self.engine.currentTime, duration)
                }
            }
            .store(in: &cancellables)

        // Separate from `clock.$currentTime`: cues are stamped in source PTS,
        // which diverges from the AVPlayer-axis clock across producer restarts.
        engine.clock.$sourceTime
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sourceTime in
                MainActor.assumeIsolated {
                    self?.onSourceTimeUpdate?(sourceTime)
                }
            }
            .store(in: &cancellables)

        // Not deduplicated: the engine re-assigns `false` at every time jump,
        // and a repeated `false` is exactly what restarts `ASSSeekHold`'s wait.
        engine.clock.$sourceTimeFollowsPicture
            .receive(on: DispatchQueue.main)
            .sink { [weak self] follows in
                MainActor.assumeIsolated {
                    self?.onSourceTimeFollowsPictureChange?(follows)
                }
            }
            .store(in: &cancellables)

        // Delivered on the next main-queue turn, so `fontAttachments` already
        // reads the published value (`@Published` emits before it stores).
        engine.$fontAttachments
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onFontAttachmentsChange?()
                }
            }
            .store(in: &cancellables)

        engine.$audioShapingState
            .map(Self.nightAudioState)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.nightAudioState = state
                    self.onNightAudioStateChange?(state)
                }
            }
            .store(in: &cancellables)

        engine.$videoRoute
            .compactMap(Self.audioOffsetAvailability(on:))
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] available in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isAudioOffsetAvailable = available
                    self.onAudioOffsetAvailabilityChange?(available)
                }
            }
            .store(in: &cancellables)

        // AetherEngine emits cues but paints nothing. This is the only place
        // they cross into the app, normalized to `SubtitleCueDisplay` so
        // nothing else touches AetherEngine's subtitle types.
        engine.$subtitleCues
            .receive(on: DispatchQueue.main)
            .sink { [weak self] cues in
                MainActor.assumeIsolated {
                    self?.onSubtitleCuesChange?(cues.map(Self.normalize))
                }
            }
            .store(in: &cancellables)

        // The mounted route's range, not `$videoFormat`, the load's clamp: a
        // Dolby Vision 8.2 served as its SDR base, or a fallback off the HDR
        // master to the base layer, still read Dolby Vision there (AE#1227).
        engine.$dynamicRangeState
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                let description = Self.describe(state)
                MainActor.assumeIsolated {
                    self?.videoFormatDescription = description
                }
            }
            .store(in: &cancellables)

        engine.$audioTracks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tracks in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.audioTracks = Self.normalize(
                        tracks, kind: .audio, selectedID: self.selectedAudioTrackID,
                        knownAtmosAudioTrackIndices: self.knownAtmosAudioTrackIndices
                    )
                }
            }
            .store(in: &cancellables)

        engine.$subtitleTracks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tracks in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.subtitleTracks = Self.normalize(tracks, kind: .subtitle, selectedID: self.selectedSubtitleTrackID)
                    // The track LIST and the selected INDEX are published
                    // separately, and at load the engine can auto-select a
                    // forced track before the list has landed. A listener that
                    // needs to look the selection up (see
                    // `PlayerViewModel.handleSubtitleTrackChange`) would find
                    // nothing and, since the index never changes again, never
                    // get a second chance. Re-announcing the current selection
                    // whenever the list changes gives it one; the listener is
                    // idempotent for a selection it has already handled.
                    self.onSubtitleTrackChange?(self.selectedSubtitleTrackID)
                }
            }
            .store(in: &cancellables)

        // Picks up the default track AetherEngine resolves at load, and any
        // engine-internal change after it, from `activeAudioTrackIndex`/
        // `activeSubtitleTrackIndex`. Without these, both selections stay `nil`
        // — no checkmark anywhere — from load until the first manual pick, even
        // though a default track is already playing.
        //
        // Independent of firing order against the `$audioTracks` subscriptions
        // above: whichever arrives second paints the checkmark, and either
        // order reaches the same result.
        engine.$activeAudioTrackIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] index in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.selectedAudioTrackID = index
                    self.audioTracks = self.audioTracks.map { $0.selected($0.id == index) }
                }
            }
            .store(in: &cancellables)

        engine.$activeSubtitleTrackIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] index in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.selectedSubtitleTrackID = index
                    self.subtitleTracks = self.subtitleTracks.map { $0.selected($0.id == index) }
                    self.onSubtitleTrackChange?(index)
                }
            }
            .store(in: &cancellables)

        // An output belongs to one item, so a reload's fresh item needs its own.
        engine.$currentAVPlayerItem
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateLegibleCueTap()
                }
            }
            .store(in: &cancellables)

        // Re-emitted on every reload, which is exactly when
        // `engine.nativePlayerLayer` gains or replaces a layer, so it is the
        // signal to rebuild the PiP controller around the current one.
        engine.$currentAVPlayer
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updatePictureInPictureController()
                    // Same signal: `engine.videoNowPlayingSession` exists only
                    // once a native host does, and a rebuilt host brings a fresh
                    // `remoteCommandCenter` with no targets.
                    self?.updateNowPlayingCommands()
                    self?.observeTimeControlForNowPlaying()
                }
            }
            .store(in: &cancellables)
    }

    /// A paused session keeps its pipeline in the background
    /// (`retainsVideoPipelineWhenBackgrounded`), but one that was playing as
    /// the app left, or resumed from the lock screen while away, still gets
    /// AetherEngine's background teardown, which releases the decode session
    /// to stay suspension-safe. It then reports `state == .paused` with
    /// `isSessionReady == false`, and `play()` forwards to the torn-down
    /// transport host and no-ops.
    ///
    /// Calling `reloadAtCurrentPosition()` on background return is the host's
    /// responsibility. Doing it here makes the repair invisible by the time the
    /// user is looking; `play()`'s own `desiredState: .play` call is the
    /// fallback for whatever races past. A still-live session is untouched.
    private func observeAppLifecycle() {
        didBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recoverSessionIfNeeded(desiredState: .pause)
            }
        }
    }

    /// The options every `load(...)` passes, pulled out so they can be pinned
    /// by test without an engine. `display` is `.unknown` on iOS, which keeps
    /// the engine's own defaults.
    /// How long a server transcode may show nothing before the engine gives
    /// up on it: twice AetherEngine's default 45 s.
    nonisolated static let remoteHLSReadinessBudgetSeconds: Double = 90

    nonisolated static func makeLoadOptions(
        isRemoteHLS: Bool, externalSubtitles: [ExternalSubtitleTrack], display: DisplayContext, audioOffset: TimeInterval = 0,
        spatialAudio: SpatialAudioRendering = .off, readAheadSeconds: Int = ReadAheadBufferStore.defaultSeconds,
        nightAudio: Bool = false
    ) -> LoadOptions {
        // Order matters here beyond just readability: `LoadOptions`' own
        // memberwise init takes ~40 named, defaulted parameters, but Swift
        // still requires whichever ones a call site does supply to appear
        // in the init's own declared order, even with keyword syntax.
        var options = LoadOptions(
            // The engine stays the only display-criteria writer; the tvOS
            // host turns AVKit's automatic criteria off for the same reason.
            suppressDisplayCriteria: false,
            // tvOS's Match Content setting, which AetherEngine's criteria
            // handshake needs ("Host setup on tvOS"), and the host's
            // assertion about the panel's HDR state (none yet: see
            // `DisplayContext`).
            matchContentEnabled: display.matchContentEnabled,
            panelIsInHDRMode: display.panelIsInHDRMode,
            // A Jellyfin VOD transcode is not a live source, even when
            // consumed via the nativeRemoteHLS bypass below.
            isLive: false,
            // `true` only for a server-chosen HLS transcode
            // (`MediaSourceInfo.transcodingUrl`, "Allow Transcoding" mode)
            // — hands the playlist straight to AVPlayer instead of
            // AetherEngine's own FFmpeg demuxer/loopback path.
            nativeRemoteHLS: isRemoteHLS,
            // Gives `setNativeSubtitleRendering(_:)`, called on PiP entry and
            // exit below, a native WebVTT rendition to select.
            prepareNativeSubtitles: true,
            externalSubtitles: externalSubtitles,
            // AE#464. Positive delays audio. `AudioOffsetController` has
            // already clamped it to ±0.5 s, inside the engine's ±2 s.
            audioDelaySeconds: audioOffset
        )
        // TrueHD Atmos and DTS:X keep their heights in this build's
        // `TrueHDObjectAudio`/`DTSXObjectAudio` traits; `.off` keeps today's
        // Dolby Digital Plus bridge. Set after the init, out of its order.
        options.objectAudioRendering = engineRendering(spatialAudio)
        // The Read-Ahead Buffer setting (`ReadAheadBufferStore`). Segments
        // are disk-backed (~750 MB for five minutes of 4K), and the engine
        // caps the window at a quarter of free space.
        options.forwardBufferSegments = ReadAheadBufferStore.segments(forSeconds: readAheadSeconds)
        // Faster direct-play starts and seeks (AetherEngine 7.83.0, all three
        // off by default; ignored on a server transcode). A 1 s cut, which
        // the read-ahead count above assumes: a resume at 50 Mbit/s went from
        // 4.8 to 3.5 s in the engine's measurements.
        options.vodSegmentDuration = ReadAheadBufferStore.secondsPerSegment
        // Starts, and continues after a seek, once 1.5 s is buffered and
        // filling at 1.5x, instead of waiting for AVPlayer to trust a slow
        // link (a remote server). A link that collapses right after can stall.
        options.vodStartsPromptly = true
        // A resume asks for 4 MB of head instead of 32, so the seek to the
        // resume point can reuse the connection: pays behind a TLS proxy.
        options.boundsResumedHeadFetch = true
        // Night Audio. With Spatial Audio on, the engine shapes the rendered
        // bed, so TrueHD Atmos and DTS:X keep their heights (AetherEngine 7.82.0).
        options.audioShaping = nightAudioShaping(nightAudio)
        // A Jellyfin transcode can take most of a minute to produce its first
        // segment (a 4K HDR conversion during a library scan), past the
        // engine's 45 s, which then ends the session with
        // `.noPlayableTrackWithinBudget`. Only a session where nothing
        // happens at all is affected (AE#1123).
        options.nativeRemoteHLSReadinessBudgetSeconds = remoteHLSReadinessBudgetSeconds
        // Closing the player keeps its segments, so a Resume of the same
        // title starts from disk (AE#1095). Reused only for the same URL and
        // equal options, and deleted by any other load and at process exit.
        // Direct play only: the engine ignores it on a server transcode.
        options.retainsSessionCacheAfterStop = true
        // Every reader of a session (subtitles, attachments, a reopen after a
        // seek) reads what it already fetched before asking the server
        // (AetherEngine 7.85.0). Up to 64 MB of memory; ignored on a server transcode.
        options.sharesSourceBytes = true
        // 1080i/480i shot as whole pictures (studio shows, progressive SD
        // series) keeps its vertical detail; true interlace looks as before
        // (AE#1230). A14 and later only; older GPUs keep bwdif.
        options.deinterlaceDecomb = true
        return options
    }

    nonisolated static func nightAudioShaping(_ on: Bool) -> AudioShaping {
        on ? AudioShaping(compressor: .night) : AudioShaping()
    }

    nonisolated static func nightAudioState(_ state: AudioShapingState) -> NightAudioState {
        switch state {
        case .off: return .off
        case .applied: return .applied
        case .unavailable: return .unavailable
        }
    }

    nonisolated static func engineRendering(_ rendering: SpatialAudioRendering) -> ObjectAudioRendering {
        switch rendering {
        case .off: return .off
        // `.render`: the rendered bed goes out as lossless 24-bit PCM, which
        // tvOS wraps in Dolby MAT for the receiver and iOS spatialises on
        // AirPods, and as APAC where AirPlay is in the route at load (PCM
        // reached AirPlay as stereo; AetherEngine 7.50.0). A later AirPlay
        // change is `observeAudioRoute()`'s.
        case .layout(let layout): return .render(engineLayout(layout))
        }
    }

    /// The engine's layout of the same name. Every `SpeakerLayout` has one
    /// (pinned by `AetherPlaybackEngineLoadOptionsTests`).
    nonisolated static func engineLayout(_ layout: SpeakerLayout) -> SpatialSpeakerLayout {
        switch layout {
        case .l512: return .l512
        case .l514: return .l514
        case .l712: return .l712
        case .l714: return .l714
        case .l916: return .l916
        }
    }

    /// Playback Stats' "Spatial Audio" reading, from the engine's 1 Hz
    /// `LiveTelemetry.objectAudio`. DTS:X plays its standard presentation, so
    /// it has heights and no objects.
    nonisolated static func describeObjectAudio(_ activity: ObjectAudioActivity) -> String {
        guard activity.objects > 0 else {
            return "\(activity.layout.rawValue) · " + String(localized: "\(activity.heightChannels) height channels")
        }
        return "\(activity.layout.rawValue) · "
            + String(localized: "\(activity.activeObjects) objects, \(activity.elevatedObjects) overhead")
    }

    /// AetherEngine applies an offset where it holds the timestamps:
    /// `.loopback` and `.software`. On `.remoteBypass` AVPlayer owns the
    /// whole stream (a server transcode), and `.audio`/`.none` have no
    /// picture to sync against (`AudioDelayPolicy`).
    nonisolated static func isAudioOffsetAvailable(on route: VideoRoute) -> Bool {
        route == .loopback || route == .software
    }

    /// What a route change says about the offset, or nil for `.none`: the
    /// route reads `.none` while a session is rebuilt (each offset change on
    /// `.loopback`, a track switch, a return from the background), which is
    /// the absence of a route, not one that can't carry an offset
    /// (AetherEngine's own reading, `AetherEngine+AudioDelay.swift`).
    /// Answering false there hid the controls for the rebuild and pulled
    /// focus off them. A new `load` reports its own route.
    nonisolated static func audioOffsetAvailability(on route: VideoRoute) -> Bool? {
        route == .none ? nil : isAudioOffsetAvailable(on: route)
    }

    func load(
        url: URL, externalSubtitles: [ExternalSubtitleSource], knownAtmosAudioTrackIndices: Set<Int>,
        isRemoteHLS: Bool, audioOffset: TimeInterval, spatialAudio: SpatialAudioRendering, nightAudio: Bool,
        startPosition: TimeInterval?
    ) async throws {
        // A fresh source carries its own playhead; the previous session's
        // stand-in must not leak into it.
        pausedRebuildAnchor = nil
        hasSessionBeenReady = false
        self.knownAtmosAudioTrackIndices = knownAtmosAudioTrackIndices
        self.spatialAudio = spatialAudio
        let options = Self.makeLoadOptions(
            isRemoteHLS: isRemoteHLS,
            externalSubtitles: externalSubtitles.map(Self.makeExternalSubtitleTrack),
            display: DisplayContext.current(),
            audioOffset: audioOffset,
            spatialAudio: spatialAudio,
            readAheadSeconds: ReadAheadBufferStore.seconds(),
            nightAudio: nightAudio
        )
        do {
            _ = try await engine.load(url: url, startPosition: startPosition, options: options)
        } catch is CancellationError {
            // A superseded `load()`/`stop()`, not a playback failure. Left
            // untouched so `PlayerViewModel`'s catch can filter it.
            throw CancellationError()
        } catch {
            // Such a failure also publishes a matching `.error` on
            // `$playbackPhase`; `suppressNextErrorPhase` skips that duplicate.
            suppressNextErrorPhase = true
            let fallbackMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            throw PlaybackLoadFailure(failure: Self.failure(
                kind: engine.errorInfo?.kind,
                engineMessage: engine.errorInfo?.message ?? fallbackMessage
            ))
        }
        applyForcedSubtitleSelection()
        spatialBedRoute = currentSpatialBedRoute()
    }

    /// Maps `PlaybackErrorKind` onto the recovery category `PlayerView` acts on.
    /// That type is a string-backed struct rather than an enum so a host's
    /// switch survives minor AetherEngine releases, which this mirrors with a
    /// `default:` sending unrecognized kinds to `.transient`. Non-`private` so
    /// tests can call it without a live engine.
    static func category(for kind: PlaybackErrorKind) -> PlaybackFailure.Category {
        switch kind {
        case .sourceRateLimited:
            // Origin metering (429/503/509), expected to recover. Retry.
            return .rateLimited
        case .sourceRefused, .dolbyVisionRequiresHardware, .hlsPlaylistOnRawLivePath, .demuxedAudioLiveUnsupported:
            // An access refusal, or content this device can never play.
            return .refused
        case .sourceCertificateRejected:
            // The app refused the server's certificate (#466): retrying meets
            // the same certificate. `AppState` raises the warning, shown once
            // the player closes.
            return .refused
        default:
            return .transient
        }
    }

    /// The failure `PlayerViewModel` shows for an engine error of `kind` (`nil`
    /// when the engine published none): the engine's message, except where the
    /// app words it itself.
    static func failure(kind: PlaybackErrorKind?, engineMessage: String) -> PlaybackFailure {
        guard let kind else { return PlaybackFailure(message: engineMessage, category: .transient) }
        let message = kind == .sourceCertificateRejected
            ? String(localized: "This server's security certificate isn't trusted.")
            : engineMessage
        return PlaybackFailure(message: message, category: category(for: kind))
    }

    /// A forced subtitle track captions content the audio doesn't carry in the
    /// viewer's language — foreign dialogue, on-screen signs — so players
    /// activate one on load regardless of the general subtitles preference.
    /// Runs once after a fresh `load()`; a later `selectSubtitleTrack(id:)`
    /// pick is unaffected, since this call has already made the host's explicit
    /// choice.
    ///
    /// Keys off `TrackInfo.isForced`, the container's FORCED disposition, which
    /// covers embedded and declared-external tracks alike. No title matching.
    ///
    /// With more than one forced track — rare, but possible on a multi-language
    /// rip — prefers the one whose language matches the active audio track,
    /// keeping container order among ties, and falls back to the first forced
    /// track when none match or the audio language is unknown.
    private func applyForcedSubtitleSelection() {
        let forcedTracks = engine.subtitleTracks.filter(\.isForced)
        guard !forcedTracks.isEmpty else { return }
        let audioLanguage = engine.audioTracks.first { $0.id == engine.activeAudioTrackIndex }?.language
        let best = forcedTracks.first { Self.languageMatches($0.language, audioLanguage) } ?? forcedTracks[0]
        selectSubtitleTrack(id: best.id)
    }

    /// Case-insensitive trimmed equality, simpler than AetherEngine's internal
    /// matcher — which folds ISO 639-1/639-2 B/T variants and English names
    /// together but isn't exposed outside the package. Sufficient here: both
    /// tracks come from the same container, which tags them with the same
    /// convention. `nil` on either side never matches.
    private static func languageMatches(_ trackLanguage: String?, _ other: String?) -> Bool {
        guard let trackLanguage = trackLanguage?.trimmingCharacters(in: .whitespaces), !trackLanguage.isEmpty,
              let other = other?.trimmingCharacters(in: .whitespaces), !other.isEmpty else { return false }
        return trackLanguage.caseInsensitiveCompare(other) == .orderedSame
    }

    /// Fallback for `observeAppLifecycle()`'s reload, catching a race that left
    /// it undone by the time the user taps Play, instead of a dead button.
    func play() {
        recoverSessionIfNeeded(desiredState: .play)
    }

    /// A paused session that isn't ready is torn down only if it was ever
    /// ready. A fresh load on the `nativeRemoteHLS` route returns before its
    /// item is: paused and not ready, which reads exactly like a torn-down
    /// session, and reloading it discards the resume seek AetherEngine is
    /// holding until readiness (#127) — so every transcode resumed from 0:00.
    /// Direct play only escaped because its load returns ready. Non-`private`
    /// so tests can call it without a live engine.
    static func needsSessionRecovery(isPaused: Bool, isSessionReady: Bool, hasSessionBeenReady: Bool) -> Bool {
        isPaused && !isSessionReady && hasSessionBeenReady
    }

    /// Shared by `observeAppLifecycle()`'s foreground-return repair and
    /// `play()`'s fallback, which both react to a paused session torn down by
    /// AetherEngine's background grace window.
    ///
    /// Applies `desiredState` immediately when the session is already ready.
    /// Otherwise it records what the single in-flight reload should apply, so a
    /// second caller overwrites the end state rather than starting a competing
    /// reload and the last caller's intent wins. Two reloads racing over one
    /// session's `play()`/`pause()` is what silently re-paused a session the
    /// user had just resumed.
    ///
    /// `desiredState` rides into the rebuild as `LoadOptions.autoplay`, via
    /// AetherEngine's option-applying reload (AE#460), rather than being
    /// corrected afterwards. The plain `reloadAtCurrentPosition()` replays the
    /// *mount's* `autoplay` — `true` here, since this app never passes one — so
    /// a session torn down while paused came back autostarting, and this method
    /// used to `pause()` it again once the reload returned. That worked on the
    /// software path and wedged the native one on a permanent spinner
    /// (confirmed on device, 2026-09-19, against AetherEngine 6.71): the
    /// autostart writes `state = .playing` and calls `AVPlayer.play()`, the
    /// `pause()` lands before AVPlayer has reported any rate (so AE#440's
    /// `hasTransportRolled` is still false), AVPlayer's first
    /// `.waitingToPlayAtSpecifiedRate` writes `state` back to `.playing`, and
    /// the `.paused` that follows only lowers `state` once the transport has
    /// rolled — which it never did. `state == .playing` over a genuinely paused
    /// player is what `PlaybackPhase.derive` reports as `.loading` forever, and
    /// `PlayerControlsOverlay` renders as a spinner in place of play/pause.
    ///
    /// Mounting the rebuild paused avoids all of it: nothing writes `.playing`,
    /// and the load's own readiness waypoint (AetherEngine #124's
    /// `settlePausedAtReadiness`) settles `.loading` -> `.paused` by itself.
    /// `desiredState` is still applied after the reload, since a caller can
    /// upgrade `.pause` to `.play` while it is in flight.
    private func recoverSessionIfNeeded(desiredState: SessionRecoveryDesiredState) {
        guard Self.needsSessionRecovery(
            isPaused: engine.state == .paused, isSessionReady: engine.isSessionReady, hasSessionBeenReady: hasSessionBeenReady
        ) else {
            if desiredState == .play { engine.play() }
            return
        }
        sessionRecoveryDesiredState = desiredState
        guard sessionRecoveryTask == nil else { return }
        // Read now: a later caller can still upgrade the end state, which the
        // switch below honours, but the mount flag belongs to this load.
        let mountsPlaying = desiredState == .play
        // Snapshotted before the reload zeroes the clock. A session rebuilt
        // paused is mounted here but never publishes it — AetherEngine's clock
        // ticks off produced samples and a paused mount produces none — so
        // without `pausedRebuildAnchor` the scrubber and time labels read 0:00
        // until the user hits Play, and `PlayerViewModel`'s progress reporter
        // persists that 0 as the resume position. Same gap as `$duration`'s own
        // bridge in `observeEngine()`.
        let resumeAnchor = engine.currentTime
        sessionRecoveryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.engine.reloadAtCurrentPosition { $0.autoplay = mountsPlaying }
            } catch {
                // The option-applying reload throws when there is nothing to
                // rebuild, where the plain one returned silently. A session
                // `stop()` raced away between this method's guard and the task
                // body is not a playback failure and must not be shown as one.
                if case AetherEngineError.sessionNotReloadable = error {
                    self.sessionRecoveryTask = nil
                    return
                }
                // Surfaced through the `onStateChange` path `PlayerViewModel`
                // uses for every other terminal failure; swallowing it would
                // reproduce the dead Play button with no diagnostic trail.
                self.onStateChange?(.failed(PlaybackFailure(
                    message: String(localized: "Playback couldn't resume after being paused in the background.")
                )))
                self.sessionRecoveryTask = nil
                return
            }
            // The rebuild re-chose any Spatial Audio bed for the route as it
            // is now (`observeAudioRoute()`).
            if self.spatialBedRoute != nil { self.spatialBedRoute = self.currentSpatialBedRoute() }
            switch self.sessionRecoveryDesiredState {
            case .play:
                self.engine.play()
            case .pause:
                self.engine.pause()
                if resumeAnchor > 0 {
                    self.pausedRebuildAnchor = resumeAnchor
                    self.onTimeUpdate?(resumeAnchor, self.engine.duration)
                }
            }
            self.sessionRecoveryTask = nil
        }
    }
    func pause() { engine.pause() }
    func togglePlayPause() { engine.togglePlayPause() }
    func stop() {
        pausedRebuildAnchor = nil
        spatialBedRoute = nil
        spatialBedRebuildTask?.cancel()
        spatialBedRebuildTask = nil
        engine.stop()
    }

    /// Arms a watchdog after each seek, turning a stuck backward seek —
    /// AetherEngine's wedge, upstream issue #93, mitigated but still partially
    /// reproducible — into a visible error rather than a silent freeze with no
    /// spinner. `engine.seek(to:)` never throws and there is no dedicated
    /// failure state; the phase simply never leaves `.seeking`/`.rebuffering`,
    /// so detecting it is the host's responsibility.
    ///
    /// `seekWatchdogGeneration` stops a superseded seek's watchdog firing
    /// against a stale `time`: only the latest call's may act.
    func seek(to time: TimeInterval, exact: Bool) async {
        // A seek is a real position, zero included: it supersedes the stand-in.
        pausedRebuildAnchor = nil
        seekWatchdogGeneration += 1
        let generation = seekWatchdogGeneration
        seekWatchdogTask?.cancel()
        await engine.seek(to: time, exact: exact)
        seekWatchdogTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.seekWatchdogTimeout))
            guard !Task.isCancelled, let self, generation == self.seekWatchdogGeneration else { return }
            let phase = self.engine.playbackPhase
            let stillSeeking: Bool
            switch phase {
            case .seeking, .rebuffering: stillSeeking = true
            default: stillSeeking = false
            }
            guard stillSeeking, abs(self.engine.currentTime - time) < 1.0 else { return }
            Self.logger.error("Seek watchdog fired: stuck at \(self.engine.currentTime, privacy: .public)s targeting \(time, privacy: .public)s after \(Self.seekWatchdogTimeout, privacy: .public)s")
            self.onStateChange?(.failed(PlaybackFailure(
                message: String(localized: "Seeking is taking longer than expected — playback may be stuck."),
                category: .transient
            )))
        }
    }

    func selectAudioTrack(id: Int) {
        engine.selectAudioTrack(index: id)
        selectedAudioTrackID = id
        audioTracks = audioTracks.map { $0.selected($0.id == id) }
    }

    /// The rebuild keeps the selected audio track (the engine carries the
    /// session's pick through it) and replays the session's other options.
    /// `objectAudioRendering` is a field AetherEngine lets a correction change
    /// (AE#460). Called right after load, at the position it mounted, or on
    /// an audio switch that needs another rendering.
    func setSpatialAudio(_ rendering: SpatialAudioRendering) async throws {
        guard rendering != spatialAudio else { return }
        let engineRendering = Self.engineRendering(rendering)
        try await engine.reloadAtCurrentPosition { $0.objectAudioRendering = engineRendering }
        spatialAudio = rendering
        spatialBedRoute = currentSpatialBedRoute()
    }

    func setNightAudio(_ on: Bool) {
        engine.setAudioShaping(Self.nightAudioShaping(on))
    }

    // MARK: Spatial Audio across a route change

    /// What decides the form of a rendered bed: AetherEngine's `.render`
    /// picks APAC while an AirPlay port is in the route and PCM otherwise, at
    /// load only. `isExternalPlayback` marks the video itself AirPlayed to a
    /// TV, an edge AetherEngine reloads the session on by itself.
    struct SpatialBedRoute: Equatable {
        var isAirPlay: Bool
        var isExternalPlayback: Bool
    }

    /// The same test AetherEngine's internal `SpatialBedFormat.forRoute` makes.
    nonisolated static func routeIsAirPlay(_ ports: [AVAudioSession.Port]) -> Bool {
        ports.contains(.airPlay)
    }

    /// Whether the bed chosen at load is the wrong form for the route now.
    /// Skipped across an external-playback edge in either direction: the
    /// engine's own AirPlay reload re-chooses the bed, and a second reload
    /// would race it.
    nonisolated static func spatialBedNeedsRebuild(
        rendering: SpatialAudioRendering, chosenFor: SpatialBedRoute?, now: SpatialBedRoute
    ) -> Bool {
        guard rendering != .off, let chosenFor else { return false }
        guard !chosenFor.isExternalPlayback, !now.isExternalPlayback else { return false }
        return chosenFor.isAirPlay != now.isAirPlay
    }

    private func currentSpatialBedRoute() -> SpatialBedRoute {
        SpatialBedRoute(
            isAirPlay: Self.routeIsAirPlay(AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)),
            isExternalPlayback: engine.currentAVPlayer?.isExternalPlaybackActive ?? false
        )
    }

    /// Choosing a HomePod mid-film (Control Center, or the Apple TV's audio
    /// menu) leaves a PCM bed going to AirPlay, where it arrived as stereo;
    /// leaving AirPlay keeps a lossy APAC bed where PCM would do. Either way
    /// the session is rebuilt where it is, and `.render` re-chooses.
    private func observeAudioRoute() {
        audioRouteObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rebuildSpatialBedIfTheRouteChanged()
            }
        }
    }

    private func rebuildSpatialBedIfTheRouteChanged() {
        let now = currentSpatialBedRoute()
        let needsRebuild = Self.spatialBedNeedsRebuild(rendering: spatialAudio, chosenFor: spatialBedRoute, now: now)
        // Not rebuilding, record the route anyway: after an external-playback
        // edge, the engine's own reload has chosen for it.
        guard needsRebuild else {
            if spatialBedRoute != nil { spatialBedRoute = now }
            return
        }
        // One rebuild at a time; a background recovery reloads with the route
        // as it is and records it.
        guard spatialBedRebuildTask == nil, sessionRecoveryTask == nil else { return }
        spatialBedRoute = now
        Self.logger.info("Audio route \(now.isAirPlay ? "gained" : "lost") AirPlay: rebuilding the Spatial Audio bed")
        // Mounted in the state it was in, as `recoverSessionIfNeeded` does:
        // pausing an autoplaying rebuild wedges the native route.
        let playing = engine.state == .playing
        let anchor = engine.currentTime
        spatialBedRebuildTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.spatialBedRebuildTask = nil }
            do {
                try await self.engine.reloadAtCurrentPosition { $0.autoplay = playing }
            } catch {
                if case AetherEngineError.sessionNotReloadable = error { return }
                if Task.isCancelled { return }
                self.onStateChange?(.failed(PlaybackFailure(
                    message: String(localized: "Playback couldn't continue after the audio output changed.")
                )))
                return
            }
            if !playing, anchor > 0 {
                self.pausedRebuildAnchor = anchor
                self.onTimeUpdate?(anchor, self.engine.duration)
            }
        }
    }

    func setAudioOffset(_ seconds: TimeInterval) {
        guard isAudioOffsetAvailable else { return }
        engine.setAudioDelay(seconds)
    }

    func selectSubtitleTrack(id: Int?) {
        selectedSubtitleTrackID = id
        if let id {
            engine.selectSubtitleTrack(index: id)
        } else {
            engine.clearSubtitle()
        }
        subtitleTracks = subtitleTracks.map { $0.selected($0.id == id) }
    }

    func makeSurface() -> AnyView {
        AnyView(AetherPlayerSurface(engine: engine))
    }

    // MARK: - Picture in Picture

    func startPictureInPicture() { pipController?.startPictureInPicture() }
    func stopPictureInPicture() { pipController?.stopPictureInPicture() }

    /// Rebuilds `pipController` around the current `engine.nativePlayerLayer`,
    /// from the `engine.$currentAVPlayer` subscription. The old controller is
    /// dropped: AVKit tolerates one going out of scope mid-session, and a
    /// `playerLayer`-based controller has no swap-the-layer API.
    ///
    /// A same-host reload can re-emit `$currentAVPlayer` while a PiP window is
    /// up, so an outgoing mid-session controller needs
    /// `handlePictureInPictureDidStop()`'s cleanup mirrored first. AVKit never
    /// calls `didStopPictureInPicture` on a controller the host dropped, so
    /// nothing else would reset `engine.pictureInPictureActive`.
    private func updatePictureInPictureController() {
        if pipController?.isPictureInPictureActive == true {
            handlePictureInPictureDidStop()
        }
        pipPossibleObservation = nil
        pipController = nil
        onPictureInPicturePossibleChange?(false)

        guard let layer = engine.nativePlayerLayer, AVPictureInPictureController.isPictureInPictureSupported() else {
            return
        }
        let controller = AVPictureInPictureController(playerLayer: layer)
        controller?.delegate = pipDelegateProxy
        // Auto-starts PiP when the app backgrounds mid-playback, with no
        // scene-phase observing needed anywhere in the app.
        #if os(iOS)
        controller?.canStartPictureInPictureAutomaticallyFromInline = true
        #endif
        pipController = controller
        pipPossibleObservation = controller?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, change in
            let possible = change.newValue ?? false
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.onPictureInPicturePossibleChange?(possible)
                }
            }
        }
    }

    func setNativeSubtitleRendering(_ active: Bool) {
        engine.setNativeSubtitleRendering(active)
    }

    func setNativeSubtitleCapture(_ active: Bool) {
        nativeSubtitleCaptureRequested = active
        updateLegibleCueTap()
    }

    /// Attaches, moves or removes `legibleCueTap` to match the request, the
    /// current item and PiP.
    ///
    /// Selecting the track already selected its rendition (AetherEngine's
    /// #316), and it stays selected: deselecting it is exactly what stops AVKit
    /// timing it. The one exception is a brief deselect while attaching, below.
    /// In PiP the tap comes off, so AVKit draws the selected rendition itself.
    private func updateLegibleCueTap() {
        let item = engine.currentAVPlayerItem
        let wanted = nativeSubtitleCaptureRequested && !engine.pictureInPictureActive ? item : nil
        if let wanted, legibleCueTap?.item === wanted || legibleCueTapAttachingItem === wanted { return }
        legibleCueTapAttachTask?.cancel()
        legibleCueTapAttachTask = nil
        legibleCueTapAttachingItem = nil
        legibleCueTap?.detach()
        legibleCueTap = nil
        guard let wanted else { return }
        legibleCueTapAttachingItem = wanted
        legibleCueTapAttachTask = Task { @MainActor [weak self] in
            // A line AVPlayer is drawing when an output suppresses its rendering
            // stays on screen for good: suppression stops the caption layer
            // repainting, so nothing afterwards clears it — not even a
            // deselect. Seen on device about half the time a styled track was
            // reselected mid-film, whenever the rendition got to draw a line
            // before the script landed. So the rendition comes off first, and
            // goes back on only once the output is attached.
            let group = try? await wanted.asset.loadMediaSelectionGroup(for: .legible)
            let option = group.flatMap { wanted.currentMediaSelection.selectedMediaOption(in: $0) }
            if let group, option != nil {
                wanted.select(nil, in: group)
                // Time for the caption layer to repaint empty. No API reports
                // it, and a frame or two is all it takes; this is several.
                try? await Task.sleep(for: Self.captionClearDelay)
            }
            guard let self else { return }
            guard !Task.isCancelled else {
                // Cancelled by PiP starting, which wants the rendition drawn;
                // anything else that cancels (another track, subtitles off)
                // has made its own selection, which this must not undo.
                if self.nativeSubtitleCaptureRequested, let group, let option {
                    wanted.select(option, in: group)
                }
                return
            }
            self.legibleCueTapAttachingItem = nil
            self.legibleCueTap = LegibleCueTap(item: wanted)
            if let group, let option {
                wanted.select(option, in: group)
            }
        }
    }

    /// `engine.pictureInPictureActive` drives AetherEngine's background
    /// keepalive policy. This is the only place that sets it, kept in lockstep
    /// with AVKit rather than inferred.
    ///
    /// `setNativeSubtitleRendering(true)` hands the selected subtitle track to
    /// AVKit as a native WebVTT rendition, since the app's own
    /// `SubtitleOverlayView` isn't visible inside the captured layer.
    ///
    /// While capture is requested the rendition is already selected, so taking
    /// the tap off is all it takes. `setNativeSubtitleRendering` isn't called
    /// then: its `false` on the way out would deselect the rendition the tap
    /// needs.
    fileprivate func handlePictureInPictureDidStart() {
        engine.pictureInPictureActive = true
        if nativeSubtitleCaptureRequested {
            updateLegibleCueTap()
        } else {
            engine.setNativeSubtitleRendering(true)
        }
        onPictureInPictureActiveChange?(true)
    }

    /// Mirrors `handlePictureInPictureDidStart`, deselecting the native
    /// rendition so an in-app frame doesn't draw the app's overlay cues on top
    /// of AVKit's burned-in ones.
    fileprivate func handlePictureInPictureDidStop() {
        engine.pictureInPictureActive = false
        if nativeSubtitleCaptureRequested {
            updateLegibleCueTap()
        } else {
            engine.setNativeSubtitleRendering(false)
        }
        onPictureInPictureActiveChange?(false)
    }

    /// Logged only: PiP failing to start isn't fatal to in-app playback, the
    /// reset below is enough recovery, and the button self-disables via
    /// `onPictureInPicturePossibleChange`.
    fileprivate func handlePictureInPictureFailedToStart(_ error: Error) {
        Self.logger.error("Picture in Picture failed to start: \(error.localizedDescription, privacy: .public)")
        onPictureInPictureActiveChange?(false)
    }

    // MARK: - Now Playing

    func setNowPlayingInfo(title: String, subtitle: String?, artwork: UIImage?) {
        // Under an AVPlayerViewController host AVKit owns Now Playing, read
        // from the item's `externalMetadata`; the engine replays what's staged
        // onto every item it makes, so staging before `load()` reaches AVKit's
        // first read (M6, after Sodalite).
        guard engine.ownsVideoNowPlayingSession else {
            avKitNowPlaying.stage(NowPlayingMetadata.externalMetadata(title: title, subtitle: subtitle, artwork: artwork))
            return
        }
        var info: [String: Any] = [MPMediaItemPropertyTitle: title]
        info[MPMediaItemPropertyArtist] = subtitle
        if let artwork {
            info[MPMediaItemPropertyArtwork] = Self.makeArtwork(artwork)
        }
        engine.setVideoNowPlayingInfo(info)
    }

    /// Same signal: a new AVPlayer needs its own observation. Only under an
    /// AVPlayerViewController host, whose Now Playing is AVKit's.
    private func observeTimeControlForNowPlaying() {
        timeControlObservation = nil
        guard !engine.ownsVideoNowPlayingSession, let player = engine.currentAVPlayer else { return }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor in self?.avKitNowPlaying.timeControlStatusChanged(status) }
        }
    }

    /// `nonisolated` to avoid a crash. MediaPlayer calls
    /// `MPMediaItemArtwork`'s request handler off-main, from its own
    /// Now-Playing serialization, to render the JPEG for Control Center. A
    /// closure literal written inside `setNowPlayingInfo` would infer
    /// `@MainActor` from that enclosing context — despite a declared type of
    /// plain `(CGSize) -> UIImage` — and Swift's runtime isolation check then
    /// traps on the first call. Defined in a `nonisolated` function, the
    /// closure has no isolation to inherit and runs on the caller's thread.
    private nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    /// Registers play/pause/skip against `engine.videoNowPlayingSession`'s
    /// `remoteCommandCenter`, required once `ownsVideoNowPlayingSession` is set:
    /// owning the session makes the host responsible for wiring commands, and
    /// the session's auto-published elapsed/rate/duration covers info only.
    ///
    /// `removeTarget(nil)` before each `addTarget` stops handlers stacking if
    /// this runs again against a still-live command center, which a same-host
    /// reload can cause.
    ///
    /// The 10s skip intervals match the in-app transport controls, and the
    /// software route's (`remoteSkipInterval`, 10s by default), so Control
    /// Center behaves the same as the app on either route.
    private func updateNowPlayingCommands() {
        guard let center = engine.videoNowPlayingSession?.remoteCommandCenter else { return }

        center.playCommand.removeTarget(nil)
        center.playCommand.addTarget { [weak self] _ in
            self?.engine.play()
            return .success
        }

        center.pauseCommand.removeTarget(nil)
        center.pauseCommand.addTarget { [weak self] _ in
            self?.engine.pause()
            return .success
        }

        center.togglePlayPauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.engine.togglePlayPause()
            return .success
        }

        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.removeTarget(nil)
        center.skipBackwardCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            let target = max(0, engine.currentTime - 10)
            Task { await self.engine.seek(to: target) }
            return .success
        }

        center.skipForwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.removeTarget(nil)
        center.skipForwardCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            let target = min(engine.duration, engine.currentTime + 10)
            Task { await self.engine.seek(to: target) }
            return .success
        }

        center.changePlaybackPositionCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { await self.engine.seek(to: event.positionTime) }
            return .success
        }
    }

    // MARK: - Bridging

    private static func makeExternalSubtitleTrack(_ source: ExternalSubtitleSource) -> ExternalSubtitleTrack {
        ExternalSubtitleTrack(
            url: source.url,
            name: source.name,
            language: source.language,
            isForced: source.isForced,
            isHearingImpaired: source.isHearingImpaired,
            isDefault: source.isDefault,
            formatHint: source.formatHint
        )
    }

    /// The chip's label: only a range the panel has confirmed, so a tvOS
    /// panel that hasn't yet proven HDR shows nothing rather than a guess, as
    /// `videoFormat` did (DionysusTV/CLAUDE.md, "HDR and audio").
    nonisolated static func describe(_ state: VideoDynamicRangeState) -> String? {
        guard case .confirmed(let format) = state else { return nil }
        return describe(format)
    }

    /// Playback Stats' Displayed Color: what the route puts on the display,
    /// and whether the panel has confirmed it yet.
    nonisolated static func describeDisplayedColor(_ state: VideoDynamicRangeState) -> String {
        switch state {
        case .confirmed(let format): return describeColorFormat(format, dvProfile: nil)
        case .unconfirmedSent(let format): return "\(describeColorFormat(format, dvProfile: nil)) (unconfirmed)"
        }
    }

    private nonisolated static func describe(_ format: VideoFormat) -> String? {
        switch format {
        case .sdr: return nil
        case .hdr10: return "HDR10"
        case .hdr10Plus: return "HDR10+"
        case .dolbyVision: return "Dolby Vision"
        case .hlg: return "HLG"
        }
    }

    /// `describe(_:)`'s cases for `PlaybackStats` rather than the scrubber
    /// badge: always returns a label, including "SDR" where `describe(_:)`
    /// returns `nil`, and folds in the Dolby Vision profile number when known.
    ///
    /// A Profile 7 source rewritten to 8.1 for the panel reads "Dolby Vision
    /// (Profile 7 → 8.1)": `sourceDVProfile` keeps 7, and the rewrite discards
    /// the enhancement layer, which is worth seeing next to the Enhancement
    /// Layer row.
    private nonisolated static func describeColorFormat(
        _ format: VideoFormat, dvProfile: Int?, conversion: DolbyVisionConversion? = nil
    ) -> String {
        switch format {
        case .sdr: return "SDR"
        case .hdr10: return "HDR10"
        case .hdr10Plus: return "HDR10+"
        case .dolbyVision:
            guard let dvProfile else { return "Dolby Vision" }
            switch conversion {
            case .profile7ToProfile81: return "Dolby Vision (Profile \(dvProfile) → 8.1)"
            case nil: return "Dolby Vision (Profile \(dvProfile))"
            }
        case .hlg: return "HLG"
        }
    }

    /// "12.3 Mbps (avg 10.1)". The average is a mean over the seconds the
    /// session spent consuming media, so a pause doesn't drag it down.
    private static func describeLiveBitrate(_ telemetry: LiveTelemetry) -> String? {
        switch (telemetry.instantBitrateMbps, telemetry.averageBitrateMbps) {
        case let (instant?, average?): return String(format: "%.1f Mbps (avg %.1f)", instant, average)
        case let (instant?, nil): return String(format: "%.1f Mbps", instant)
        case let (nil, average?): return String(format: "avg %.1f Mbps", average)
        case (nil, nil): return nil
        }
    }

    /// "0 dropped" on the native routes, where AVPlayer's access log counts
    /// dropped frames but nothing measures a rendered rate;
    /// "23.9 fps · 0 dropped" on the software route, which measures both.
    private static func describeFrames(_ telemetry: LiveTelemetry) -> String? {
        let fps = telemetry.observedFps.map { String(format: "%.1f fps", $0) }
        let dropped = telemetry.droppedFrameCount.map { "\($0) dropped" }
        let parts = [fps, dropped].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func formatBitrate(_ bitsPerSecond: Int64) -> String {
        String(format: "%.1f Mbps", Double(bitsPerSecond) / 1_000_000)
    }

    /// `rawValue.capitalized` mangles the camelCase cases ("remoteBypass" →
    /// "Remotebypass"), so each is spelled out.
    private static func describeVideoRoute(_ route: VideoRoute) -> String {
        switch route {
        case .none: return "None"
        case .remoteBypass: return "Remote Bypass"
        case .loopback: return "Loopback"
        case .software: return "Software"
        case .audio: return "Audio"
        }
    }

    /// `stats.bufferedSeconds`: how far ahead of the playhead the media is
    /// already held.
    ///
    /// - Native: prefers `loadedAhead` (the AVPlayerItem's `loadedTimeRanges`):
    ///   on the `nativeRemoteHLS` route `bufferedPosition` sits permanently at
    ///   `sourceTime`, reading as a constant "Buffered: 0.0s". That route has no
    ///   local segment cache for its clock to measure (AVPlayer buffers against
    ///   the origin itself), which is why `LoadOptions.forwardBufferSegments` is
    ///   documented as ignored there. Falls back to the `bufferedPosition` diff
    ///   when no AVPlayerItem exists.
    /// - Software: `bufferedPosition` is the end of the engine's compressed
    ///   packet cache on `currentTime`'s axis (`SoftwareBufferFrontier`), so the
    ///   diff is the read-ahead. It once tracked the playhead, which is why this
    ///   was native-only and the Simulator, whose sessions run here, read N/A.
    /// - Anything else (audio only, between sessions) has no read-ahead to show.
    nonisolated static func bufferedAheadSeconds(
        backend: PlaybackBackend, loadedAhead: Double?, bufferedPosition: Double, sourceTime: Double, currentTime: Double
    ) -> Double? {
        switch backend {
        case .native: return loadedAhead ?? max(0, bufferedPosition - sourceTime)
        case .software: return max(0, bufferedPosition - currentTime)
        default: return nil
        }
    }

    /// `stats.bufferedBytes`: the bytes cached ahead of the playhead (AE 7.45.0).
    /// `liveTelemetry.cachedBytes`, read before, is the whole cache, which also
    /// keeps segments already watched. Only the loopback has a segment cache;
    /// a server transcode reports `.unsupported` (AVPlayer buffers against the
    /// origin) and the software path `.inactive`, so both read `nil`.
    nonisolated static func forwardCacheBytes(_ status: SessionCacheStatus) -> Int64? {
        guard status.route == .loopbackFMP4, status.capability == .active else { return nil }
        return Int64(status.currentForwardBytes)
    }

    /// `stats.bufferedSeconds`' route-agnostic path. Reports how far ahead the
    /// far edge of the loaded range containing the playhead sits, falling back
    /// to the last range when none contains it exactly — a boundary can land on
    /// the playhead to floating-point precision.
    private static func bufferedAheadSeconds(item: AVPlayerItem, currentTime: Double) -> Double? {
        let ranges = item.loadedTimeRanges.map(\.timeRangeValue)
        let range = ranges.first { range in
            let start = range.start.seconds
            let end = (range.start + range.duration).seconds
            return currentTime >= start && currentTime <= end
        } ?? ranges.last
        guard let range else { return nil }
        let end = (range.start + range.duration).seconds
        guard end.isFinite else { return nil }
        return max(0, end - currentTime)
    }

    /// The Stats-for-Nerds label for `TrackInfo.channels`, a plain count.
    /// `isAtmos` takes priority over the raw count, as AetherEngine recommends:
    /// surface "Atmos" rather than the bed channel count.
    private static func describeChannels(_ track: TrackInfo?) -> String? {
        guard let track, track.channels > 0 else { return nil }
        if track.isAtmos { return "Atmos" }
        switch track.channels {
        case 1: return "1.0"
        case 2: return "2.0"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(track.channels)ch"
        }
    }

    private static func normalize(
        _ tracks: [TrackInfo], kind: PlaybackTrack.Kind, selectedID: Int?,
        knownAtmosAudioTrackIndices: Set<Int> = []
    ) -> [PlaybackTrack] {
        tracks.map { track in
            // Threaded through both `title(for:)` and `metadataLabel(for:)`:
            // the latter needs to know whether the former will show the
            // provided name instead of the language, so it can put the
            // language back on the metadata line.
            let providedName = descriptiveName(track)
            return PlaybackTrack(
                id: track.id,
                kind: kind,
                title: title(for: track, providedName: providedName),
                metadata: metadataLabel(
                    for: track, kind: kind, providedName: providedName,
                    knownAtmosAudioTrackIndices: knownAtmosAudioTrackIndices
                ),
                isSelected: track.id == selectedID,
                codec: track.codec,
                isExternal: track.isExternal
            )
        }
    }

    /// The row's main line: `providedName` when `track.name` is a descriptive
    /// title ("Director's Commentary"), else a friendly name from
    /// `track.language`. Muxers commonly set `name` to a bare echo of the
    /// language ("ENG", "ENG (srt)"), which `descriptiveName(_:)` filters out so
    /// this falls through to the language name.
    private static func title(for track: TrackInfo, providedName: String?) -> String {
        if let providedName { return providedName }
        if let language = track.language, let friendly = friendlyLanguageName(language) { return friendly }
        if !track.name.isEmpty { return track.name }
        return String(localized: "Track \(track.id)")
    }

    /// `nil` when `track.name` is empty, or when — after stripping a trailing
    /// parenthetical like the "(srt)" in "ENG (srt)" — it is just the language
    /// code or its friendly name in different casing. Returned verbatim only
    /// for a name carrying information beyond the language.
    private static func descriptiveName(_ track: TrackInfo) -> String? {
        guard !track.name.isEmpty else { return nil }
        guard let language = track.language, !language.isEmpty else { return track.name }
        let stripped = track.name
            .replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if stripped.caseInsensitiveCompare(language) == .orderedSame { return nil }
        if let friendly = friendlyLanguageName(language), stripped.caseInsensitiveCompare(friendly) == .orderedSame {
            return nil
        }
        return track.name
    }

    private static func friendlyLanguageName(_ languageCode: String) -> String? {
        Locale.current.localizedString(forIdentifier: languageCode)
    }

    /// The row's secondary line: the applicable flags in fixed order,
    /// dot-joined. `nil` when none apply, so `selectionRow` shows a single-line
    /// row rather than an empty second one.
    ///
    /// A non-nil `providedName` means `title(for:providedName:)` will show it
    /// instead of the language, which would then appear nowhere on the row, so
    /// the language leads the flag list — "English · Commentary" under
    /// "Director's Commentary".
    ///
    /// Audio tracks also get format, an "Atmos" flag, and channel layout after
    /// the language and ahead of the boolean flags. None apply to subtitles,
    /// hence the `kind` gate.
    ///
    /// "Atmos" is additive to `audioFormatLabel` rather than replacing it: a
    /// Dolby Digital Plus/Atmos track is a DD+ track first, the way the file's
    /// own title reads "Dolby Digital Plus Atmos". Its source is `track.isAtmos`
    /// or `knownAtmosAudioTrackIndices`, forwarded from Jellyfin's
    /// `MediaStream.audioSpatialFormat` at load.
    private static func metadataLabel(
        for track: TrackInfo, kind: PlaybackTrack.Kind, providedName: String?,
        knownAtmosAudioTrackIndices: Set<Int>
    ) -> String? {
        var flags: [String] = []
        if providedName != nil, let language = track.language, let friendly = friendlyLanguageName(language) {
            flags.append(friendly)
        }
        if kind == .audio {
            if let format = audioFormatLabel(for: track) { flags.append(format) }
            if track.isAtmos || knownAtmosAudioTrackIndices.contains(track.id) { flags.append("Atmos") }
            if let channels = channelsLabel(for: track) { flags.append(channels) }
        }
        if track.isDefault { flags.append(String(localized: "Default")) }
        if track.isForced { flags.append(String(localized: "Forced")) }
        if track.isHearingImpaired { flags.append(String(localized: "Hearing Impaired")) }
        if track.isCommentary { flags.append(String(localized: "Commentary")) }
        if track.isExternal { flags.append(String(localized: "External")) }
        return flags.isEmpty ? nil : flags.joined(separator: " \u{00B7} ")
    }

    /// The metadata line's audio-format entry: the codec family, in the same
    /// shorthand `MediaItem.metadataBadges` uses for the Details tab. Unlike
    /// that badge, which reads server-side `MediaStream.profile` and can tell
    /// DTS-HD from core DTS, `TrackInfo.codec` carries no profile, so every
    /// DTS-family track reads as plain "DTS". `nil` for a codec with no
    /// established shorthand, rather than a raw libavcodec name.
    ///
    /// Does not special-case `track.isAtmos`; `metadataLabel` appends "Atmos"
    /// separately. Returning "Dolby Atmos" in place of the codec would lose
    /// real information: DD+/Atmos and TrueHD/Atmos both carry Atmos but are
    /// not interchangeable, TrueHD's lossless core being the better carrier.
    ///
    /// `"dca"` matches DTS because `Demuxer.trackInfo(from:)` takes `codec`
    /// from the FFmpeg decoder's registered name rather than the codec's
    /// canonical short name, and FFmpeg registers its DTS decoder as `dca`.
    /// `"dts"` remains for the case where no decoder is built and the
    /// codec-descriptor name is used.
    private static func audioFormatLabel(for track: TrackInfo) -> String? {
        switch track.codec.lowercased() {
        case "ac3": return "DD"
        case "eac3": return "DD+"
        case "truehd": return "Dolby TrueHD"
        case "dts", "dca": return "DTS"
        case "aac": return "AAC"
        case "flac": return "FLAC"
        case "mp3": return "MP3"
        case "opus": return "Opus"
        case "vorbis": return "Vorbis"
        default:
            return track.codec.hasPrefix("pcm") ? "PCM" : nil
        }
    }

    /// The metadata line's channel layout, in friendlier labels
    /// ("Mono"/"Stereo") than `describeChannels`' denser diagnostics readout
    /// ("1.0"/"2.0"). Does not collapse to "Atmos" the way that one does:
    /// `audioFormatLabel` surfaces it, and the bed channel count is still
    /// useful alongside.
    private static func channelsLabel(for track: TrackInfo) -> String? {
        guard track.channels > 0 else { return nil }
        switch track.channels {
        case 1: return String(localized: "Mono")
        case 2: return String(localized: "Stereo")
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(track.channels)ch"
        }
    }

    private static func normalize(_ cue: SubtitleCue) -> SubtitleCueDisplay {
        SubtitleCueDisplay(
            id: cue.id,
            startTime: cue.startTime,
            endTime: cue.endTime,
            body: normalize(cue.body),
            placement: cue.placement.map { SubtitleCueDisplay.Placement(alignment: $0.alignment, position: $0.position) }
        )
    }

    private static func normalize(_ body: SubtitleCue.Body) -> SubtitleCueDisplay.Body {
        switch body {
        case .text(let string):
            return .text(string)
        case .richText(let runs):
            return .richText(runs.map(normalize))
        case .image(let image):
            return .image(image.cgImage, rect: image.position, canvasSize: image.canvasSize)
        }
    }

    private static func normalize(_ run: SubtitleTextRun) -> SubtitleCueDisplay.Run {
        SubtitleCueDisplay.Run(
            text: run.text,
            color: run.color.map { Color(red: Double($0.r) / 255, green: Double($0.g) / 255, blue: Double($0.b) / 255) },
            isBold: run.isBold,
            isItalic: run.isItalic,
            isUnderlined: run.isUnderlined,
            isStruckThrough: run.isStruckThrough
        )
    }
}

// MARK: - Legible output

/// An `AVPlayerItemLegibleOutput` on one item whose only job is
/// `suppressesPlayerRendering`: AVPlayer stops drawing the selected rendition
/// while it stays selected, so AetherEngine's own output can keep timing it.
/// See `AetherPlaybackEngine.setNativeSubtitleCapture`.
@MainActor
private final class LegibleCueTap {
    private(set) weak var item: AVPlayerItem?
    private let output = AVPlayerItemLegibleOutput()

    init(item: AVPlayerItem) {
        self.item = item
        output.suppressesPlayerRendering = true
        item.add(output)
    }

    func detach() {
        item?.remove(output)
    }
}

// MARK: - AVPictureInPictureControllerDelegate

/// Pure forwarding to `AetherPlaybackEngine.handlePictureInPicture...`. See
/// `AetherPlaybackEngine.pipDelegateProxy` for why this is a separate object.
@MainActor
private final class PictureInPictureDelegateProxy: NSObject, @MainActor AVPictureInPictureControllerDelegate {
    weak var engine: AetherPlaybackEngine?

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        engine?.handlePictureInPictureDidStart()
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        engine?.handlePictureInPictureDidStop()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error
    ) {
        engine?.handlePictureInPictureFailedToStart(error)
    }

    /// `PlayerView` is never dismissed to start PiP — the button shows a
    /// placeholder over the still-presented player — so there is nothing to
    /// re-present.
    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}
