import XCTest

/// Deeper Player coverage than `SmokeJourneyTests.testPlayingAndClosingAnItem`
/// — transport, the track picker, the chapter picker, and Stats for Nerds.
///
/// All of them run against `PreviewPlaybackEngine` (see `PlaybackEngineFactory`),
/// not real media — its canned, hardcoded audio/subtitle tracks (ids 0/1
/// either way) are what these tests select against, not anything from
/// `UITestFixtureLibrary`'s own `MediaSourceInfo`. So these tests assert what
/// the fake can prove — a leaf's row list is reachable and tapping one
/// dismisses the picker, exactly like a real selection would.
///
/// The fake's `selectAudioTrack(id:)`/`selectSubtitleTrack(id:)` were once
/// no-ops that never flipped `isSelected`; they now track the selection,
/// because the authored-ASS path hangs off the subtitle one and would
/// otherwise be unreachable from a UI test (see
/// `StyledSubtitleJourneyTests`). What the fake still gives up is decode,
/// HDR, transcode and seek behaviour — `PlaybackEngineFactory`'s doc
/// comment has the full list.
final class PlayerJourneyTests: UITestCase {
    private func openPlayer(scenario: String = "standard") -> PlayerScreen {
        launch(scenario: scenario)
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        AssetDetailScreen(app: app).play()
        let player = PlayerScreen(app: app)
        player.awaitControls()
        return player
    }

    func testSkipForwardAdvancesElapsedTime() {
        let player = openPlayer()

        let before = player.elapsedLabel.label
        player.skipForwardButton.tap()

        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", before),
            object: player.elapsedLabel
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [changed], timeout: Self.defaultTimeout), .completed,
            "Skipping forward should advance the elapsed-time label."
        )
    }

    /// Both skips jump 10s, as the Apple TV's do (Benjamin, 2026-10-07; they
    /// were 15s back and 30s forward). Read off the scrubber's value, the
    /// unlocalized "m:ss" position; the fake engine plays on at 1x, so the
    /// bounds leave room for a few seconds of playback, never for 30.
    func testSkipButtonsJumpTenSeconds() {
        let player = openPlayer()
        func position() -> Double? {
            let parts = ((player.scrubber.value as? String) ?? "").split(separator: ":").compactMap { Double($0) }
            return parts.count >= 2 ? parts.reduce(0) { $0 * 60 + $1 } : nil
        }
        func waitForPosition(_ range: ClosedRange<Double>, _ message: String) {
            let reached = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in position().map(range.contains) ?? false },
                object: nil
            )
            XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: 5), .completed, message)
        }
        guard let start = position() else { return XCTFail("Unreadable scrubber value") }

        player.skipForwardButton.tap()
        waitForPosition((start + 9)...(start + 15), "Forward skips 10s on from \(start)s")
        guard let ahead = position() else { return XCTFail("Unreadable scrubber value") }

        player.skipBackwardButton.tap()
        waitForPosition((ahead - 11)...(ahead - 5), "Back skips 10s from \(ahead)s")
    }

    /// Opens the track picker, drills into each leaf, and taps a row —
    /// proving the panel is drivable at all (root → leaf → dismiss) rather
    /// than the actual audio/subtitle decision, which `PreviewPlaybackEngine`
    /// doesn't track (see this file's doc comment).
    func testTrackPickerNavigatesBothLeavesAndDismissesOnSelection() {
        let player = openPlayer()

        player.tracksButton.tap()
        player.trackNavigationRow("audio").awaitExistence("the Audio navigation row")
        player.trackNavigationRow("subtitle").awaitExistence("the Subtitles navigation row")

        player.trackNavigationRow("audio").tap()
        let audioOption = player.trackOption("audio", 1)
        audioOption.awaitExistence("the second audio track row")
        audioOption.tap()
        audioOption.awaitDisappearance("the track picker after selecting an audio track")

        player.tracksButton.tap()
        player.trackNavigationRow("subtitle").awaitExistence("the Subtitles navigation row")
        player.trackNavigationRow("subtitle").tap()
        player.subtitleOffOption.awaitExistence("the subtitle leaf's Off row")
        player.subtitleOffOption.tap()
        player.subtitleOffOption.awaitDisappearance("the track picker after selecting a subtitle track")
    }

    /// The offset, a page of its own under Audio when there's a track to
    /// choose too: + steps 10 ms, Reset (shown only under This Title) goes
    /// back to the global value, All Titles edits the global value, and a
    /// title's own offset survives a relaunch.
    func testAudioOffsetStepsScopesResetsAndIsRemembered() {
        let player = openPlayer()
        player.tracksButton.tap()
        player.trackNavigationRow("audio").tap()
        player.trackOption("audio", 1).awaitExistence("the Audio page's tracks")
        // Parked beside the panel, the page is built but out of reach, as the
        // leaf page is beside the root, and hidden from VoiceOver: on a window
        // wide enough (a closed iPhone Duo's) its frame fell inside it.
        XCTAssertFalse(player.audioOffsetValue.exists, "The offset is a page of its own, not under the tracks")
        player.trackNavigationRow("audioOffset").tap()
        let value = player.audioOffsetValue
        value.awaitExistence("the audio offset row")
        XCTAssertEqual(value.value as? String, "0 milliseconds, in sync")
        player.audioOffsetIncrease.tap()
        player.audioOffsetIncrease.tap()
        XCTAssertEqual(value.value as? String, "20 milliseconds, audio later")
        XCTAssertTrue(player.audioOffsetReset.isEnabled)
        player.audioOffsetReset.tap()
        XCTAssertEqual(value.value as? String, "0 milliseconds, in sync")

        player.audioOffsetScope("allTitles").tap()
        player.audioOffsetReset.awaitDisappearance("Reset, which only This Title shows")
        player.audioOffsetScope("thisTitle").tap()
        player.audioOffsetReset.awaitExistence("Reset, back under This Title")
        player.audioOffsetIncrease.tap()
        XCTAssertEqual(value.value as? String, "10 milliseconds, audio later")
        player.audioOffsetBack.tap()
        player.trackOption("audio", 1).awaitExistence("the Audio page, back from Audio Offset")

        app.terminate()
        launch(resetsState: false)
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        AssetDetailScreen(app: app).play()
        let again = PlayerScreen(app: app)
        again.awaitControls()
        again.tracksButton.tap()
        again.trackNavigationRow("audio").tap()
        again.trackNavigationRow("audioOffset").tap()
        again.audioOffsetValue.awaitExistence("the audio offset row after a relaunch")
        XCTAssertEqual(again.audioOffsetValue.value as? String, "10 milliseconds, audio later", "The title kept its offset")
    }

    /// From the top, the start is 0:00 itself, so the intro's Skip shows.
    func testSkipShowsForAnIntroPlayedFromTheTop() {
        let player = openPlayer(scenario: "introBeforeResume")
        player.skipSegmentButton.awaitExistence("Skip Intro, from the top")
    }

    /// One tap skips the intro and the button goes, even though the server
    /// lists the intro twice with different ends (Benjamin, 2026-11-01: the
    /// duplicate's button stayed up for a few seconds after the skip).
    func testSkipIntroSkipsPastADuplicateAndTheButtonStaysGone() {
        let player = openPlayer(scenario: "skipIntro")
        player.skipSegmentButton.awaitExistence("Skip Intro")
        player.skipSegmentButton.tap()
        func position() -> Double {
            let parts = ((player.scrubber.value as? String) ?? "").split(separator: ":").compactMap { Double($0) }
            return parts.count >= 2 ? parts.reduce(0) { $0 * 60 + $1 } : 0
        }
        let deadline = Date().addingTimeInterval(8)
        while position() < 5000, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertGreaterThanOrEqual(position(), 5000, "Skips to 83:20, past both copies")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertFalse(player.skipSegmentButton.exists, "The intro's duplicate doesn't bring the button back")
    }

    /// A resume reads 0:00 until its seek lands, over an intro it never
    /// plays: no Skip to press by mistake while it's under way (Benjamin,
    /// 2026-10-30). The fake engine holds the seek 3 s; the part-watched
    /// movie resumes at 20:00, past the intro's 1:00.
    func testResumeOffersNoSkipWhileItsSeekIsUnderWay() {
        launch(scenario: "introBeforeResume")
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.moviesLibraryID)
        let collection = CollectionScreen(app: app)
        collection.awaitLoaded(UITestFixtureIdentity.partWatchedMovieID)
        collection.card(UITestFixtureIdentity.partWatchedMovieID).tap()
        AssetDetailScreen(app: app).play()
        let player = PlayerScreen(app: app)
        player.awaitControls()
        func position() -> Double {
            let parts = ((player.scrubber.value as? String) ?? "").split(separator: ":").compactMap { Double($0) }
            return parts.count >= 2 ? parts.reduce(0) { $0 * 60 + $1 } : 0
        }
        var sawSkip = false
        let deadline = Date().addingTimeInterval(10)
        while position() < 1200, Date() < deadline {
            if player.skipSegmentButton.exists { sawSkip = true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertGreaterThanOrEqual(position(), 1200, "The resume seek lands at 20:00")
        XCTAssertFalse(sawSkip, "No Skip while the seek was under way")
        XCTAssertFalse(player.skipSegmentButton.exists, "Nor once it has, past the intro")
    }

    func testAudioOffsetHiddenWhenUnavailable() {
        launch(scenario: "audioOffsetUnavailable")
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        AssetDetailScreen(app: app).play()
        let player = PlayerScreen(app: app)
        player.awaitControls()
        player.tracksButton.tap()
        player.trackNavigationRow("audio").tap()
        player.trackOption("audio", 0).awaitExistence("the first audio track")
        XCTAssertFalse(player.audioOffsetValue.exists)
        XCTAssertFalse(player.trackNavigationRow("audioOffset").exists)
    }

    /// Opens the chapter picker (the fixture movie has four, see
    /// `UITestFixtureLibrary.chapters(runtimeMinutes:)`) and selects one.
    func testChapterPickerOpensAndSelectingADismissesIt() {
        let player = openPlayer()

        player.chaptersButton.tap()
        player.chapterPicker.awaitExistence("the chapter picker")
        let secondChapter = player.chapterOption(1)
        secondChapter.awaitExistence("the second chapter row")
        secondChapter.tap()

        player.chapterPicker.awaitDisappearance("the chapter picker after selecting a chapter")
    }

    /// Opens Stats for Nerds and pages through all three pages and back to
    /// the first, reading one row from each. The values are
    /// `PreviewPlaybackEngine`'s canned stats, so this proves the panel lays
    /// out and pages, not what AetherEngine reports; `StreamFormatDescription`
    /// has the unit tests for that.
    ///
    /// The page counter is the proof of paging, not which rows resolve: every
    /// page stays mounted to keep the box a constant size, and XCUITest
    /// reaches the hidden ones' rows too.
    func testStatsPanelPagesThroughAllThreePages() {
        let player = openPlayer()

        player.statsButton.tap()
        player.statsPageIndicator.awaitExistence("the stats panel's page counter")
        XCTAssertEqual(player.statsPageIndicator.label, "1/3")
        XCTAssertEqual(player.statsValue("Codec").label, "HEVC Main 10")
        XCTAssertEqual(player.statsValue("Pixel Format").label, "yuv420p10le (10-bit)")
        XCTAssertEqual(player.statsValue("Sampling").label, "48 kHz")
        XCTAssertEqual(player.statsValue("Frames").label, "0 dropped")
        // Read from the player window's screen rather than canned, so these
        // only prove that screen was found ("—" when it isn't).
        XCTAssertNotEqual(player.statsValue("Screen").label, "—")
        XCTAssertNotEqual(player.statsValue("Refresh Rate").label, "—")

        // The panel sits beneath the controls, so while they're up the first
        // tap lands on their blank-space catcher and hides them, as it would
        // for anyone, and pages turn from the second tap on. On an iPhone Duo
        // in tabletop the controls sit below the fold, clear of the panel
        // above it, so the first tap turns the page.
        player.statsPageIndicator.tap()
        let turnedByFirstTap = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "2/3"),
            object: player.statsPageIndicator
        )
        let pages = XCTWaiter().wait(for: [turnedByFirstTap], timeout: 2) == .completed
            ? ["3/3", "1/3", "2/3"]
            : ["2/3", "3/3", "1/3"]
        for expected in pages {
            player.statsPageIndicator.tap()
            let turned = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", expected),
                object: player.statsPageIndicator
            )
            XCTAssertEqual(
                XCTWaiter().wait(for: [turned], timeout: Self.defaultTimeout), .completed,
                "Tapping the panel should turn to page \(expected)."
            )
        }
    }

    /// Locking rotation in landscape holds the app there when the device turns
    /// back upright. `RotationLock` reads the orientation to hold from the
    /// scene's `effectiveGeometry`; a lock that read nothing would leave the
    /// app free to follow the device. Skipped where the button is omitted
    /// (a resizable iPad app can't lock; `RotationLock.isSupported`), and on
    /// the iPhone Duo, which `XCUIDevice` can't turn.
    func testRotationLockHoldsLandscapeWhenTheDeviceTurnsUpright() throws {
        try skipWhereXCUIDeviceCannotRotate()
        let device = XCUIDevice.shared
        addTeardownBlock { @MainActor in device.orientation = .portrait }
        let player = openPlayer()
        guard player.rotationLockButton.waitForExistence(timeout: 2) else {
            throw XCTSkip("The rotation lock is omitted on this device.")
        }
        func isLandscape() -> Bool {
            let frame = app.windows.firstMatch.frame
            return frame.width > frame.height
        }
        func wait(untilLandscape landscape: Bool, _ message: String) {
            let reached = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in isLandscape() == landscape },
                object: nil
            )
            XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: Self.defaultTimeout), .completed, message)
        }

        device.orientation = .landscapeLeft
        wait(untilLandscape: true, "The app should follow the device into landscape.")
        player.rotationLockButton.tap()

        device.orientation = .portrait
        // Give the app the time it would take to rotate, then check it didn't.
        _ = XCTWaiter().wait(for: [XCTestExpectation(description: "settle")], timeout: 2)
        XCTAssertTrue(isLandscape(), "The lock should hold landscape with the device upright.")

        player.rotationLockButton.tap()
        wait(untilLandscape: false, "Unlocking should let the app follow the device upright.")
    }

    // MARK: - Next Up

    /// Opens S1:E1 from Continue Watching under `.earlyCredits`: it resumes
    /// at 12:00, inside credits that start at 0:05, so Next Up shows at once
    /// and counts down 10 s.
    private func openEpisodeOneInItsCredits(extraArguments: [String] = []) -> PlayerScreen {
        launch(scenario: "earlyCredits", extraArguments: extraArguments)
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.episodeID(season: 1, episode: 1))
        AssetDetailScreen(app: app).play()
        let player = PlayerScreen(app: app)
        player.awaitControls()
        return player
    }

    /// The scrubber's position in seconds ("12:03" or "1:12:03"), or `nil`
    /// before it reads as a time.
    private func position(_ player: PlayerScreen) -> Double? {
        let parts = ((player.scrubber.value as? String) ?? "").split(separator: ":").compactMap { Double($0) }
        return parts.count >= 2 ? parts.reduce(0) { $0 * 60 + $1 } : nil
    }

    func testNextUpPlayNowPlaysTheNextEpisodeFromItsStart() {
        let player = openEpisodeOneInItsCredits()
        player.nextUpCard.awaitExistence("the Next Up card, in the credits")
        XCTAssertGreaterThan(position(player) ?? 0, 600, "Still on S1:E1, resumed at 12:00")
        XCTAssertFalse(player.nextUpDeleteAndPlayNext.exists, "A streamed episode's card keeps Play Now (#274)")
        player.nextUpPlayNow.tap()
        XCTAssertTrue(
            poll(timeout: 15) { (self.position(player) ?? 999) < 20 && player.closeButton.exists },
            "S1:E2 plays from its start, in a player again"
        )
    }

    /// #494: at the largest accessibility text size the card sat over the
    /// scrubber's time labels; it now ends above the whole bottom chrome.
    func testNextUpCardClearsTheScrubberAtAccessibilitySizes() {
        let player = openEpisodeOneInItsCredits(extraArguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        player.nextUpCard.awaitExistence("the Next Up card, in the credits")
        let cardBottom = player.nextUpCard.frame.maxY
        for (element, name) in [
            (player.elapsedLabel, "elapsed time"), (player.remainingLabel, "remaining time"), (player.scrubber, "scrubber")
        ] {
            XCTAssertLessThanOrEqual(cardBottom, element.frame.minY, "The card ends above the \(name)")
        }
    }

    /// Cancel hides the card, and the countdown it showed no longer advances.
    func testNextUpCancelHidesTheCardAndNothingAdvances() {
        let player = openEpisodeOneInItsCredits()
        player.nextUpCard.awaitExistence("the Next Up card, in the credits")
        player.nextUpCancel.tap()
        XCTAssertTrue(poll(timeout: 3) { !player.nextUpCard.exists }, "Cancel takes the card off screen and out of VoiceOver's reach")
        // Past where the 10 s countdown would have ended.
        RunLoop.current.run(until: Date().addingTimeInterval(12))
        XCTAssertGreaterThan(position(player) ?? 0, 600, "Still on S1:E1: nothing advanced")
        XCTAssertFalse(player.nextUpCard.exists, "The card stays hidden for the rest of the episode")
    }

    func testNextUpCountdownReachingZeroPlaysTheNextEpisode() {
        let player = openEpisodeOneInItsCredits()
        player.nextUpCard.awaitExistence("the Next Up card, in the credits")
        XCTAssertTrue(
            poll(timeout: 20) { (self.position(player) ?? 999) < 20 && player.closeButton.exists },
            "The next episode starts when the countdown ends"
        )
    }

    /// `frame` and `value` can't be read through an `NSPredicate` reliably,
    /// so the condition is polled.
    private func poll(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return false
    }

    /// A movie has nothing queued after it, so reaching the end closes the
    /// player back to its detail page rather than holding on the last frame.
    // MARK: Episodes (#33)

    /// The list opens on the season playing with its episode marked, a
    /// season tab swaps the rows, and a pick closes the player and opens it
    /// again on that episode: the new session's list marks it as playing.
    func testEpisodesPanelPlaysAnotherEpisode() {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.episodeID(season: 1, episode: 1))
        AssetDetailScreen(app: app).play()
        let player = PlayerScreen(app: app)
        player.awaitControls()

        player.episodesButton.tap()
        player.episodeList.awaitExistence("the episode list")
        let playing = player.episodeRow(UITestFixtureIdentity.episodeID(season: 1, episode: 1))
        playing.awaitExistence("S1:E1's row")
        XCTAssertTrue(playing.isSelected, "the episode playing is marked")
        XCTAssertTrue(player.episodeSeasonTab(0).isSelected, "the list opens on the season playing")

        player.episodeSeasonTab(1).tap()
        let pick = player.episodeRow(UITestFixtureIdentity.episodeID(season: 2, episode: 2))
        pick.awaitExistence("S2:E2's row, once Season 2 is chosen")
        XCTAssertFalse(
            player.episodeRow(UITestFixtureIdentity.episodeID(season: 1, episode: 2)).exists,
            "Season 2's episodes replace Season 1's"
        )

        pick.tap()
        player.episodeList.awaitDisappearance("the list, once an episode is picked")
        XCTAssertTrue(
            poll(timeout: 15) {
                guard player.episodesButton.exists, player.episodesButton.isHittable else { return false }
                if !player.episodeList.exists { player.episodesButton.tap() }
                return pick.waitForExistence(timeout: 2) && pick.isSelected
            },
            "the player opens again on S2:E2"
        )
    }

    /// Season 2 chosen and the list closed without a pick: it opens on the
    /// playing episode's season again, with S1:E1 marked.
    func testEpisodesPanelReopensOnThePlayingEpisodesSeason() {
        let episodeOne = UITestFixtureIdentity.episodeID(season: 1, episode: 1)
        launch()
        HomeScreen(app: app).awaitLoaded()
        HomeScreen(app: app).openItem(episodeOne)
        AssetDetailScreen(app: app).play()
        let player = PlayerScreen(app: app)
        player.awaitControls()
        player.episodesButton.tap()
        player.episodeSeasonTab(1).awaitExistence("Season 2's tab").tap()
        player.episodeRow(UITestFixtureIdentity.episodeID(season: 2, episode: 1)).awaitExistence("Season 2's episodes")
        // A tap outside the list lands on its catcher and closes it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        player.episodeList.awaitDisappearance("the list, tapped away")

        if !player.episodesButton.isHittable { player.awaitControls() }
        player.episodesButton.tap()
        player.episodeRow(episodeOne).awaitExistence("S1:E1's row: back on the playing season")
        XCTAssertTrue(player.episodeRow(episodeOne).isSelected)
        XCTAssertTrue(player.episodeSeasonTab(0).isSelected)
    }

    /// The list failing to load says so and offers Retry, in landscape too,
    /// where the panel is at its shortest.
    func testEpisodesPanelFailingOffersRetryInLandscape() throws {
        try skipWhereXCUIDeviceCannotRotate()
        let device = XCUIDevice.shared
        addTeardownBlock { @MainActor in device.orientation = .portrait }
        launch(scenario: "failingPlayerEpisodes")
        HomeScreen(app: app).awaitLoaded()
        HomeScreen(app: app).openItem(UITestFixtureIdentity.episodeID(season: 1, episode: 1))
        AssetDetailScreen(app: app).play()
        let player = PlayerScreen(app: app)
        player.awaitControls()
        device.orientation = .landscapeLeft
        XCTAssertTrue(poll(timeout: 5) { app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height }, "landscape")
        if !player.episodesButton.isHittable { player.awaitControls() }
        player.episodesButton.tap()
        player.episodesRetry.awaitExistence("Retry")
        // shortcut: element frames ignore `.clipped()`, so a Retry cut in half
        // by the panel still passes; checked by screenshot when it changed.
        XCTAssertTrue(player.episodesRetry.isHittable)
    }

    func testMovieHasNoEpisodesButton() {
        let player = openPlayer()
        XCTAssertTrue(player.chaptersButton.exists, "the row under the scrubber is up")
        XCTAssertFalse(player.episodesButton.exists, "a movie offers no episode list")
    }

    func testReachingTheEndWithNothingQueuedReturnsToDetail() {
        let player = openPlayer()

        player.scrubToEnd()

        player.closeButton.awaitDisappearance("the player once playback ended")
        AssetDetailScreen(app: app).awaitLoaded()
    }
}
