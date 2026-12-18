import Foundation

/// The transport's icons, left to right.
enum TVPlayerIcon: CaseIterable, Equatable {
    case chapters, audio, subtitles, stats

    /// Fixed, unlocalized: identifiers and the focus marker use it.
    var id: String {
        switch self {
        case .chapters: "chapters"
        case .audio: "audio"
        case .subtitles: "subtitles"
        case .stats: "stats"
        }
    }
}

/// The swipe-down panel's tabs, left to right. Stats is not one: it is a
/// toggle on its icon (Benjamin, 2026-10-06).
/// A row of the Audio tab: a track, or one of the offset rows after them.
enum TVAudioPanelRow: Equatable {
    case track(Int), offset, scope, reset
}

/// The Night tab's two levels, each a row.
enum TVNightLevel: CaseIterable, Equatable {
    case volume, brightness

    /// Fixed, unlocalized: identifiers use it.
    var id: String { self == .volume ? "volume" : "brightness" }
}

/// A level row's controls, left to right: `[0%] [−] value [+] [100%]`. The
/// value between − and + isn't a stop (Benjamin, 2026-11-16).
enum TVNightLevelControl: CaseIterable, Equatable {
    case min, decrease, increase, max

    /// Fixed, unlocalized: identifiers use it.
    var id: String {
        switch self {
        case .min: "min"
        case .decrease: "decrease"
        case .increase: "increase"
        case .max: "max"
        }
    }
}

/// A focus stop on the Night tab. Four rows (Night Mode, Night Audio, Volume
/// Limit, Brightness); a level row is four stops, numbered on from the
/// switches as the Audio tab numbers its offset rows on from the tracks.
enum TVNightPanelRow: Equatable {
    case nightMode, nightAudio
    case level(TVNightLevel, TVNightLevelControl)

    /// Every stop in `Panel.Focus.content` order.
    static let all: [TVNightPanelRow] = [.nightMode, .nightAudio]
        + TVNightLevel.allCases.flatMap { level in TVNightLevelControl.allCases.map { .level(level, $0) } }
}

enum TVPanelTab: CaseIterable, Equatable {
    /// Episodes between Subtitles and Night (Benjamin, 2026-12-17).
    case info, chapters, audio, subtitles, episodes, night

    var id: String {
        switch self {
        case .info: "info"
        case .chapters: "chapters"
        case .audio: "audio"
        case .subtitles: "subtitles"
        case .episodes: "episodes"
        case .night: "night"
        }
    }

    /// Audio, Subtitles and Night are vertical lists; Chapters and Episodes
    /// are rails.
    var isList: Bool { self == .audio || self == .subtitles || self == .night }
}

enum TVDirection: Equatable {
    case left, right

    var sign: Double { self == .left ? -1 : 1 }
    var step: Int { self == .left ? -1 : 1 }
}

enum TVNextUpButton: Equatable {
    case playNow, close
}

/// What one of the accessible transport's focusable controls asked for
/// (M5). The focus engine has already moved and selected, so these say
/// what to do, not which press happened.
enum TVPlayerControl: Equatable {
    case playPause
    case skip(TVDirection)
    /// Opens the panel on this tab, or switches to it while open.
    case openPanel(TVPanelTab)
    case toggleStats
    /// A row of the open panel's tab: Restart, a chapter, a track.
    case panelRow(Int)
    case skipSegment
    case nextUp(TVNextUpButton)
    /// The hidden layer's Show Player Controls: Select, Up or Down.
    case showControls
    /// The accessible transport's adjustable panel rows (the audio offset,
    /// Night's Volume Limit and Brightness): swipe up is `.right`, swipe
    /// down `.left`.
    case adjustPanelRow(Int, TVDirection)
}

/// What the remote did, as the host reports it.
enum TVRemoteInput: Equatable {
    case select, playPause, menu, up, down
    /// Select held past `TVPlayerTiming.holdThreshold`, and let go. The tap
    /// (`.select`) may still follow the release; the model swallows it.
    case selectHoldBegan, selectHoldEnded
    /// Left or Right going down and coming up. The model tells a press
    /// (released within `TVPlayerTiming.holdThreshold`) from a hold.
    case arrowDown(TVDirection), arrowUp(TVDirection)
    /// A horizontal swipe `TVSwipeGate` committed to scrubbing: began, the
    /// travel since it began as a fraction of the surface's width, ended.
    case swipeBegan, swipeMoved(fraction: Double), swipeEnded
    /// One horizontal swipe where no free scrub is possible: it enters or
    /// steps a scan, or moves focus as an arrow press would.
    case swipeStep(TVDirection)
    /// A control of the accessible transport (`TVPlayerControl`).
    case control(TVPlayerControl)
    /// The model's clock. Holds, scans, fades and timeouts advance on it.
    case tick
}

/// What the host must do to the player (`TVPlayerCommandRunner`).
enum TVPlayerCommand: Equatable {
    case play, pause, togglePlayPause
    case seek(TimeInterval)
    /// A chapter mark, which must land on its target (`PlaybackEngine.seek(to:exact:)`).
    case seekExact(TimeInterval)
    case skipSegment(id: String)
    case playNext, dismissNextUp
    case selectAudio(id: Int), selectSubtitle(id: Int?)
    /// The Audio tab's offset rows (`AudioOffsetController`).
    case stepAudioOffset(Int), setAudioOffsetScope(AudioOffsetScope), resetAudioOffset
    /// The Night tab's rows (`NightModeController`), steps and levels in
    /// percent.
    case setNightMode(Bool), setNightAudio(Bool)
    case stepVolume(Int), setVolume(Int), stepBrightness(Int), setBrightness(Int)
    /// The Episodes tab (#33): a season tab taking focus, a pick, and Retry
    /// after a failed load.
    case selectEpisodeSeason(Int), playEpisode(id: String), retryEpisodes
    case close
}

/// The facts the model reads but never sets, snapshotted from
/// `PlayerViewModel` and the settings on every input
/// (`TVPlayerContext.init(viewModel:defaults:)`).
struct TVPlayerContext: Equatable {
    enum Playback: Equatable {
        case loading, playing, paused, ended, failed

        /// Nothing to act on while a title loads or after it failed: only
        /// Menu does anything then, and it closes the player.
        var acceptsInput: Bool { self != .loading && self != .failed }
    }

    struct SkipSegment: Equatable {
        var id: String
        var endSeconds: TimeInterval
    }

    var playback: Playback = .playing
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 0
    var chapterStarts: [TimeInterval] = []
    var audioTrackIDs: [Int] = []
    var selectedAudioIndex: Int?
    var subtitleTrackIDs: [Int] = []
    /// `nil` while subtitles are off.
    var selectedSubtitleIndex: Int?
    var statsButtonEnabled = false
    var chaptersInScrubber = true
    var skipSegment: SkipSegment?
    var nextUpSecondsRemaining: Int?
    var closesWhenPlaybackEnds = true
    /// The UI-test harness's `-UITestDisableControlAutoHide`.
    var autoHideDisabled = false
    /// VoiceOver or Switch Control is running, or the UI-test harness
    /// forces it: the focus engine drives the player (M5).
    var accessibleTransport = false
    /// The tracks' titles, for the accessible transport's announcements.
    var audioTrackTitles: [String] = []
    var subtitleTrackTitles: [String] = []

    struct AudioOffset: Equatable {
        var canDecrease: Bool
        var canIncrease: Bool
        var hasTitleOffset: Bool
        var scope: AudioOffsetScope
    }

    /// The Audio tab's offset rows; `nil` where the offset can't apply.
    var audioOffset: AudioOffset?

    /// Night Mode's settings, for the Night tab's rows.
    struct Night: Equatable {
        var isOn = false
        var nightAudio = true
        var volumePercent = 100
        var brightnessPercent = 100
    }

    var night = Night()

    /// The Episodes tab's facts (#33); `nil` when the session offers none.
    struct EpisodeList: Equatable {
        /// 0 for a single season, which shows no season tabs.
        var seasonCount: Int
        var selectedSeasonIndex: Int
        /// The season on show's episodes.
        var ids: [String]
        /// The playing episode's index in `ids`; `nil` in another season.
        var currentIndex: Int?
        var failed: Bool
    }

    var episodes: EpisodeList?

    /// The icons with something to do, so none is a dead stop.
    var availableIcons: [TVPlayerIcon] {
        TVPlayerIcon.allCases.filter { icon in
            switch icon {
            case .chapters: !chapterStarts.isEmpty
            case .audio: audioTrackIDs.count > 1
            case .subtitles: !subtitleTrackIDs.isEmpty
            case .stats: statsButtonEnabled
            }
        }
    }
}

/// Everything the player's UI is doing. The overlay draws from it; only the
/// reducer changes it.
struct TVPlayerInputState: Equatable {
    enum Chrome: Equatable { case hidden, transport }
    /// `skip` and `nextUp` are the bottom-right slot's Skip button and Next
    /// Up card, each its own stop above the icon row while the transport is
    /// up (Benjamin, 2026-10-07). Only one shows at a time.
    enum TransportFocus: Equatable { case scrubber, icon(TVPlayerIcon), skip, nextUp }

    struct HeldArrow: Equatable {
        var direction: TVDirection
        var pressedAt: TimeInterval
        var isHold = false
        /// The hold entered or stepped a scan, so its release does nothing.
        var actedAsScan = false
        /// When a hold on the audio offset row last stepped it.
        var lastRepeatAt: TimeInterval?
    }

    /// Native-style scanning (Benjamin, 2026-10-06): a level from -4 to 4,
    /// 0 holding the preview still. The picture stays paused; only the
    /// trickplay preview moves.
    struct Scan: Equatable {
        var level: Int
        var lastTickAt: TimeInterval
    }

    /// The glyph flashed mid-screen to confirm an action.
    struct Flash: Equatable {
        enum Kind: Equatable { case play, pause, skipBack, skipForward }
        var kind: Kind
        /// New for every action, so a repeat flashes again.
        var serial: Int
    }

    /// A scrub moves a preview, never playback, until it is committed.
    struct Scrub: Equatable {
        var previewTime: TimeInterval
        /// Whether the scrub paused playback, so cancelling resumes it.
        var resumesOnCancel: Bool
        /// The preview when the current swipe began.
        var swipeAnchor: TimeInterval?
        var scan: Scan?
    }

    /// The swipe-down panel: which tab, and whether focus is on the tabs or
    /// on a row of the tab's content.
    struct Panel: Equatable {
        enum Focus: Equatable { case tabs, content(Int) }
        var tab: TVPanelTab
        var focus: Focus
        var lastInputAt: TimeInterval
    }

    var chrome: Chrome = .transport
    var transportFocus: TransportFocus = .scrubber
    var lastInputAt: TimeInterval = 0
    var heldArrow: HeldArrow?
    var scrub: Scrub?
    var panel: Panel?
    var isStatsOn = false
    /// A skip button Menu hid while nothing else was up. It shows again with
    /// the transport (Benjamin, 2026-10-06).
    var hiddenSkipSegmentID: String?
    var nextUpFocus: TVNextUpButton = .playNow
    var hasRequestedAdvance = false
    /// When the Next Up count first read 0, so the card's last second plays
    /// out before the next item takes over (`TVPlayerTiming.nextUpFinalSecond`).
    var nextUpReachedZeroAt: TimeInterval?
    /// The playback the last tick saw, to catch a pause from outside the
    /// model (`tick`).
    var observedPlayback: TVPlayerContext.Playback?
    /// Our own Play/Pause asked for a pause, and flashed for it already.
    var awaitsOwnPause = false
    var hasRequestedClose = false
    var flash: Flash?
    /// Select held on a Night level's − or +, repeating its step.
    struct SelectHold: Equatable {
        var lastRepeatAt: TimeInterval
    }

    var selectHold: SelectHold?
    /// `nightHoldTick` ended the hold (the panel closed under it) while the
    /// press is still down: its release, whenever it comes, adds nothing.
    /// Cleared by that release (tap or hold's end), and by a new hold.
    var selectHoldCancelledByTick = false
    /// Until when a `.select` is the tap that ended a hold, and adds nothing.
    /// It expires, since a tap recognizer may not fire after a long press.
    var swallowsSelectUntil: TimeInterval?
}

/// The spec's timings (Benjamin, 2026-10-06), tuned against Infuse on the
/// Bedroom Apple TV (2026-10-08).
enum TVPlayerTiming {
    /// The transport fades this long after the last press (1.5 s under
    /// `-UITestShortPlayerTimers`, for journeys proving it doesn't fade).
    static var chromeFade: TimeInterval {
        #if DEBUG
        if UITestConfiguration.shortensPlayerTimers { return 1.5 }
        #endif
        return 4
    }
    static let holdThreshold: TimeInterval = 0.4
    static let skipInterval: TimeInterval = 10
    /// The panel closes after this long without a press.
    static let panelTimeout: TimeInterval = 10
    /// A held arrow on the audio offset row steps this often.
    static let offsetRepeatInterval: TimeInterval = 0.1
    /// Select held on a Night level's − or + steps this often, after
    /// `holdThreshold`, as `TVAudioOffsetPage`'s buttons do.
    static let selectRepeatInterval: TimeInterval = 0.1
    /// How long after a hold ends its own tap may still arrive.
    static let holdReleaseWindow: TimeInterval = 0.3
    /// Real-time multiples for scan levels 1 to 4. The native transport (as
    /// Infuse uses it) has four levels, its third about our 64x and its fourth
    /// faster (Benjamin, Bedroom Apple TV, 2026-10-08). Its count is the
    /// highest level.
    static let scanRates: [Double] = [8, 32, 64, 128]
    /// How long the Next Up card reads 0 before the next item plays. The
    /// count truncates, so 0 means up to a second remains, and the card's bar
    /// glides to empty over that second (`TVNextUpCard`): advancing as the
    /// count reached 0 cut the countdown off with its bar a second from the
    /// end and "1s" still showing (Benjamin, 2026-10-16).
    static let nextUpFinalSecond: TimeInterval = 1
}

/// How a swipe maps onto the title.
enum TVScrubMetrics {
    /// A swipe across the whole surface covers this fraction of the title.
    /// The native transport (Infuse) scales with length: ~5 min of a 119-min
    /// film, 35s of a 9:22 episode (Bedroom Apple TV, 2026-10-08).
    static let fullSwipeFractionOfDuration = 0.05
    /// A swipe's preview snaps to a chapter start this close, as a fraction
    /// of the title (43s of a 90-minute film).
    static let snapFractionOfDuration = 0.008
}

/// The player's remote as a pure reducer: a state, an input and a snapshot
/// of the player in; the new state and the commands for the host out.
///
/// The tvOS focus engine is not used in the player (Sodalite's approach):
/// the host's recognizers take every press and this decides what it means,
/// so a press can never land somewhere the focus engine chose instead.
enum TVPlayerInputModel {
    /// What an input means once a press has been told from a hold.
    enum Intent: Equatable {
        case select, playPause, menu, up, down
        case arrow(TVDirection)
        case holdBegan(TVDirection)
        case swipeBegan, swipeMoved(Double), swipeEnded
        case swipeStep(TVDirection)
    }

    static func reduce(
        _ state: inout TVPlayerInputState, _ input: TVRemoteInput, context: TVPlayerContext, now: TimeInterval
    ) -> [TVPlayerCommand] {
        if input == .tick { return tick(&state, context: context, now: now) }
        guard context.playback.acceptsInput else {
            state.heldArrow = nil
            state.selectHold = nil
            guard input == .menu else { return [] }
            // An audio switch rebuilds the session, reading as loading with
            // the Audio tab still open: Menu closes the tab first (M4 review).
            if state.panel != nil {
                state.panel = nil
                return []
            }
            return [.close]
        }
        state.lastInputAt = now
        state.panel?.lastInputAt = now
        if context.accessibleTransport {
            switch input {
            case .control(let control):
                return reduceControl(control, &state, context: context, now: now)
            case .menu:
                return accessibleMenu(&state)
            case .playPause:
                break
            default:
                // The focus engine moves and selects in this mode.
                return []
            }
        }
        let intent: Intent
        switch input {
        case .select:
            // The tap that ends a hold on a Night level's − or + adds no step
            // of its own, whichever of it and the hold's end comes first.
            if state.selectHold != nil {
                state.selectHold = nil
                return []
            }
            if state.selectHoldCancelledByTick {
                state.selectHoldCancelledByTick = false
                state.swallowsSelectUntil = nil
                return []
            }
            if let until = state.swallowsSelectUntil {
                state.swallowsSelectUntil = nil
                if now <= until { return [] }
            }
            intent = .select
        case .selectHoldBegan:
            return nightHoldBegan(&state, context: context, now: now)
        case .selectHoldEnded:
            if state.selectHoldCancelledByTick {
                state.selectHoldCancelledByTick = false
                state.swallowsSelectUntil = now + TVPlayerTiming.holdReleaseWindow
            } else if state.selectHold != nil {
                state.selectHold = nil
                state.swallowsSelectUntil = now + TVPlayerTiming.holdReleaseWindow
            }
            return []
        case .playPause: intent = .playPause
        case .menu: intent = .menu
        case .up: intent = .up
        case .down: intent = .down
        case .arrowDown(let direction):
            state.heldArrow = .init(direction: direction, pressedAt: now)
            return []
        case .arrowUp(let direction):
            guard let held = state.heldArrow, held.direction == direction else { return [] }
            state.heldArrow = nil
            // A hold that entered or stepped a scan has done its work; one
            // that didn't (an icon, the panel) counts as one press.
            if held.actedAsScan { return [] }
            intent = .arrow(direction)
        case .swipeBegan: intent = .swipeBegan
        case .swipeMoved(let fraction): intent = .swipeMoved(fraction)
        case .swipeEnded: intent = .swipeEnded
        case .swipeStep(let direction):
            // Where no scan can start or step, a swipe is an arrow press.
            intent = state.scrub != nil || scrubCanOpen(state, context: context) ? .swipeStep(direction) : .arrow(direction)
        case .tick, .control: return []
        }
        return dispatch(intent, &state, context: context, now: now)
    }

    /// Each concern in turn; the first that handles the intent wins.
    static func dispatch(
        _ intent: Intent, _ state: inout TVPlayerInputState, context: TVPlayerContext, now: TimeInterval
    ) -> [TVPlayerCommand] {
        if let commands = reduceScrub(intent, &state, context: context, now: now) { return commands }
        if let commands = reducePanel(intent, &state, context: context) { return commands }
        if let commands = reduceOverlays(intent, &state, context: context) { return commands }
        return reduceTransport(intent, &state, context: context, now: now)
    }

    // MARK: - Transport

    static func reduceTransport(
        _ intent: Intent, _ state: inout TVPlayerInputState, context: TVPlayerContext, now: TimeInterval
    ) -> [TVPlayerCommand] {
        let wasHidden = state.chrome == .hidden
        state.chrome = .transport
        switch intent {
        case .select:
            if case .icon(let icon) = state.transportFocus { return activate(icon, &state, context: context, now: now) }
            return togglePlayPause(&state, context: context)
        case .playPause:
            return togglePlayPause(&state, context: context)
        case .menu:
            if state.transportFocus != .scrubber {
                state.transportFocus = .scrubber
                return []
            }
            // Up, Back hides the transport rather than leaving; hidden, it
            // closes the player (Benjamin, 2026-10-16).
            if !wasHidden {
                state.chrome = .hidden
                return []
            }
            return [.close]
        case .up:
            guard !wasHidden else { return [] }
            let slot = slotFocus(state, context: context)
            switch state.transportFocus {
            case .scrubber:
                if let first = context.availableIcons.first {
                    state.transportFocus = .icon(first)
                } else if let slot {
                    state.transportFocus = slot
                }
            case .icon:
                if let slot { state.transportFocus = slot }
            case .skip, .nextUp:
                break
            }
            return []
        case .down:
            switch state.transportFocus {
            case .icon:
                state.transportFocus = .scrubber
            case .skip, .nextUp:
                // The rightmost icon sits beneath the slot.
                state.transportFocus = context.availableIcons.last.map { .icon($0) } ?? .scrubber
            case .scrubber:
                openPanel(.info, focus: .tabs, &state, now: now)
            }
            return []
        case .arrow(let direction):
            if state.transportFocus == .skip || state.transportFocus == .nextUp { return [] }
            if case .icon(let icon) = state.transportFocus {
                state.transportFocus = .icon(neighbour(of: icon, direction, in: context.availableIcons))
                return []
            }
            let commands = skip(direction, context: context)
            if !commands.isEmpty { flash(direction == .left ? .skipBack : .skipForward, &state) }
            return commands
        case .holdBegan, .swipeBegan, .swipeMoved, .swipeEnded, .swipeStep:
            return []
        }
    }

    static func activate(
        _ icon: TVPlayerIcon, _ state: inout TVPlayerInputState, context: TVPlayerContext, now: TimeInterval
    ) -> [TVPlayerCommand] {
        switch icon {
        case .stats: state.isStatsOn.toggle()
        case .chapters: openPanel(.chapters, focus: .content(defaultIndex(.chapters, context)), &state, now: now)
        case .audio: openPanel(.audio, focus: .content(defaultIndex(.audio, context)), &state, now: now)
        case .subtitles: openPanel(.subtitles, focus: .content(defaultIndex(.subtitles, context)), &state, now: now)
        }
        return []
    }

    static func togglePlayPause(_ state: inout TVPlayerInputState, context: TVPlayerContext) -> [TVPlayerCommand] {
        guard context.playback != .ended else { return [] }
        if context.playback == .playing { state.awaitsOwnPause = true }
        flash(context.playback == .playing ? .pause : .play, &state)
        return [.togglePlayPause]
    }

    static func flash(_ kind: TVPlayerInputState.Flash.Kind, _ state: inout TVPlayerInputState) {
        state.flash = .init(kind: kind, serial: (state.flash?.serial ?? 0) + 1)
    }

    /// The scrubber shows its knob while it has focus: transport up, no icon
    /// focused, no panel.
    static func scrubberHasFocus(_ state: TVPlayerInputState) -> Bool {
        state.chrome == .transport && state.transportFocus == .scrubber && state.panel == nil
    }

    static func neighbour(of icon: TVPlayerIcon, _ direction: TVDirection, in icons: [TVPlayerIcon]) -> TVPlayerIcon {
        guard let index = icons.firstIndex(of: icon) else { return icons.first ?? icon }
        let next = index + (direction == .left ? -1 : 1)
        return icons.indices.contains(next) ? icons[next] : icon
    }

    /// Review Focus 1: no duration, no seek. M1's `skip(by:)` seeked to 0.
    static func skip(_ direction: TVDirection, context: TVPlayerContext) -> [TVPlayerCommand] {
        guard context.duration > 0 else { return [] }
        return [.seek(clamp(context.currentTime + direction.sign * TVPlayerTiming.skipInterval, context))]
    }

    static func clamp(_ time: TimeInterval, _ context: TVPlayerContext) -> TimeInterval {
        min(max(time, 0), context.duration)
    }

    // MARK: - Clock

    static func tick(_ state: inout TVPlayerInputState, context: TVPlayerContext, now: TimeInterval) -> [TVPlayerCommand] {
        var commands: [TVPlayerCommand] = []
        if context.accessibleTransport {
            // Turned on mid-hold or mid-scrub (M5 review): nothing in this
            // mode ends either, so they end here, a scrub as Menu ends it.
            state.heldArrow = nil
            state.selectHold = nil
            if let scrub = state.scrub {
                state.scrub = nil
                if scrub.resumesOnCancel { commands.append(.play) }
            }
        }
        if var held = state.heldArrow, !held.isHold, context.playback.acceptsInput,
           now - held.pressedAt >= TVPlayerTiming.holdThreshold {
            held.isHold = true
            state.heldArrow = held
            commands += dispatch(.holdBegan(held.direction), &state, context: context, now: now)
        }
        if var held = state.heldArrow, held.isHold, let panel = state.panel, panel.tab == .audio,
           case .content(let index) = panel.focus, audioRow(at: index, context) == .offset,
           now - (held.lastRepeatAt ?? 0) >= TVPlayerTiming.offsetRepeatInterval {
            held.lastRepeatAt = now
            // Its release adds nothing, as a scan's doesn't.
            held.actedAsScan = true
            state.heldArrow = held
            state.panel?.lastInputAt = now
            commands += offsetStep(held.direction, context)
        }
        commands += nightHoldTick(&state, context: context, now: now)
        if var scrub = state.scrub, var scan = scrub.scan {
            let moved = scrub.previewTime + scanRate(level: scan.level) * (now - scan.lastTickAt)
            scrub.previewTime = clamp(moved, context)
            // A scan that reaches either end stops there.
            if moved != scrub.previewTime { scan.level = 0 }
            scan.lastTickAt = now
            scrub.scan = scan
            state.scrub = scrub
        }
        if case .icon(let icon) = state.transportFocus, !context.availableIcons.contains(icon) {
            state.transportFocus = .scrubber
        }
        if state.transportFocus == .skip, !skipButtonVisible(state, context: context) {
            state.transportFocus = .scrubber
        }
        if state.transportFocus == .nextUp, context.nextUpSecondsRemaining == nil {
            state.transportFocus = .scrubber
        }
        if var panel = state.panel {
            if !context.accessibleTransport, now - panel.lastInputAt >= TVPlayerTiming.panelTimeout {
                state.panel = nil
                state.lastInputAt = now
            } else if case .content(let index) = panel.focus {
                // A list that shrinks under the panel never leaves focus past
                // its end, so a stale row can't pick the wrong track.
                let count = contentCount(panel.tab, context)
                panel.focus = count == 0 ? .tabs : .content(min(index, count - 1))
                state.panel = panel
            }
        }
        if context.accessibleTransport {
            // The focus engine's focus, not the model's, is drawn.
            state.transportFocus = .scrubber
        }
        // A pause from outside the model: while a title plays, tvOS gives the
        // remote's Play/Pause to AVKit, the Now Playing app, which pauses the
        // player itself and never sends the press on (Bedroom Apple TV,
        // 2026-10-16). It gets the glyph and the transport ours would have.
        if state.observedPlayback == .playing, context.playback == .paused, state.scrub == nil, !state.awaitsOwnPause {
            flash(.pause, &state)
            state.chrome = .transport
            state.lastInputAt = now
        }
        if state.observedPlayback != context.playback {
            state.observedPlayback = context.playback
            state.awaitsOwnPause = false
        }
        switch context.playback {
        case .paused where state.chrome == .hidden:
            // Hidden by hand, with Back or in the accessible transport: the
            // person chose to watch without them (Benjamin, 2026-10-08 and
            // 2026-10-16), and Back must still reach Close.
            state.lastInputAt = now
        case .loading, .paused, .failed:
            // The transport stays up, and its fade waits for playback, so a
            // slow load doesn't use up the title's time on screen.
            state.chrome = .transport
            state.lastInputAt = now
        case .playing, .ended:
            break
        }
        if state.chrome == .transport, chromeMayFade(state, context: context),
           now - state.lastInputAt >= TVPlayerTiming.chromeFade {
            state.chrome = .hidden
            state.transportFocus = .scrubber
        }
        if context.playback == .ended, context.closesWhenPlaybackEnds, !state.hasRequestedClose {
            state.hasRequestedClose = true
            commands.append(.close)
        }
        if context.nextUpSecondsRemaining == nil { state.nextUpFocus = .playNow }
        if context.nextUpSecondsRemaining == 0 {
            if state.nextUpReachedZeroAt == nil { state.nextUpReachedZeroAt = now }
        } else {
            state.nextUpReachedZeroAt = nil
        }
        // Review Focus 2: never under a scrub; once it resolves, once only.
        // Once the card's last second has played out, or sooner if the title
        // ends first.
        if let reachedZeroAt = state.nextUpReachedZeroAt, state.scrub == nil,
           now - reachedZeroAt >= TVPlayerTiming.nextUpFinalSecond || context.playback == .ended {
            commands += playNext(&state)
        }
        return commands
    }

    static func chromeMayFade(_ state: TVPlayerInputState, context: TVPlayerContext) -> Bool {
        context.playback == .playing && !context.autoHideDisabled && !context.accessibleTransport
            && state.scrub == nil && state.panel == nil
    }
}
