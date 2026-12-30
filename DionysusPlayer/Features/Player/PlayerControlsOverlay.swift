import CoreGraphics
import SwiftUI

struct PlayerControlsOverlay: View {
    let viewModel: PlayerViewModel
    @Binding var isScrubbing: Bool
    @Binding var scrubTime: TimeInterval
    /// Whether the track picker is showing. A `@Binding` rather than local
    /// `@State` because `PlayerView`'s auto-hide timer needs it too: otherwise
    /// the timer can't tell the picker is open and fades the controls row out
    /// from under it, panel and all.
    @Binding var isShowingTrackPicker: Bool
    /// Whether the chapter picker is showing, a `@Binding` for the same reason
    /// `isShowingTrackPicker` is.
    @Binding var isShowingChapterPicker: Bool
    /// Whether the Night panel (`NightModePanel`) is showing, a `@Binding`
    /// for the same reason `isShowingTrackPicker` is.
    @Binding var isShowingNightPanel: Bool
    /// Whether the episode list (`EpisodeListOverlay`, #33) is showing, a
    /// `@Binding` for the same reason `isShowingTrackPicker` is.
    @Binding var isShowingEpisodeList: Bool
    var onClose: () -> Void
    /// The three toggle buttons take state in and report taps out through a
    /// closure rather than binding: `PlayerView` owns each, and none has a
    /// continuous in-overlay gesture needing to write back as the scrubber does.
    var isRotationLocked: Bool
    var onToggleRotationLock: () -> Void
    var isPlaybackStatsVisible: Bool
    var onTogglePlaybackStats: () -> Void
    /// Zoom is landscape-only, so this button is gated on `isLandscapeWindow`
    /// like `PlayerView`'s double-tap and pinch gestures.
    var zoomMode: VideoZoomMode
    var onToggleZoomMode: () -> Void
    /// Whether the window is wider than tall, measured by `PlayerView` via
    /// `.onGeometryChange`.
    ///
    /// Distinct from this file's `isLandscape` (`verticalSizeClass == .compact`),
    /// which answers "is this window short" — what the chapter picker's bottom
    /// padding needs. This answers "is it landscape-shaped", which the size class
    /// cannot on iPad.
    var isLandscapeWindow: Bool
    /// One-shot, unlike the toggle buttons: `isPictureInPicturePossible` alone
    /// decides whether the button is enabled, and once tapped there is nothing
    /// for this overlay to reflect — the "Playing in Picture in Picture"
    /// placeholder lives in `PlayerView`.
    var onEnterPictureInPicture: () -> Void
    /// Called on every button tap and scrubber-drag tick, resetting
    /// `PlayerView`'s auto-hide countdown so an interaction isn't cut off
    /// mid-way. Not called from `onClose`, where playback is ending, or the
    /// timestamp toggle, which changes too little to warrant it.
    var onInteract: () -> Void
    /// A tap on blank space within this overlay while the controls are visible.
    /// `PlayerView` hides them at once rather than making the user wait out the
    /// auto-hide delay. A plain tap gesture on the full-overlay catcher suffices
    /// to catch only blank taps: buttons, the scrubber and the picker's backdrop
    /// all sit above it and claim their own.
    var onDismissControls: () -> Void
    /// Whether the Episodes button shows (#33): the session has a list and
    /// the presenter can play a pick (`PlayerView.offersEpisodeList`).
    var showsEpisodesButton: Bool = false
    /// A pick from the episode list; `PlayerView` closes and hands it over.
    var onSelectEpisode: (MediaItem) -> Void = { _ in }

    /// Whether the trailing timestamp counts down to the end, the default, or
    /// shows total duration. Flipped by tapping it; local, since nothing outside
    /// this overlay needs to know.
    @State private var showRemainingTime = true

    /// The fold of a partly folded iPhone Duo, in `content`'s space; see
    /// `PlayerFoldLayout`.
    @State private var fold: ActiveFold?

    #if DEBUG
    /// Mirrors `LogoImageView`'s otherwise-invisible `showFallback` for
    /// `titleRow`'s logo, needed because this row's
    /// `.accessibilityElement(children: .ignore)` collapses its children.
    /// Compiled out of Release.
    @State private var isLogoFallbackVisible = false
    #endif
    /// Whether the stats button (a bar chart, as on the Apple TV) that toggles `PlaybackStatsOverlay` is
    /// shown. A persisted setting read directly here rather than threaded down
    /// from `PlayerView`. Its default must match
    /// `AdvancedPlaybackSettingsView`'s read of the same key.
    @AppStorage(showPlaybackStatsButtonEnabledStorageKey) private var isPlaybackStatsButtonEnabled = showPlaybackStatsButtonEnabledDefault

    /// "Is this window short", not "is it landscape": `.compact` is iPhone's
    /// landscape signal and stays `.regular` on iPad either way. Only the chapter
    /// picker's bottom padding reads it; the zoom button uses
    /// `isLandscapeWindow`.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var isLandscape: Bool { verticalSizeClass == .compact }

    /// Every colour here is white at some opacity, so without this the player
    /// ignores Increase Contrast on the screen most likely to have it on. Raises
    /// the low-opacity values toward opaque and deepens `controlScrim` rather
    /// than swapping palettes: there is no colour to re-tint, only contrast to
    /// add.
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    private var isIncreasedContrast: Bool { colorSchemeContrast == .increased }

    /// Secondary text — timestamps, the episode subtitle — at `0.8` white, or
    /// opaque under Increase Contrast.
    private var secondaryTextOpacity: Double { isIncreasedContrast ? 1 : 0.8 }

    /// A dark halo behind a white glyph. `backgroundGradient` covers only the
    /// top-left corner and a bottom fade, so the transport cluster and
    /// top-trailing buttons sit on unmodified video: on a bright frame only 2%
    /// of positions around a glyph cleared HIG's 3:1 non-text minimum, median
    /// 1.64:1 and a floor of 1.00:1. With this, 89% and median 6.31:1.
    ///
    /// A shadow rather than a plate: it costs nothing on dark frames that are
    /// already fine, so the chrome-free look survives. It buys perceptual
    /// separation from an edge rather than raising the glyph's own ratio — the
    /// ceiling for white-on-arbitrary-video short of an opaque plate.
    private var controlScrim: some ViewModifier {
        ControlScrim(opacity: isIncreasedContrast ? 1 : 0.8,
                     radius: isIncreasedContrast ? 7 : 5)
    }

    /// Top-row tap target, on-state badge and glyph, in a 44 : 36 : 22 ratio.
    /// All three scale together: scaling only the glyph made it outgrow its
    /// fixed badge at AX3XL and spill out, reading as a rendering fault.
    ///
    /// Clamped, unlike the picker row heights: this row carries up to seven
    /// buttons, and unbounded growth overflows a narrow phone long before an
    /// iPad runs out of room. The caps hold the ratio.
    @ScaledMetric(relativeTo: .title2) private var scaledTopControlSize: CGFloat = 44
    private var topControlSize: CGFloat { min(scaledTopControlSize, 60) }
    @ScaledMetric(relativeTo: .title2) private var scaledTopBadgeSize: CGFloat = 36
    private var topBadgeSize: CGFloat { min(scaledTopBadgeSize, 49) }
    @ScaledMetric(relativeTo: .title2) private var scaledTopGlyphSize: CGFloat = 22
    private var topGlyphSize: CGFloat { min(scaledTopGlyphSize, 30) }

    /// Transport-row tap target, skip glyph and play/pause glyph, in a
    /// 44 : 28 : 44 ratio. Scaling together is the point: `.title` scales and
    /// `.system(size: 44)` doesn't, so at AX3XL the skip buttons rendered larger
    /// than play/pause and both overflowed their frames.
    @ScaledMetric(relativeTo: .title) private var scaledTransportSize: CGFloat = 44
    private var transportSize: CGFloat { min(scaledTransportSize, 72) }
    @ScaledMetric(relativeTo: .title) private var scaledSkipGlyphSize: CGFloat = 28
    private var skipGlyphSize: CGFloat { min(scaledSkipGlyphSize, 46) }
    @ScaledMetric(relativeTo: .title) private var scaledPlayGlyphSize: CGFloat = 44
    private var playGlyphSize: CGFloat { min(scaledPlayGlyphSize, 72) }

    /// Whether the scrubber shows chapter dividers and snaps to them. A persisted
    /// setting read directly here, whose default must match `ProfileView`'s read
    /// of the same key.
    ///
    /// Does not gate the current-chapter button or `ChapterPickerOverlay`, which
    /// stay available regardless — only the dividers and the magnetic snap.
    @AppStorage(chaptersInScrubberEnabledStorageKey) private var isChaptersInScrubberEnabled = chaptersInScrubberEnabledDefault

    /// Whether a touch is down on the scrubber track, as opposed to the
    /// `isScrubbing` binding, which stays `true` through the issued seek landing
    /// rather than only the drag. Local: nothing outside needs to know a touch is
    /// down specifically, only that scrubbing is in progress.
    @State private var isDraggingScrubber = false

    /// Latest resolved scrub-preview still, shown by `ScrubThumbnailPreview`
    /// while `isDraggingScrubber`. Deliberately not cleared between fetches
    /// — a `nil` result from `viewModel.scrubThumbnail(atSeconds:)` means
    /// "not available yet", not "no thumbnail exists", so this keeps
    /// whatever it last had rather than flashing blank. Reset only
    /// implicitly, by the next drag's first successful fetch overwriting it.
    @State private var scrubThumbnailImage: CGImage?
    /// A scheduled/in-flight scrub-thumbnail fetch, or `nil` when none is
    /// pending — see `requestScrubThumbnail(at:)`'s doc comment for the
    /// throttle (not debounce) shape this drives.
    @State private var scrubThumbnailTask: Task<Void, Never>?
    /// The latest drag position requested — always kept current by every
    /// `.onChanged` tick, independent of whether a fetch is actually
    /// scheduled right now. When a throttled fetch finally runs, it reads
    /// *this* rather than whatever position was current when it was
    /// scheduled, so a burst of ticks collapses into one fetch at the
    /// drag's latest position rather than a stale in-between one.
    @State private var pendingScrubSeconds: TimeInterval?
    /// When the last scrub-thumbnail fetch actually started — the
    /// throttle's own clock, measured from real elapsed time rather than
    /// "time since the last drag tick" (which is what a debounce, the
    /// shape this replaced, would key off instead).
    @State private var lastScrubThumbnailFireDate: Date?

    /// Which chapter the in-progress drag is currently magnetically snapped
    /// to, by index into `viewModel.chapters` — `nil` whenever the finger is
    /// outside every boundary's `chapterSnapRadius`. Purely a
    /// *transition* detector for the haptic below; the snapped *time* itself
    /// is written straight to `scrubTime` and needs no separate state.
    @State private var snappedChapterIndex: Int?
    /// Flipped, never read, on each transition into a new snapped chapter:
    /// `.sensoryFeedback(_:trigger:)` fires on any change of its trigger. Not
    /// flipped on leaving a snap zone or on repeat frames within one, so a drag
    /// through a boundary ticks once rather than buzzing while the finger
    /// lingers.
    @State private var chapterSnapHapticTrigger = false

    /// One step for the skip buttons and the scrubber's VoiceOver adjustable
    /// action alike, as the Apple TV's player skips (Benjamin, 2026-10-07).
    /// The two once disagreed (VoiceOver kept a 15s step forward).
    static let skipSeconds: TimeInterval = 10

    /// `skipSeconds` back (`direction` -1) or on (1), within the title.
    static func skipped(from time: TimeInterval, by direction: Double, duration: TimeInterval) -> TimeInterval {
        min(max(0, time + direction * skipSeconds), max(duration, 0))
    }

    /// A fixed cap rather than a measured fraction of the screen: reading the
    /// real height via `GeometryReader` or a `PreferenceKey` left the panel
    /// rendering nowhere, the dead end `estimatedHeight(for:)` also documents.
    /// Sized for landscape iPhone, this player's primary orientation; taller
    /// elsewhere, where the Audio page's offset section would otherwise
    /// scroll on a screen with room for it.
    private var trackPickerMaxHeight: CGFloat { isLandscape ? 320 : 480 }
    /// The panel's width, named alongside `trackPickerMaxHeight` rather than
    /// left as a literal on `trackPickerContent`'s frame.
    private static let trackPickerIdealWidth: CGFloat = 320
    private static let trackPickerMaxWidth: CGFloat = 360

    /// One constant so the panel's open and close feel identical across the
    /// several sites that toggle `isShowingTrackPicker`: the button, the backdrop
    /// tap, and each row's selection.
    private static let trackPickerAnimation: Animation = .easeOut(duration: 0.18)

    /// Drill-down and back between picker pages: slower and `.easeInOut`, matching
    /// `UINavigationController`'s push and pop, rather than
    /// `trackPickerAnimation`'s snappier pop-open.
    private static let trackPickerNavigationAnimation: Animation = .easeInOut(duration: 0.3)

    var body: some View {
        ZStack {
            // Decorative, and backmost on purpose: a `.background()`'s drawn
            // content occludes hit-testing behind it, so attaching this gradient
            // to `content` blocks every tap meant for the catcher below, across
            // the whole overlay rather than only where it reads as opaque.
            backgroundGradient

            // Blank-space tap catcher covering the whole overlay: every control
            // in `content` draws in front and claims its own tap, so this
            // receives only taps nothing else wanted.
            //
            // Covering everything rather than a middle band matters:
            // `topSection` and `scrubberBar` have no `.contentShape`, so blank
            // taps within them fall through to `PlayerView`'s video gesture,
            // which only toggles, and only after the double-tap window. In
            // landscape that is most of the screen. Z-order plus every control's
            // ≥44×44pt `.contentShape` covers it with no hand-carved band.
            //
            // Needs a nearly-invisible fill: SwiftUI won't hit-test a fully
            // clear shape.
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture {
                    // Defensive: either picker's backdrop is added by a later
                    // `.overlay` and so claims a tap first while open, but don't
                    // rely on z-order alone.
                    guard !isShowingTrackPicker, !isShowingChapterPicker, !isShowingNightPanel, !isShowingEpisodeList else { return }
                    onDismissControls()
                }

            content
        }
        // Full-screen invisible tap catcher, in its own `.overlay` before the
        // panel's, so the panel sits on top and keeps its own taps while
        // anything elsewhere falls through here and closes the picker. Needs a
        // hit-testable fill, since SwiftUI ignores a fully clear shape. Without
        // it a dismissing tap reaches the blank-space catcher above, or
        // `PlayerView`'s video gesture, and closes the whole controls overlay
        // too.
        .overlay {
            if isShowingTrackPicker {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(Self.trackPickerAnimation) { isShowingTrackPicker = false }
                    }
            }
        }
        .overlay(alignment: .topTrailing) {
            if isShowingTrackPicker {
                trackPickerContent
                    // Clearance for the top button row: its height plus
                    // `topSection`'s 16pt padding above and below. Derived from
                    // `topControlSize` rather than a literal, which holds only
                    // at the default text size — at AX3XL the grown row pushes
                    // through the panel's top edge.
                    .padding(.top, topControlSize + 32)
                    .padding(.trailing, 20)
                    .transition(.scale(scale: 0.92, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        // The chapter picker's catcher and panel, mounted after the track
        // picker's so they sit above it. The two are never open at once —
        // opening either is a tap that dismisses the other — so the ordering is
        // defensive.
        .overlay {
            if isShowingChapterPicker {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(ChapterPickerOverlay.animation) { isShowingChapterPicker = false }
                    }
            }
        }
        // Anchored bottom-leading under the current-chapter button that opens
        // it, rather than top-trailing like the track picker. The bottom padding
        // clears the scrubber row and that button — approximate, like the track
        // picker's, not measured. Smaller in landscape, matching
        // `ChapterPickerOverlay.maxHeight`'s reduced cap.
        .overlay(alignment: .bottomLeading) {
            if isShowingChapterPicker {
                ChapterPickerOverlay(
                    chapters: viewModel.chapters,
                    currentChapter: viewModel.currentChapter,
                    onSelect: { chapter in
                        onInteract()
                        viewModel.seek(to: chapter.startSeconds, exact: true)
                        withAnimation(ChapterPickerOverlay.animation) { isShowingChapterPicker = false }
                    }
                )
                .padding(.bottom, isLandscape ? 56 : 96)
                // Under its button, which moves to the trailing page in book pose.
                .padding(.leading, 20 + foldLayout.controlsLeadingInset)
                .transition(.scale(scale: 0.92, anchor: .bottomLeading).combined(with: .opacity))
            }
        }
        // The episode list's catcher and panel (#33), placed as the chapter
        // picker's: its button shares that row. Only one panel is ever open.
        .overlay {
            if isShowingEpisodeList {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(ChapterPickerOverlay.animation) { isShowingEpisodeList = false }
                    }
            }
        }
        .overlay(alignment: .bottomLeading) {
            if isShowingEpisodeList, let list = viewModel.episodeList {
                EpisodeListOverlay(list: list) { episode in
                    withAnimation(ChapterPickerOverlay.animation) { isShowingEpisodeList = false }
                    onSelectEpisode(episode)
                }
                .padding(.bottom, isLandscape ? 56 : 96)
                .padding(.leading, 20 + foldLayout.controlsLeadingInset)
                .transition(.scale(scale: 0.92, anchor: .bottomLeading).combined(with: .opacity))
            }
        }
        // The Night panel's catcher and panel, after the other two pickers'
        // and anchored like the track picker under the top row, where its
        // moon is. Opening any one is a tap that dismisses another, so only
        // one is ever open.
        .overlay {
            if isShowingNightPanel {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(Self.trackPickerAnimation) { isShowingNightPanel = false }
                    }
            }
        }
        .overlay(alignment: .topTrailing) {
            if isShowingNightPanel {
                NightModePanel(viewModel: viewModel, onInteract: onInteract)
                    .padding(.top, topControlSize + 32)
                    .padding(.leading, 20)
                    .padding(.trailing, 20)
                    .padding(.bottom, 16)
                    .transition(.scale(scale: 0.92, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        // Tabletop on an iPhone Duo: every control, the top row and logo
        // included, below the fold, leaving the top half to the picture
        // (Benjamin, 2026-10-26; `PlayerFoldLayout`).
        .padding(.top, foldLayout.controlsTopInset)
        // Read after the padding, on the overlay's full frame. Read inside it,
        // the inset moves the view the fold was measured in and the two chase
        // each other (measured: a 99%-CPU layout loop, black on folding back).
        .onActiveFoldChange { fold = $0 }
        // No container identifier: this overlay is inside the same
        // `.fullScreenCover`, so one on its root propagates down and overwrites
        // every control's own.
    }

    /// `topSection`, `transportControls` and `scrubberBar` stacked, separate from
    /// `body` so the blank-space tap catcher can sit behind them as a `ZStack`
    /// sibling. Carries no `.background()` of its own (see `backgroundGradient`),
    /// so it is purely interactive content: a tap on a `Spacer()` gap falls
    /// through to the catcher behind.
    ///
    /// On a book-pose iPhone Duo the transport row and scrubber move to the
    /// trailing page (`PlayerFoldLayout`); centred, play/pause sat on the fold.
    /// Tabletop moves the whole overlay instead; see `body`.
    private var content: some View {
        VStack {
            topSection

            VStack {
                VStack {
                    Spacer()
                    transportControls
                    Spacer()
                }

                scrubberBar
            }
            .padding(.leading, foldLayout.controlsLeadingInset)
        }
    }

    private var foldLayout: PlayerFoldLayout { PlayerFoldLayout(fold: fold) }

    /// The corner-anchored logo gradient and bottom darkening, as `body`'s
    /// backmost `ZStack` sibling rather than a `.background()` on `content`.
    /// These are real gradient pixels, and a `.background()`'s drawn content
    /// occludes hit-testing behind it, which silently blocked the blank-space
    /// catcher across the whole overlay. Backmost, it can occlude nothing.
    private var backgroundGradient: some View {
        ZStack {
            // Corner-anchored, sitting mainly under the logo. The flat plateau
            // out to 45% of the radius is deliberate: `.topLeading` is the
            // screen's true corner, since this ignores the safe area, and sits
            // above and left of the logo's safe-area-respecting position. A
            // 2-stop fade was already dim by the time it reached there,
            // undershooting the area this covers. Holding near-full opacity past
            // the logo before tapering still reaches `.clear` inside endRadius.
            //
            // Stretched wider than tall: a wordmark is much wider than high, so
            // a circular `RadialGradient` left its right half on unfaded video
            // before the falloff caught up. Scaling from `.topLeading` fixes the
            // anchor corner and reaches proportionally further right than down.
            RadialGradient(
                gradient: Gradient(stops: [
                    .init(color: .black.opacity(0.85), location: 0),
                    .init(color: .black.opacity(0.85), location: 0.45),
                    .init(color: .clear, location: 1)
                ]),
                center: .topLeading,
                startRadius: 0,
                endRadius: 450
            )
            .scaleEffect(x: 1.8, y: 1, anchor: .topLeading)

            // Bottom-only: the scrubber's legibility comes from
            // `scrubberTrack`'s explicit colors, not from darkening behind it.
            LinearGradient(
                colors: [.clear, .clear, .black.opacity(0.6)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        // Without this the gradient is sized to this view's safe-area-respecting
        // frame rather than the screen, falling short of the physical edges —
        // most visible in landscape, where the inset is on the corner side this
        // is meant to bleed into. Only this decorative layer ignores the safe
        // area; the controls still avoid the sensor housing and home indicator.
        .ignoresSafeArea()
        // Decorative, so excluded from hit-testing alongside sitting behind the
        // catcher above.
        .allowsHitTesting(false)
    }

    /// Close and track-selection buttons plus the logo row. The corner-anchored
    /// gradient behind them lives on the whole overlay's background rather than
    /// this section's `VStack`: `.background()` clips to the view it is attached
    /// to, and this section is only as tall as its content — well under the
    /// gradient's 320pt radius — so the fade was cut off mid-way, visible as a
    /// hard line under the logo.
    private var topSection: some View {
        VStack {
            HStack {
                // A close button, not a minimize: `onClose` always stops playback
                // and reports a resume point, never leaving the session running,
                // so the icon should read as exit rather than tuck away.
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        // `.system(size:)` rather than `.title2`: identical at
                        // the default text size, but clamped at the top of the
                        // Dynamic Type range so the row can't outgrow its width.
                        .font(.system(size: topGlyphSize))
                        // Pads the glyph to HIG's 44×44 minimum. Once blank space
                        // is tappable-to-dismiss, a control with a small hit area
                        // is easy to narrowly miss and misfire a dismiss.
                        .frame(width: topControlSize, height: topControlSize)
                        .contentShape(Rectangle())
                }
                // No explicit label: the system names an "xmark" glyph "Close".
                // The identifier is the stable handle a test uses.
                .accessibilityIdentifier(A11yID.Player.closeButton)

                Spacer()

                // Its own spacing rather than the outer `HStack`'s, matching the
                // touch-target spacing `transportControls` uses.
                HStack(spacing: 20) {
                    // Omitted where the system won't act on the lock at all (see
                    // `RotationLock.isSupported`, false on a multitasking iPad),
                    // rather than shown disabled like the PiP and stats buttons:
                    // a button that toggles its icon and does nothing reads as
                    // broken rather than unavailable.
                    if RotationLock.isSupported {
                        Button {
                            onInteract()
                            onToggleRotationLock()
                        } label: {
                            // The padlock swap alone is too subtle against a busy
                            // video frame, so locked also gets a solid white
                            // badge with the glyph flipped to black — the
                            // on-state affordance a Control Center toggle uses.
                            // Unlocked stays a plain icon like the rest of the
                            // row.
                            Image(systemName: isRotationLocked ? "lock.rotation" : "lock.rotation.open")
                                .font(.system(size: topGlyphSize))
                                .foregroundStyle(isRotationLocked ? .black : .white)
                                .frame(width: topBadgeSize, height: topBadgeSize)
                                .background {
                                    if isRotationLocked {
                                        Circle().fill(Color.white)
                                    }
                                }
                                // The badge stays smaller than the tap target: an
                                // outer frame it centres in carries the ≥44pt.
                                .frame(width: topControlSize, height: topControlSize)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(isRotationLocked ? Text("Unlock rotation") : Text("Lock rotation"))
                        .accessibilityIdentifier(A11yID.Player.rotationLockButton)
                        .animation(.easeInOut(duration: 0.15), value: isRotationLocked)
                    }

                    nightButton

                    trackSelectionButton

                    // Omitted rather than disabled: PiP is unavailable only on
                    // AetherEngine's software route, or before AVKit reports the
                    // layer ready, and neither warrants an inert button.
                    if viewModel.isPictureInPicturePossible {
                        Button {
                            onInteract()
                            onEnterPictureInPicture()
                        } label: {
                            Image(systemName: "pip.enter")
                                .font(.system(size: topGlyphSize))
                                .frame(width: topControlSize, height: topControlSize)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(Text("Picture in Picture"))
                        .accessibilityIdentifier(A11yID.Player.pictureInPictureButton)
                    }

                    // Same active/on-state badge treatment as the rotation
                    // lock button above — a plain glyph swap alone proved
                    // too subtle against a busy video frame for that one
                    // (see its own comment), and this is the same kind of
                    // persistent-until-toggled-again state.
                    //
                    // Gated on the Advanced settings toggle
                    // (`isPlaybackStatsButtonEnabled`) — omitted entirely
                    // when disabled, not shown-disabled, same treatment the
                    // PiP button above gets when unavailable.
                    // A link that opened Playback Stats (#406) shows its
                    // button too, so the overlay can be closed.
                    if isPlaybackStatsButtonEnabled || viewModel.linkShowsStats {
                        Button {
                            onInteract()
                            onTogglePlaybackStats()
                        } label: {
                            Image(systemName: "chart.bar.xaxis")
                                .font(.system(size: topGlyphSize))
                                .foregroundStyle(isPlaybackStatsVisible ? .black : .white)
                                .frame(width: topBadgeSize, height: topBadgeSize)
                                .background {
                                    if isPlaybackStatsVisible {
                                        Circle().fill(Color.white)
                                    }
                                }
                                // Same badge-inside-a-larger-tap-target
                                // treatment as the rotation lock button
                                // above, scaled the same way.
                                .frame(width: topControlSize, height: topControlSize)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(isPlaybackStatsVisible ? Text("Hide playback stats") : Text("Show playback stats"))
                        .accessibilityIdentifier(A11yID.Player.statsButton)
                        .animation(.easeInOut(duration: 0.15), value: isPlaybackStatsVisible)
                    }

                    // Landscape-only, keyed off `isLandscapeWindow` rather than
                    // the `isLandscape` size class the rest of this file uses:
                    // `verticalSizeClass == .compact` is iPhone's landscape
                    // signal and stays `.regular` on iPad in both orientations,
                    // so gating on it left iPad with no zoom affordance at all —
                    // not this button, nor the double-tap or pinch sharing the
                    // gate. 2.40:1 content in iPad portrait then rendered 349pt
                    // tall inside an 1180pt screen with no way to fill it.
                    //
                    // Window shape rather than `interfaceOrientation`: it is the
                    // app's established pattern, re-evaluates on its own, can't
                    // be fooled by this screen's rotation lock, and in Split View
                    // describes the window the video is in.
                    //
                    // No on-state badge, unlike rotation lock and stats: the
                    // glyph already swaps direction to show which state a tap
                    // leads to.
                    if isLandscapeWindow {
                        Button {
                            onInteract()
                            onToggleZoomMode()
                        } label: {
                            Image(systemName: zoomMode == .fill
                                ? "arrow.down.right.and.arrow.up.left"
                                : "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: topGlyphSize))
                                .frame(width: topControlSize, height: topControlSize)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(
                            zoomMode == .fill
                                ? String(localized: "Zoom to Fit Screen")
                                : String(localized: "Zoom to Fill Screen")
                        )
                    }
                }
            }
            .foregroundStyle(.white)
            // These sit outside `backgroundGradient`'s corner ellipse, which is
            // down to ~9% opacity at the trailing edge, so in landscape — where
            // video reaches the top of the screen — they are white on unmodified
            // video. See `controlScrim`.
            .modifier(controlScrim)
            .padding()

            titleRow
        }
    }

    /// What the moon shows: a plain `moon` while Night Mode is off, and
    /// `moon.fill` on the rotation lock's white on-state badge while it's on,
    /// the one place the player says it's in force (Night Mode spec,
    /// "Indicator").
    struct NightButtonFace: Equatable {
        var systemImage: String
        var hasBadge: Bool
        var label: String
        var value: String
    }

    nonisolated static func nightButtonFace(isOn: Bool) -> NightButtonFace {
        NightButtonFace(
            systemImage: isOn ? "moon.fill" : "moon",
            hasBadge: isOn,
            label: String(localized: "Night Mode"),
            value: isOn ? String(localized: "On") : String(localized: "Off")
        )
    }

    /// Opens the Night panel. Shown always: Night Mode applies to every
    /// session, and the panel says where a part of it can't (Night Audio on
    /// a server transcode).
    private var nightButton: some View {
        let face = Self.nightButtonFace(isOn: viewModel.nightMode.settings.isOn)
        return Button {
            onInteract()
            withAnimation(Self.trackPickerAnimation) { isShowingNightPanel = true }
        } label: {
            // The rotation lock's badge-inside-a-larger-tap-target.
            Image(systemName: face.systemImage)
                .font(.system(size: topGlyphSize))
                .foregroundStyle(face.hasBadge ? .black : .white)
                .frame(width: topBadgeSize, height: topBadgeSize)
                .background {
                    if face.hasBadge {
                        Circle().fill(Color.white)
                    }
                }
                .frame(width: topControlSize, height: topControlSize)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: face.label))
        .accessibilityValue(Text(verbatim: face.value))
        .accessibilityIdentifier(A11yID.Player.nightButton)
        .animation(.easeInOut(duration: 0.15), value: face.hasBadge)
    }

    /// Which picker page is showing: `.root` when both categories offer a
    /// choice, else the one applicable leaf — `trackSelectionButton` skips a
    /// root page with a single row. Reset each time the picker opens, so it
    /// never reopens mid-drill-down.
    private enum TrackPickerPage: Equatable {
        case root
        case audio
        case subtitle
        /// Audio Offset, a page under Audio when there are tracks to choose
        /// as well (Benjamin, 2026-10-18); with one track it's the Audio
        /// page's whole content.
        case audioOffset
    }

    @State private var trackPickerPage: TrackPickerPage = .root

    /// A leaf page's identity, narrower than `TrackPickerPage` and its `.root`
    /// case. `displayedLeafPage` is never root, and this makes that structural
    /// rather than an unreachable `switch` case taken on trust.
    private enum TrackPickerLeaf {
        case audio
        case subtitle

        var page: TrackPickerPage {
            switch self {
            case .audio: return .audio
            case .subtitle: return .subtitle
            }
        }
    }

    /// Which leaf page's content is built, independent of `trackPickerPage` (see
    /// `leafPage`).
    @State private var displayedLeafPage: TrackPickerLeaf = .audio

    /// The panel's height, driving `trackPickerContent`'s `.frame(height:)`. A
    /// plain `@State` rather than a value computed from `trackPickerPage` in the
    /// body, so it is an ordinary animatable property with no `.transition` or
    /// `.animation(_:value:)` nearby to interact with.
    @State private var trackPickerHeight: CGFloat = 0

    /// The only place that changes `trackPickerPage` after the initial open;
    /// `trackSelectionButton` sets the first page directly, with nothing on
    /// screen to animate.
    ///
    /// `displayedLeafPage` updates first, outside the animated block and only for
    /// a real leaf: going back to `.root` leaves the last leaf in place so it has
    /// content to slide away with rather than going blank mid-exit.
    /// `trackPickerHeight` and `trackPickerPage` then change inside one
    /// `withAnimation`, so the resize and the slide play as a single motion, the
    /// way a `UINavigationController` push slides the page and resizes its nav
    /// bar together.
    private func navigateToTrackPickerPage(_ page: TrackPickerPage) {
        switch page {
        case .audio:
            displayedLeafPage = .audio
            viewModel.audioOffset.panelDidOpen()
        case .subtitle: displayedLeafPage = .subtitle
        case .audioOffset: viewModel.audioOffset.panelDidOpen()
        case .root: break
        }
        withAnimation(Self.trackPickerNavigationAnimation) {
            trackPickerPage = page
            trackPickerHeight = min(estimatedHeight(for: page), trackPickerMaxHeight)
        }
    }

    private var hasAudioChoice: Bool { viewModel.audioTracks.count > 1 }
    /// The Audio page: a track choice, the offset, or both.
    private var hasAudioPage: Bool { hasAudioChoice || viewModel.audioOffset.isAvailable }
    private var hasSubtitleChoice: Bool { !viewModel.subtitleTracks.isEmpty }

    /// Audio and subtitle track picker: a compact panel rather than a full
    /// sheet, for a small in-place choice.
    ///
    /// The root page's rows appear only where there is a choice —
    /// `hasAudioChoice` needs more than one audio track, `hasSubtitleChoice` at
    /// least one subtitle track. With only one applicable, the tap handler opens
    /// straight into that leaf; with neither, the button disables itself rather
    /// than opening an empty picker.
    ///
    /// Hand-rolled overlay content rather than a `Menu`, a `List` in a
    /// `.popover`, or a bare `.popover`. A `Menu`'s width and font are
    /// system-controlled, wrapping long commentary titles across several cramped
    /// lines. A `List` fixes the sizing but brings a translucent system
    /// background that reads poorly. A `.popover` with an explicit
    /// `.presentationBackground` fixes that, but `UIPopoverBackgroundView`'s
    /// chrome keeps its light fill independently, so the chrome and this view's
    /// dark content animate as two layers slightly out of step. One
    /// `.overlay(alignment:)` layer has nothing to desync against.
    @ViewBuilder
    private var trackSelectionButton: some View {
        let hasAnyChoice = hasAudioPage || hasSubtitleChoice

        Button {
            onInteract()
            if hasAudioPage && hasSubtitleChoice {
                trackPickerPage = .root
            } else if hasAudioPage {
                trackPickerPage = .audio
                displayedLeafPage = .audio
                viewModel.audioOffset.panelDidOpen()
            } else {
                trackPickerPage = .subtitle
                displayedLeafPage = .subtitle
            }
            // Set directly, not via `navigateToTrackPickerPage`: this is the
            // first page, appearing with the panel's own open transition rather
            // than a drill-down with anything to slide.
            trackPickerHeight = min(estimatedHeight(for: trackPickerPage), trackPickerMaxHeight)
            withAnimation(Self.trackPickerAnimation) { isShowingTrackPicker = true }
        } label: {
            Image(systemName: "captions.bubble")
                .font(.system(size: topGlyphSize))
                // The dimmed unavailable state is exempt from the contrast
                // floor, but someone with Increase Contrast on still needs the
                // difference between dim and gone to be readable.
                .opacity(hasAnyChoice ? 1 : (isIncreasedContrast ? 0.6 : 0.4))
                .frame(width: topControlSize, height: topControlSize)
                .contentShape(Rectangle())
        }
        .disabled(!hasAnyChoice)
        .accessibilityIdentifier(A11yID.Player.tracksButton)
    }

    /// A synchronous estimate of a page's content height, not a measurement.
    /// **Don't replace it with one:** both `GeometryReader`+`PreferenceKey`
    /// approaches — measuring the visible `ScrollView`, then a hidden
    /// `.fixedSize` copy — left the panel at zero size in this
    /// conditionally-mounted, animated, `.overlay`-nested context. Row counts are
    /// known synchronously, so arithmetic has no stuck-at-zero failure mode.
    ///
    /// The cost is precision: a title wrapping to two lines makes its row taller
    /// than estimated, which is extra scroll headroom in a view that scrolls.
    private func estimatedHeight(for page: TrackPickerPage) -> CGFloat {
        // Root's rows are taller than a leaf's: each carries a title and a
        // current-selection subtitle where a leaf row is normally one line. A
        // leaf also adds its header, since header and rows slide as one unit.
        switch page {
        case .root:
            return navigationRowHeight * 2 + Self.dividerHeight
        case .audio:
            let count = hasAudioChoice ? viewModel.audioTracks.count : 0
            var height = leafHeaderHeight + Self.dividerHeight
                + selectionRowHeight * CGFloat(count) + Self.dividerHeight * CGFloat(max(0, count - 1))
            if viewModel.audioOffset.isAvailable {
                height += count > 0
                    ? Self.dividerHeight + navigationRowHeight
                    : sectionHeadingHeight + audioOffsetSectionHeight
            }
            return height
        case .audioOffset:
            return leafHeaderHeight + Self.dividerHeight + audioOffsetSectionHeight
        case .subtitle:
            // +1 for "Off", which isn't in `subtitleTracks`.
            let count = viewModel.subtitleTracks.count + 1
            let rows = selectionRowHeight * CGFloat(count) + Self.dividerHeight * CGFloat(max(0, count - 1))
            return leafHeaderHeight + Self.dividerHeight + rows
        }
    }

    /// `navigationRow`'s two-line rows: 10pt vertical padding either side plus a
    /// `.subheadline` and a `.footnote` line with 2pt spacing.
    ///
    /// `@ScaledMetric`, like the two below: `estimatedHeight(for:)` sizes the
    /// panel from these and the rows grow with Dynamic Type, so fixed points
    /// drift. At AX3XL a root row renders 133.5pt against a fixed 56, sizing the
    /// panel at 113pt, clipping the first row mid-word and pushing "Subtitles"
    /// outside the panel.
    @ScaledMetric(relativeTo: .subheadline) private var navigationRowHeight: CGFloat = 56
    /// `selectionRow`'s rows: 10pt vertical padding either side plus a
    /// `.subheadline` title and, for most tracks, a `.footnote` metadata line.
    /// Sized for that common two-line case; a track with no flags renders a line
    /// shorter, the same acceptable gap as a wrapped title.
    @ScaledMetric(relativeTo: .subheadline) private var selectionRowHeight: CGFloat = 56
    /// `backRow`/`leafTitleRow`: 12pt vertical padding either side plus one
    /// `.subheadline` line.
    @ScaledMetric(relativeTo: .subheadline) private var leafHeaderHeight: CGFloat = 44
    /// Fixed, unlike the three above: a hairline rule, not text.
    private static let dividerHeight: CGFloat = 1
    /// `sectionHeading`: 14pt top and 6pt bottom padding plus one `.footnote`
    /// line.
    @ScaledMetric(relativeTo: .footnote) private var sectionHeadingHeight: CGFloat = 38
    /// The offset row: the "Offset" title over its value and hint, and the
    /// − and + capsules.
    @ScaledMetric(relativeTo: .subheadline) private var audioOffsetRowHeight: CGFloat = 64
    /// The This Title | All Titles capsules.
    @ScaledMetric(relativeTo: .subheadline) private var audioOffsetScopeHeight: CGFloat = 52

    /// `audioOffsetSection` below its heading: Reset comes and goes with the
    /// scope.
    private var audioOffsetSectionHeight: CGFloat {
        audioOffsetScopeHeight + Self.dividerHeight + audioOffsetRowHeight
            + (viewModel.audioOffset.scope == .thisTitle ? Self.dividerHeight + leafHeaderHeight : 0)
    }

    /// The root page's "Audio"/"Subtitles" navigation rows. Always mounted at a
    /// fixed height regardless of `trackPickerPage`, as a base layer rather than
    /// one case of a swapping `switch` — see `trackPickerContent`.
    private var rootPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                navigationRow(
                    systemImage: "waveform", title: String(localized: "Audio"), value: currentAudioTrackTitle,
                    identifier: A11yID.Player.trackNavigationRow("audio")
                ) { navigateToTrackPickerPage(.audio) }
                divider
                navigationRow(
                    systemImage: "captions.bubble", title: String(localized: "Subtitles"), value: currentSubtitleTrackTitle,
                    identifier: A11yID.Player.trackNavigationRow("subtitle")
                ) { navigateToTrackPickerPage(.subtitle) }
            }
            .accessibilityHidden(isTrackPickerPageHidden(.root))
        }
        .frame(height: estimatedHeight(for: .root))
    }

    /// Slides `leafPage` clear of the panel when parked off-screen. Larger than
    /// `trackPickerMaxWidth`, so it is outside whichever width between ideal and
    /// max is used.
    private static let trackPickerSlideOffset: CGFloat = 400

    /// A leaf page for whichever page `displayedLeafPage` names — not
    /// `trackPickerPage` — always mounted rather than conditionally (see
    /// `trackPickerContent`). Its header is stacked inside this view so header
    /// and list slide as one unit; an independently cross-fading header was part
    /// of what made this read as a fade.
    private var leafPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasAudioPage && hasSubtitleChoice {
                backRow(for: displayedLeafPage)
            } else {
                leafTitleRow(for: displayedLeafPage)
            }
            divider

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch displayedLeafPage {
                    case .audio:
                        if hasAudioChoice {
                            trackRows(viewModel.audioTracks, kind: "audio") { track in
                                onInteract()
                                viewModel.selectAudioTrack(id: track.id)
                                withAnimation(Self.trackPickerAnimation) { isShowingTrackPicker = false }
                            }
                        }
                        if viewModel.audioOffset.isAvailable {
                            if hasAudioChoice {
                                divider
                                navigationRow(
                                    systemImage: "arrow.left.arrow.right", title: String(localized: "Audio Offset"),
                                    value: AudioOffsetFormat.value(viewModel.audioOffset.milliseconds),
                                    identifier: A11yID.Player.trackNavigationRow("audioOffset")
                                ) { navigateToTrackPickerPage(.audioOffset) }
                            } else {
                                sectionHeading("Audio Offset", id: A11yID.Player.audioOffsetHeading)
                                audioOffsetSection
                            }
                        }

                    case .subtitle:
                        selectionRow(
                            title: String(localized: "Off"),
                            metadata: nil,
                            isSelected: !viewModel.subtitleTracks.contains { $0.isSelected },
                            identifier: A11yID.Player.subtitleOffOption
                        ) {
                            onInteract()
                            viewModel.selectSubtitleTrack(id: nil)
                            withAnimation(Self.trackPickerAnimation) { isShowingTrackPicker = false }
                        }
                        if !viewModel.subtitleTracks.isEmpty { divider }
                        trackRows(viewModel.subtitleTracks, kind: "subtitle") { track in
                            onInteract()
                            viewModel.selectSubtitleTrack(id: track.id)
                            withAnimation(Self.trackPickerAnimation) { isShowingTrackPicker = false }
                        }
                    }
                }
                .accessibilityHidden(isTrackPickerPageHidden(.leaf))
            }
        }
        .frame(height: min(estimatedHeight(for: displayedLeafPage.page), trackPickerMaxHeight))
        // Opaque, matching the panel's fill: otherwise both this leaf and
        // `rootPage` are transparent apart from their text, and root's rows show
        // through wherever this leaf's don't cover the same pixels mid-slide.
        .background(Color(white: 0.1))
    }

    /// The three layers of `trackPickerContent`, for `isTrackPickerPageHidden`.
    private enum TrackPickerLayer { case root, leaf, audioOffset }

    /// Whether a layer is parked or covered, and so hidden from accessibility.
    /// `.clipped()` hides a parked page from the eye only: its elements keep
    /// their frames, and on a window wider than the panel plus
    /// `trackPickerSlideOffset` (a closed iPhone Duo's 466pt) they sat inside
    /// it, where VoiceOver reached rows nobody could see. A covered page is
    /// the same. Applied to each page's `ScrollView` content as well as the
    /// page: hiding the page didn't reach into its scroll view (measured on
    /// iOS 27.1, 2026-10-28).
    private func isTrackPickerPageHidden(_ layer: TrackPickerLayer) -> Bool {
        switch layer {
        case .root: trackPickerPage != .root
        case .leaf: trackPickerPage == .root || trackPickerPage == .audioOffset
        case .audioOffset: trackPickerPage != .audioOffset
        }
    }

    /// `rootPage` as a permanent base layer with `leafPage` always mounted above
    /// it, pushed to `trackPickerSlideOffset` and clipped by the panel's bounds
    /// while `trackPickerPage == .root`, animated back to `0` otherwise.
    ///
    /// Plain `.offset(x:)` rather than `.transition`: `.id()` plus `.transition`
    /// animates outgoing and incoming as a matched pair with no way to hold one
    /// still, reading as a cross-dissolve, and a conditionally-mounted leaf needs
    /// `.animation(nil, value:)` on the container to stop its height animating,
    /// which cascades as the ambient transaction and kills the leaf's own
    /// transition. `.offset` has no insert/remove pairing and nothing to cascade.
    ///
    /// `trackPickerHeight` changes in the same `withAnimation` as
    /// `trackPickerPage`, so the resize and slide play as one motion.
    @ViewBuilder
    private var trackPickerContent: some View {
        ZStack(alignment: .topLeading) {
            // Each page is hidden from accessibility wherever it can't be
            // touched (`isTrackPickerPageHidden`).
            rootPage
                .accessibilityHidden(isTrackPickerPageHidden(.root))

            leafPage
                .offset(x: trackPickerPage == .root ? Self.trackPickerSlideOffset : 0)
                // Alongside the panel's `.clipped()` below: without this the
                // parked-off-screen leaf still intercepts taps meant for
                // `rootPage`.
                .allowsHitTesting(trackPickerPage != .root && trackPickerPage != .audioOffset)
                .accessibilityHidden(isTrackPickerPageHidden(.leaf))

            // A third level, over the Audio page, the same way.
            audioOffsetPage
                .offset(x: trackPickerPage == .audioOffset ? 0 : Self.trackPickerSlideOffset)
                .allowsHitTesting(trackPickerPage == .audioOffset)
                .accessibilityHidden(isTrackPickerPageHidden(.audioOffset))
        }
        .frame(idealWidth: Self.trackPickerIdealWidth, maxWidth: Self.trackPickerMaxWidth)
        .frame(height: trackPickerHeight, alignment: .top)
        .clipped()
        .foregroundStyle(.white)
        .background(Color(white: 0.1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
    }

    /// Audio Offset under Audio, with a back row to it. Always mounted, like
    /// `leafPage`; only reachable when there are tracks to choose as well.
    private var audioOffsetPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                navigateToTrackPickerPage(.audio)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("Audio Offset")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Back"))
            .accessibilityIdentifier(A11yID.Player.audioOffsetBack)
            divider
            ScrollView {
                if viewModel.audioOffset.isAvailable {
                    audioOffsetSection
                        .accessibilityHidden(isTrackPickerPageHidden(.audioOffset))
                }
            }
        }
        .frame(height: min(estimatedHeight(for: .audioOffset), trackPickerMaxHeight))
        .background(Color(white: 0.1))
    }

    private func backRow(for page: TrackPickerLeaf) -> some View {
        Button {
            navigateToTrackPickerPage(.root)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                Text(page == .audio ? String(localized: "Audio") : String(localized: "Subtitles"))
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // `.ignore`, not `.combine`: the leading chevron is decorative
        // wayfinding, and "Back" already conveys what the button does.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Back"))
    }

    private func leafTitleRow(for page: TrackPickerLeaf) -> some View {
        Text(page == .audio ? String(localized: "Audio") : String(localized: "Subtitles"))
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
    }

    /// A root-page row that drills into a leaf rather than selecting anything.
    /// Its trailing chevron, against a leaf row's checkmark, signals that, and
    /// `value` previews the leaf's current selection without the extra tap. The
    /// leading icon gives both rows a native Settings row's shape;
    /// `"captions.bubble"` is shared with `trackSelectionButton` as Apple's
    /// canonical subtitles glyph.
    private func navigationRow(
        systemImage: String, title: String, value: String, identifier: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: systemImage)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline)
                    Text(value)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // `.ignore`: the icon and chevron are decorative, and `value` is folded
        // into the label, there being no `.accessibilityValue` reader for a row
        // that navigates rather than adjusts in place.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(title), \(value)"))
        .accessibilityIdentifier(identifier)
    }

    /// A leaf page's track list, with dividers between entries but not after the
    /// last — the separator `List` would draw, hand-rolled since this view
    /// doesn't use `List`. `kind` feeds `A11yID.Player.trackOption(_:_:)`, the
    /// same string `rootPage`'s navigation row uses.
    @ViewBuilder
    private func trackRows(_ tracks: [PlaybackTrack], kind: String, onSelect: @escaping (PlaybackTrack) -> Void) -> some View {
        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
            if index > 0 { divider }
            selectionRow(
                title: track.title, metadata: track.metadata, isSelected: track.isSelected,
                identifier: A11yID.Player.trackOption(kind, track.id)
            ) {
                onSelect(track)
            }
        }
    }

    /// `metadata` renders as a `.footnote` line under `title` when present —
    /// `navigationRow`'s shape with a leading checkmark instead of a trailing
    /// chevron. `nil` collapses to one line rather than leaving a gap.
    private func selectionRow(title: String, metadata: String?, isSelected: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                // `.opacity` rather than an `if`, reserving the checkmark's width
                // so titles don't shift as selection moves between rows.
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .opacity(isSelected ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline)
                        .multilineTextAlignment(.leading)
                    if let metadata {
                        Text(metadata)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // `.ignore` — the checkmark is purely visual state (`.opacity`, not
        // an `if`, so it's always present in the tree either way); the
        // *actual* selected state a VoiceOver user needs is exposed via
        // `.isSelected` below instead, not left to a shape/opacity a screen
        // reader can't perceive at all.
        .accessibilityElement(children: .ignore)
        // Format abbreviations in words: "DD+" was read as letters.
        .accessibilityLabel(MediaItem.spokenFormats(in: metadata.map { String(localized: "\(title), \($0)") } ?? title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var divider: some View {
        Divider().overlay(Color.white.opacity(0.15))
    }

    private var currentAudioTrackTitle: String {
        if !hasAudioChoice, viewModel.audioOffset.isAvailable {
            return AudioOffsetFormat.value(viewModel.audioOffset.milliseconds)
        }
        return viewModel.audioTracks.first(where: \.isSelected)?.title ?? String(localized: "Default")
    }

    /// A section's name inside a leaf page, as the Apple TV's Audio tab
    /// heads its two columns.
    private func sectionHeading(_ title: LocalizedStringKey, id: String) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white.opacity(0.6))
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(id)
    }

    /// Audio Offset (spec section 5, with the Apple TV's order: Benjamin,
    /// 2026-10-18): the This Title | All Titles toggle, the Offset row, and
    /// Reset to Global, shown only under This Title. On the Audio page under
    /// its heading when there's one track, else on `audioOffsetPage`. Hand-built capsules, not
    /// a system `Stepper`/`Picker`, whose light chrome breaks this dark panel
    /// for the reasons `trackSelectionButton`'s doc comment gives.
    private var audioOffsetSection: some View {
        let offset = viewModel.audioOffset
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                scopeSegment("This Title", scope: .thisTitle, key: "thisTitle")
                scopeSegment("All Titles", scope: .allTitles, key: "allTitles")
            }
            .padding(.horizontal, 16)
            .frame(minHeight: audioOffsetScopeHeight)
            divider
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Offset").font(.subheadline)
                    Text(verbatim: "\(AudioOffsetFormat.value(offset.milliseconds)) · \(AudioOffsetFormat.hint(offset.milliseconds))")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6))
                }
                // One adjustable element for VoiceOver, named as the feature
                // ("Offset" alone says nothing out of context).
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Audio Offset"))
                .accessibilityValue(Text(verbatim: AudioOffsetFormat.spoken(offset.milliseconds)))
                .accessibilityAdjustableAction { direction in
                    onInteract()
                    switch direction {
                    case .increment: offset.step(by: 1)
                    case .decrement: offset.step(by: -1)
                    @unknown default: break
                    }
                }
                .accessibilityIdentifier(A11yID.Player.audioOffsetValue)
                Spacer()
                offsetStepButton("minus", steps: -1, enabled: offset.canDecrease,
                                 label: "Decrease Audio Offset", id: A11yID.Player.audioOffsetDecrease)
                offsetStepButton("plus", steps: 1, enabled: offset.canIncrease,
                                 label: "Increase Audio Offset", id: A11yID.Player.audioOffsetIncrease)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: audioOffsetRowHeight)
            if offset.scope == .thisTitle {
                divider
                Button {
                    onInteract()
                    offset.resetToGlobal()
                } label: {
                    Label("Reset to Global", systemImage: "arrow.uturn.backward")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!offset.hasTitleOffset)
                .opacity(offset.hasTitleOffset ? 1 : 0.4)
                .accessibilityIdentifier(A11yID.Player.audioOffsetReset)
            }
        }
    }

    /// − or +, repeating while held. Named buttons as well as the adjustable
    /// row, for Voice Control and Switch Control, which can't adjust.
    private func offsetStepButton(_ symbol: String, steps: Int, enabled: Bool, label: LocalizedStringKey, id: String) -> some View {
        Button {
            onInteract()
            viewModel.audioOffset.step(by: steps)
        } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 36)
                .background(Capsule().fill(Color.white.opacity(0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
    }

    private func scopeSegment(_ title: LocalizedStringKey, scope: AudioOffsetScope, key: String) -> some View {
        let isOn = viewModel.audioOffset.scope == scope
        return Button {
            onInteract()
            viewModel.audioOffset.setScope(scope)
        } label: {
            Text(title)
                .font(.subheadline.weight(isOn ? .semibold : .regular))
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(Capsule().fill(Color.white.opacity(isOn ? 0.24 : 0.06)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(A11yID.Player.audioOffsetScope(key))
    }

    private var currentSubtitleTrackTitle: String {
        viewModel.subtitleTracks.first(where: \.isSelected)?.title ?? String(localized: "Off")
    }

    /// The rewind/play-pause/forward row — swapped for a centered spinner
    /// while `isBuffering`, rather than leaving the play/pause button
    /// showing a state that isn't actually available yet (tapping play
    /// mid-buffer did nothing perceptible, which read as broken rather than
    /// "in progress"). Covers `.idle` (still fetching the item/playback
    /// info/stream URL over the network — `PlayerViewModel.state` stays
    /// `.idle` for that entire window, since nothing updates it until
    /// `engine.load(url:)` is actually reached; without this the transport
    /// row showed a plain, tappable-looking Play button with no indication
    /// anything was happening, most visibly while offline, where that
    /// window can run long enough to be mistaken for a dead screen), the
    /// initial buffer on load/resume (`.loading`), an in-progress scrub
    /// (`.seeking`), an ordinary mid-playback rebuffer (`.buffering`), and
    /// a dropped/retrying source connection (`.reconnecting` — labeled
    /// distinctly below, rather than reading as an unexplained generic
    /// stall).
    @ViewBuilder
    private var transportControls: some View {
        if isBuffering {
            VStack(spacing: 8) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .scaleEffect(1.6)
                if viewModel.state == .reconnecting {
                    Text("Reconnecting…")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(secondaryTextOpacity))
                        .accessibilityIdentifier(A11yID.Player.reconnecting)
                }
            }
            // Matches the play/pause button's footprint, so nothing shifts when
            // this swaps in and out.
            .frame(height: transportSize)
        } else {
            HStack(spacing: 40) {
                Button {
                    onInteract()
                    viewModel.seek(to: Self.skipped(from: displayedTime, by: -1, duration: viewModel.duration))
                } label: {
                    Image(systemName: "gobackward.10")
                        // `.system(size:)` rather than `.title`: identical at
                        // the default text size but scaled in lockstep with the
                        // play/pause glyph and the frame, so skip can neither
                        // overtake the primary control nor outgrow its target.
                        .font(.system(size: skipGlyphSize))
                        // The same 44pt tap target every icon button here uses.
                        .frame(width: transportSize, height: transportSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "Rewind 10 Seconds"))
                .accessibilityIdentifier(A11yID.Player.skipBackwardButton)

                Button {
                    onInteract()
                    viewModel.togglePlayPause()
                } label: {
                    Image(systemName: viewModel.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: playGlyphSize))
                        .frame(width: transportSize, height: transportSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(viewModel.state == .playing ? String(localized: "Pause") : String(localized: "Play"))
                .accessibilityIdentifier(A11yID.Player.playPauseButton)

                Button {
                    onInteract()
                    viewModel.seek(to: Self.skipped(from: displayedTime, by: 1, duration: viewModel.duration))
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: skipGlyphSize))
                        .frame(width: transportSize, height: transportSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "Fast Forward 10 Seconds"))
                .accessibilityIdentifier(A11yID.Player.skipForwardButton)
            }
            .foregroundStyle(.white)
            // The middle of the screen is the region `backgroundGradient` covers
            // neither end of, so these sit on raw video — where the contrast
            // measurement was worst.
            .modifier(controlScrim)
        }
    }

    private var isBuffering: Bool {
        viewModel.state == .idle || viewModel.state == .loading || viewModel.state == .seeking
            || viewModel.state == .buffering || viewModel.state == .reconnecting
    }

    /// Logo preferred, pinned top-left, as `BackdropLogoOverlay` does on the
    /// detail pages. Falls back to plain title text when the item has no logo or
    /// `LogoImageView` fails to load it. Contrast against the video comes from
    /// the overlay's background gradient.
    ///
    /// A downloaded item's `logoImageURL` is always `nil`, its synthetic
    /// `BaseItemDto` carrying no `imageTags`, so the offline logo travels
    /// separately as a file URL. `isFileURL` branches to `LocalFileImage`: a
    /// local read is synchronous, so there is no load latency for a fade-in to
    /// hide.
    ///
    /// Episodes always get an "S1:E4 · Episode Name" line below the first,
    /// falling back to the episode name alone without numbering, so the episode
    /// stays identifiable when the logo above names only the show. The first
    /// line still prefers the logo, falling back — for episodes only, since a
    /// movie's title already is that name — to the show's title text.
    @ViewBuilder
    private var titleRow: some View {
        if let item = viewModel.item {
            ZStack(alignment: .topLeading) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        // A trailer (#34) names itself: "Trailer - A Grand Day Out".
                        if let trailerTitle = viewModel.trailerTitle {
                            titleText(trailerTitle)
                        } else if let logoURL = viewModel.offlineLogoURL ?? item.logoImageURL {
                            if logoURL.isFileURL {
                                LocalFileImage(url: logoURL, contentMode: .fit)
                                    .frame(maxWidth: 240, maxHeight: 60, alignment: .leading)
                            } else {
                                #if DEBUG
                                LogoImageView(
                                    url: logoURL, fallback: titleText(item.railTitle),
                                    onFallbackVisibilityChange: { isLogoFallbackVisible = $0 }
                                )
                                .frame(maxWidth: 240, maxHeight: 60, alignment: .leading)
                                #else
                                LogoImageView(url: logoURL, fallback: titleText(item.railTitle))
                                    .frame(maxWidth: 240, maxHeight: 60, alignment: .leading)
                                #endif
                            }
                        } else if item.kind == .episode {
                            titleText(item.railTitle)
                        } else {
                            titleText(item.name)
                        }

                        if item.kind == .episode, let episodeSubtitle = item.railSubtitle {
                            episodeSubtitleText(episodeSubtitle)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
                // `.ignore` plus an explicit label, as the card views use.
                // Necessary because the logo replaces the title text, and
                // `LogoImageView` renders a bare `Image` with no label — leaving
                // a VoiceOver user no name for what is playing, the one thing
                // this row exists to say. `AccessibilityAuditTests` catches it.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(viewModel.trailerTitle ?? item.accessibilityDescription)
                .accessibilityIdentifier(A11yID.Player.title)

                #if DEBUG
                // Test-only, and a sibling of the `.ignore`-collapsed `HStack`
                // rather than a descendant, so it isn't swallowed the same way.
                if UITestConfiguration.isActive, isLogoFallbackVisible {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityIdentifier(A11yID.Media.heroLogoFallbackVisible)
                }
                #endif
            }
        }
    }

    private func titleText(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(.white)
            .lineLimit(1)
    }

    private func episodeSubtitleText(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.white.opacity(secondaryTextOpacity))
            .lineLimit(1)
    }

    /// Progress track with timestamps at either end rather than on a row below.
    /// The trailing timestamp doubles as a button (see `showRemainingTime`).
    private var scrubberBar: some View {
        VStack(spacing: 4) {
            // 16, not 8: the 20pt thumb straddles the track's edge and overflows
            // the declared bounds at either extreme, overlapping the timestamps.
            // Symmetric here rather than one-sided on `scrubberTrack`, so both
            // ends keep equal spacing.
            HStack(spacing: 16) {
                // Both labels reserve the widest string `formatTime` can
                // produce, via an invisible reference inside a `ZStack` rather
                // than a hardcoded width, so it still tracks Dynamic Type.
                // Without it, crossing an hour/minute digit boundary changes
                // each label's natural width and pushes `scrubberTrack`'s bounds
                // with it. Each label aligns toward the scrubber so its digits
                // grow away from the track, which also keeps
                // `ScrubThumbnailPreview`'s drag-to-offset math stable.
                ZStack(alignment: .trailing) {
                    Text("9:59:59").monospacedDigit().hidden()
                    Text(Self.formatTime(displayedTime)).monospacedDigit()
                }
                // A bare "1:23:45" reads as disconnected digits, so this needs a
                // spoken "current position" lead-in rather than the value alone.
                // `.updatesFrequently` is the standard trait for a live-updating
                // timer and stops VoiceOver re-announcing on every one of
                // `displayedTime`'s ~10Hz ticks while focused.
                .accessibilityLabel(String(localized: "Current position: \(Self.spokenTime(displayedTime))"))
                .accessibilityIdentifier(A11yID.Player.elapsedLabel)
                .accessibilityAddTraits(.updatesFrequently)

                scrubberTrack

                Button {
                    showRemainingTime.toggle()
                } label: {
                    ZStack(alignment: .leading) {
                        Text("-9:59:59").monospacedDigit().hidden()
                        Text(endTimeText).monospacedDigit()
                    }
                    // Pads the timestamp to 44pt; it measured 51×14.5pt, under
                    // even the 28pt floor. Must go on the label: a button
                    // hit-tests where its label paints, so a frame outside the
                    // `Button` grows the layout and the accessibility frame while
                    // leaving the real target text-sized. Layout-neutral, since
                    // `scrubberTrack` already makes this row 44pt tall.
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(endTimeAccessibilityLabel)
                .accessibilityIdentifier(A11yID.Player.remainingLabel)
                .accessibilityHint(String(localized: "Double tap to toggle between remaining time and total duration"))
                .accessibilityAddTraits(.updatesFrequently)
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(secondaryTextOpacity))

            // Chapter button leading, video format trailing. The format label
            // used to sit ABOVE the scrubber, which put it inside the band
            // `SubtitleOverlayView` clears for the transport row — so a
            // subtitle and "Dolby Vision" drew on top of each other whenever
            // the controls were up. Below the scrubber it is outside that
            // clearance entirely.
            //
            // The row renders for either piece alone: chapters are optional
            // (`MediaItem.chapters` already collapses Jellyfin's
            // single-dummy-chapter case to empty) and the format is nil for
            // SDR, so neither can be assumed present to hold the other's side.
            if !viewModel.chapters.isEmpty || viewModel.videoFormatDescription != nil || showsEpisodesButton {
                HStack {
                    if !viewModel.chapters.isEmpty {
                        chapterButton
                    }
                    if showsEpisodesButton {
                        episodesButton
                    }
                    Spacer()
                    if let format = viewModel.videoFormatDescription {
                        Text(format)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(isIncreasedContrast ? 1 : 0.7))
                    }
                }
            }
        }
        .padding()
        // Reports where its TOP edge sits, in global coordinates, so
        // `SubtitleOverlayView` can clear exactly this instead of guessing.
        //
        // Its top edge rather than its height, because the two are not
        // interchangeable here: this overlay respects the safe area while the
        // subtitle overlay deliberately ignores it, so the chrome is not flush
        // with the bottom of the subtitle overlay's coordinate space and a
        // height alone under-clears by the safe-area inset. The height is not
        // fixed either — the chapter/format row is present only for content
        // that has chapters or a video format to name, a ~48pt swing.
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: BottomChromeTopKey.self,
                    value: proxy.frame(in: .global).minY
                )
            }
            // `content`'s blank-space tap catcher sits behind this whole
            // overlay; a hit-testable background would silently swallow taps
            // meant for it (see `backgroundGradient`).
            .allowsHitTesting(false)
        )
        // Once per transition into a newly snapped chapter while dragging.
        // `.light` matches a boundary passing under a finger, against the
        // heavier `.impact` used for a long-press committing to an action.
        .sensoryFeedback(.impact(weight: .light), trigger: chapterSnapHapticTrigger)
    }

    /// Opens `EpisodeListOverlay` (#33); styled as `chapterButton`, beside it.
    private var episodesButton: some View {
        Button {
            onInteract()
            withAnimation(ChapterPickerOverlay.animation) { isShowingEpisodeList = true }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "rectangle.stack")
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text("Episodes")
                    .font(.caption)
                    .lineLimit(1)
                Image(systemName: "chevron.up")
                    .font(.caption2)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(isIncreasedContrast ? 0.32 : 0.15), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityHint(String(localized: "Double tap to choose another episode"))
        .accessibilityIdentifier(A11yID.Player.episodesButton)
    }

    /// The current chapter's name as a button opening `ChapterPickerOverlay`.
    /// Falls back to a plain "Chapters" label in the one case `currentChapter`
    /// can be `nil` with chapters present: a playhead before the first chapter's
    /// start, possible for a file whose chapter track begins late.
    private var chapterButton: some View {
        Button {
            onInteract()
            withAnimation(ChapterPickerOverlay.animation) { isShowingChapterPicker = true }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "list.bullet")
                    .font(.caption2)
                Text(viewModel.currentChapter?.name ?? String(localized: "Chapters"))
                    .font(.caption)
                    .lineLimit(1)
                Image(systemName: "chevron.up")
                    .font(.caption2)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(isIncreasedContrast ? 0.32 : 0.15), in: Capsule())
            // Pads the capsule to a 44pt target height, as every control here
            // does: a narrowly-missed control misfires a dismiss.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        // Folded into the label rather than exposed as `.accessibilityValue`:
        // this button navigates rather than adjusting in place, the distinction
        // `navigationRow` draws. An empty value would read as a stray pause
        // whenever `currentChapter` is nil.
        .accessibilityLabel(
            viewModel.currentChapter.map { String(localized: "Chapters, currently \($0.name)") }
                ?? String(localized: "Chapters")
        )
        .accessibilityHint(String(localized: "Double tap to choose a chapter"))
        .accessibilityIdentifier(A11yID.Player.chaptersButton)
    }

    /// Hand-drawn rather than a `Slider`, whose `.tint()` styles only the
    /// elapsed portion — the remaining portion always renders in a low-opacity
    /// system gray that reads as barely there against a dark video frame.
    /// Drawing both segments allows `.opacity(0.35)` against full white for
    /// elapsed, rather than another background layer behind the whole bar.
    private var scrubberTrack: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let fraction = viewModel.duration > 0 ? min(1, max(0, displayedTime / viewModel.duration)) : 0

            ZStack(alignment: .leading) {
                // Each segment declares `height: 4` itself rather than taking it
                // from the enclosing `ZStack`, so the 20pt thumb below can't drag
                // the track taller: a shared parent frame sizes to its largest
                // child before applying the frame to children individually.
                Capsule()
                    .fill(Color.white.opacity(isIncreasedContrast ? 0.6 : 0.35))
                    .frame(height: 4)

                Capsule()
                    .fill(Color.white)
                    .frame(width: width * fraction, height: 4)

                // Chapter boundaries, over both track segments and under the
                // thumb. Filtered on `startSeconds > 0` rather than by index:
                // what's worth skipping is a divider at the track's leading edge,
                // which reads as a rendering artifact, whichever chapter is
                // there. Dark rather than white so it stays visible against the
                // filled segment too. Gated on `isChaptersInScrubberEnabled`,
                // which leaves the current-chapter button and picker available.
                if isChaptersInScrubberEnabled {
                    ForEach(viewModel.chapters.filter { $0.startSeconds > 0 }) { chapter in
                        Rectangle()
                            .fill(Color.black.opacity(0.5))
                            .frame(width: Self.chapterDividerWidth, height: 4)
                            .offset(x: chapterBoundaryX(for: chapter, width: width) - Self.chapterDividerWidth / 2)
                    }
                }

                // Much larger than the 4pt track, as a native `Slider`'s thumb
                // is: on a real device this is the finger target. The shadow,
                // rather than a stroke, is what separates it from the elapsed
                // segment — both are solid white, so without it the thumb reads
                // as the track's leading end looking fatter, not as a handle.
                Circle()
                    .fill(Color.white)
                    .frame(width: 20, height: 20)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(x: width * fraction - 10)
            }
            .frame(maxHeight: .infinity)
            // `.overlay`, not a fourth `ZStack` sibling: a `ZStack` sizes to its
            // largest child, so the bubble's ~114pt natural height inflated the
            // track's reported height even though `.offset` only moves where it
            // renders, visibly dropping the scrubber row on every drag. An
            // `.overlay` is layout-inert and can't affect the base view's size.
            .overlay(alignment: .leading) {
                // Gated on `isDraggingScrubber`, not `isScrubbing`, which stays
                // `true` past finger-lift while a seek lands and would leave a
                // stale bubble on screen. Clamped so its 160pt width stays inside
                // the track at either extreme, where — unlike the thumb — it
                // would otherwise clip off-screen.
                if isDraggingScrubber, viewModel.supportsScrubThumbnails {
                    ScrubThumbnailPreview(
                        image: scrubThumbnailImage,
                        timeText: Self.formatTime(scrubTime),
                        // Reads `scrubTime`, already snapped when a snap is
                        // active, rather than tracking `snappedChapterIndex`:
                        // the two agree by construction, and this also names the
                        // chapter while dragging through one.
                        chapterName: viewModel.chapters.chapter(at: scrubTime)?.name
                    )
                        .offset(
                            x: min(
                                max(width * fraction - ScrubThumbnailPreview.width / 2, 0),
                                width - ScrubThumbnailPreview.width
                            ),
                            // Clears the thumb and the finger on it: roughly half
                            // the bubble's height plus the thumb's half-height,
                            // measured from the track-centered baseline
                            // `.overlay(alignment: .leading)` gives.
                            y: -90
                        )
                }
            }
            // The visible track is 4pt but the drag target spans the whole
            // `GeometryReader` frame, matching a `Slider`'s real tap target.
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        // Resets `PlayerView`'s auto-hide countdown: a long slow
                        // drag would otherwise outlast the 3-second timer and
                        // fade the scrubber out from under the finger.
                        onInteract()
                        isDraggingScrubber = true
                        isScrubbing = true
                        // A soft pull, not a detent: within `chapterSnapRadius`
                        // of a boundary the displayed and seek time lock to that
                        // chapter's start, while the finger keeps driving the raw
                        // position with no added resistance, so leaving the zone
                        // resumes free scrubbing. Tested in pixel space rather
                        // than time, so the pull feels the same on a 20-minute
                        // episode and a 3-hour film.
                        if let snapped = snappedChapter(forDragX: drag.location.x, width: width) {
                            scrubTime = snapped.chapter.startSeconds
                            if snappedChapterIndex != snapped.index {
                                snappedChapterIndex = snapped.index
                                chapterSnapHapticTrigger.toggle()
                            }
                        } else {
                            let newFraction = min(1, max(0, drag.location.x / width))
                            scrubTime = newFraction * viewModel.duration
                            // Cleared without the haptic: a tick on the way out
                            // would double every pass-through into a buzz-buzz.
                            snappedChapterIndex = nil
                        }
                        requestScrubThumbnail(at: scrubTime)
                    }
                    .onEnded { _ in
                        // So the next drag's first frame inside the same boundary
                        // counts as a fresh entry and ticks again.
                        snappedChapterIndex = nil
                        // `isScrubbing` stays `true` here; see the `onChange`s
                        // below.
                        onInteract()
                        isDraggingScrubber = false
                        scrubThumbnailTask?.cancel()
                        viewModel.seek(to: scrubTime)
                    }
            )
        }
        .frame(height: 44)
        // A `Slider` gets VoiceOver adjustability for free; this hand-rolled
        // replacement must spell it out so scrubbing isn't a regression.
        .accessibilityElement()
        .accessibilityLabel(Text("Playback position"))
        .accessibilityIdentifier(A11yID.Player.scrubber)
        .accessibilityValue(Text(Self.formatTime(displayedTime)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: viewModel.seek(to: Self.skipped(from: displayedTime, by: 1, duration: viewModel.duration))
            case .decrement: viewModel.seek(to: Self.skipped(from: displayedTime, by: -1, duration: viewModel.duration))
            @unknown default: break
            }
        }
        // `viewModel.seek(to:)` is async — the engine reports its own
        // `.seeking` state and only pushes the new `currentTime` once the
        // seek actually lands, both some time after `onEnded` fires above.
        // Clearing `isScrubbing` synchronously in `onEnded` (the original
        // approach) made `displayedTime` fall back to `viewModel.currentTime`
        // immediately — still the *pre-seek* position for that gap — so the
        // thumb visibly snapped back to where playback had been before
        // jumping forward again once the real update arrived. Keeping
        // `isScrubbing` on through that gap keeps the thumb pinned exactly
        // where the user left it; these two `onChange`s are what eventually
        // let go of it again, once there's real evidence the seek landed
        // rather than on a fixed timer that could fire too early or too late.
        //
        // Two independent signals, either sufficient on its own, since
        // neither is individually guaranteed: a very small seek might never
        // visibly enter `.seeking` before the matching time update arrives
        // (the state-based check would never fire), while a target that
        // lands exactly between two clock ticks could in principle skip past
        // the epsilon window given engine-side rounding (the time-based
        // check would never fire). `!isDraggingScrubber` on both guards
        // against a stray match landing mid-drag, before `onEnded` has even
        // issued the seek this is meant to be watching for.
        .onChange(of: viewModel.currentTime) { _, newTime in
            guard isScrubbing, !isDraggingScrubber else { return }
            if abs(newTime - scrubTime) < 1.0 {
                isScrubbing = false
            }
        }
        // The offset settles before applying; closing the panel applies it
        // at once (`AudioOffsetController.flush`).
        .onChange(of: isShowingTrackPicker) { _, showing in
            if !showing { viewModel.audioOffset.flush() }
        }
        // Reset comes and goes with the scope, so the Audio page's height
        // follows it.
        .onChange(of: viewModel.audioOffset.scope) {
            guard trackPickerPage == .audio || trackPickerPage == .audioOffset else { return }
            withAnimation(Self.trackPickerNavigationAnimation) {
                trackPickerHeight = min(estimatedHeight(for: trackPickerPage), trackPickerMaxHeight)
            }
        }
        .onChange(of: viewModel.state) { oldState, newState in
            guard isScrubbing, !isDraggingScrubber else { return }
            if oldState == .seeking, newState != .seeking {
                isScrubbing = false
            }
        }
        // SwiftUI only auto-cancels a `.task { }`-modifier Task on
        // disappearance, not a plain `Task` stored in `@State` like
        // `scrubThumbnailTask` — without this, closing the player mid-drag
        // (before a throttled fetch has fired) would leave that fetch/crop
        // running to completion against a state box nobody can ever render
        // from again. Harmless (no crash), just wasted network/CPU work
        // with no observer left.
        .onDisappear {
            scrubThumbnailTask?.cancel()
        }
    }

    /// Chapter-boundary divider thickness on the scrubber track — thin
    /// enough to read as a tick mark rather than a second thumb, but not
    /// hairline, which disappears against the filled segment.
    private static let chapterDividerWidth: CGFloat = 1.5

    /// How close (in points along the track, **not** in seconds) a drag has
    /// to come to a chapter boundary before the magnetic snap engages.
    ///
    /// Pinned at exactly 6pt by interactive validation against a throwaway
    /// browser prototype of this scrubber, not derived from anything — the
    /// design's own first guess was 16-20pt and was rejected in favor of
    /// this after trying both by hand. Don't widen it without re-running
    /// that comparison; the whole point of a *soft* pull is that it stays
    /// unnoticeable until you're essentially on the boundary already.
    private static let chapterSnapRadius: CGFloat = 6

    /// Where a chapter's start sits along the track, in points. Clamped to
    /// `[0, 1]` before scaling so a chapter start beyond the reported
    /// duration (possible mid-load, before `duration` settles) can't draw a
    /// divider off the end of the track.
    private func chapterBoundaryX(for chapter: Chapter, width: CGFloat) -> CGFloat {
        guard viewModel.duration > 0 else { return 0 }
        return width * min(1, max(0, chapter.startSeconds / viewModel.duration))
    }

    /// The chapter whose boundary the drag is currently within
    /// `chapterSnapRadius` of, plus its index — `nil` when there's no
    /// chapter in range, no chapters at all, or no duration to place them
    /// against yet. The *nearest* one wins when two boundaries are both in
    /// range (chapter-dense content at a short runtime), so the snap can
    /// never flip between two candidates on jitter alone.
    ///
    /// `x` is clamped to the track before measuring, so dragging past either
    /// end doesn't drift out of the first/last chapter's snap zone.
    ///
    /// `nil` unconditionally when `isChaptersInScrubberEnabled` is off: the one
    /// choke point for that setting on the drag side, so `.onChanged` needs no
    /// check of its own and falls into its plain unsnapped `else` branch.
    private func snappedChapter(forDragX x: CGFloat, width: CGFloat) -> (index: Int, chapter: Chapter)? {
        guard isChaptersInScrubberEnabled, viewModel.duration > 0, !viewModel.chapters.isEmpty else { return nil }
        let clampedX = min(max(x, 0), width)
        var best: (index: Int, chapter: Chapter, distance: CGFloat)?
        for (index, chapter) in viewModel.chapters.enumerated() {
            let distance = abs(chapterBoundaryX(for: chapter, width: width) - clampedX)
            guard distance <= Self.chapterSnapRadius else { continue }
            if best == nil || distance < best!.distance {
                best = (index, chapter, distance)
            }
        }
        guard let best else { return nil }
        return (best.index, best.chapter)
    }

    /// How often `requestScrubThumbnail(at:)` allows a fetch to actually
    /// fire during a continuous drag.
    private static let scrubThumbnailThrottleInterval: TimeInterval = 0.12

    /// Throttled scrub-thumbnail fetch, called from every drag tick.
    ///
    /// A throttle rather than a debounce: a debounce fires only once input goes
    /// quiet, so a fast sustained drag could never fire until the finger pauses.
    /// This fires immediately when `scrubThumbnailThrottleInterval` has passed
    /// since the last fetch started — wall-clock time, unrelated to tick
    /// frequency — and otherwise schedules one trailing fetch for when the window
    /// is up. Ticks in between only update `pendingScrubSeconds`, which that
    /// scheduled fetch reads, so a burst collapses into one fetch at the drag's
    /// latest position rather than a stale one.
    ///
    /// A no-op when `supportsScrubThumbnails` is false, matching
    /// `scrubberTrack`'s gate on rendering the bubble.
    private func requestScrubThumbnail(at seconds: TimeInterval) {
        guard viewModel.supportsScrubThumbnails else { return }
        pendingScrubSeconds = seconds
        guard scrubThumbnailTask == nil else { return }

        let elapsed = lastScrubThumbnailFireDate.map { Date().timeIntervalSince($0) } ?? .greatestFiniteMagnitude
        let delay = max(0, Self.scrubThumbnailThrottleInterval - elapsed)
        scrubThumbnailTask = Task {
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled else {
                scrubThumbnailTask = nil
                return
            }
            lastScrubThumbnailFireDate = Date()
            let requested = pendingScrubSeconds ?? seconds
            let image = await viewModel.scrubThumbnail(atSeconds: requested)
            // `nil` means not yet available rather than no thumbnail, so only a
            // successful result overwrites what is showing.
            if !Task.isCancelled, let image {
                scrubThumbnailImage = image
            }
            scrubThumbnailTask = nil
        }
    }

    /// The trailing timestamp: total duration, or a countdown to the end once
    /// `showRemainingTime` is on. Reads `displayedTime`, so the countdown tracks
    /// a scrub in progress as well as normal playback.
    private var endTimeText: String {
        guard showRemainingTime else { return Self.formatTime(viewModel.duration) }
        return "-" + Self.formatTime(max(0, viewModel.duration - displayedTime))
    }

    /// `endTimeText`'s spoken counterpart, with a context lead-in that switches
    /// between the button's remaining and total states rather than reading the
    /// same either way.
    private var endTimeAccessibilityLabel: String {
        guard showRemainingTime else {
            return String(localized: "Total duration: \(Self.spokenTime(viewModel.duration))")
        }
        return String(localized: "Remaining time: \(Self.spokenTime(max(0, viewModel.duration - displayedTime)))")
    }

    /// The scrub-in-progress position while `isScrubbing`, else the live playback
    /// position. `isScrubbing` covers more than the drag touch — it stays on
    /// through the issued seek landing — so this reads `scrubTime` for that whole
    /// window, not only while a finger is down.
    private var displayedTime: TimeInterval {
        isScrubbing ? scrubTime : viewModel.currentTime
    }

    private static func formatTime(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0 else { return "0:00" }
        let totalSeconds = Int(time)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// `formatTime`'s spoken counterpart, "1 hour, 23 minutes, 45 seconds" rather
    /// than "1:23:45", used only in an `.accessibilityLabel`. VoiceOver reads a
    /// colon-separated clock as digits well enough; what the two scrubber
    /// timestamps need is the position-versus-remaining-versus-total lead-in.
    private static func spokenTime(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0 else { return String(localized: "0 seconds") }
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.zeroFormattingBehavior = .dropAll
        guard let result = formatter.string(from: time), !result.isEmpty else {
            return String(localized: "0 seconds")
        }
        return result
    }
}

/// A dark halo keeping a white glyph legible over whatever video frame is
/// underneath. `PlayerControlsOverlay.controlScrim` is its only builder and
/// carries the measurements.
///
/// A `ViewModifier` rather than a `.shadow(...)` per call site so the top button
/// row and transport row can't drift apart, and the Increase Contrast branch
/// lives in one place.
private struct ControlScrim: ViewModifier {
    let opacity: Double
    let radius: CGFloat

    /// Two stacked passes. A `.shadow` is a blur, so its effective alpha at the
    /// glyph's edge — the only place legibility is decided — is far below its
    /// nominal opacity: on a bright frame, one pass at 0.65/4 lifted the adjacent
    /// pixel from 198 to 167, a 2.41:1 ratio against the white glyph where the
    /// 3:1 floor needs ≤149. Compositing twice roughly squares the transmission
    /// at the edge without widening the halo into a visible smudge.
    func body(content: Content) -> some View {
        content
            .shadow(color: .black.opacity(opacity), radius: radius)
            .shadow(color: .black.opacity(opacity), radius: radius)
    }
}
