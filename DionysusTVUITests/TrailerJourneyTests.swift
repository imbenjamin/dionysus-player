import XCTest

/// Trailers on the Apple TV (#34): a film icon after Play (and Restart). A
/// trailer file plays in the app's player; a YouTube trailer asks first and
/// opens in the YouTube app, or, without it, offers the App Store. The
/// harness records what would have opened (`A11yID.UITest.openedURL`) and
/// takes whether YouTube is installed and the store link opens from launch
/// arguments. Fixtures: movie 11 has a trailer file, movie 12 a YouTube link,
/// movie 1 nothing; under `showTrailers` the show has a YouTube link and
/// Season 1 a file, so Trailer is a menu. Run on tvOS 27 (26.5's tree is stale under XCUITest).
final class TrailerJourneyTests: TVUITestCase {
    private func link(_ path: String) -> URL { URL(string: "dionysus://" + path)! }

    private func launchSignedIn(_ extraArguments: [String] = [], scenario: String = "standard") -> XCUIApplication {
        let app = launch(scenario: scenario, seedSession: true, extraArguments: extraArguments)
        XCTAssertTrue(app.buttons[A11yID.TV.Main.heroPlay].waitForExistence(timeout: 10))
        return app
    }

    /// `itemID`'s page with focus on Play.
    private func openPage(_ itemID: String, _ app: XCUIApplication) {
        app.open(link("item/\(itemID)"))
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.play], timeout: 10), "\(itemID)'s page, Play focused")
    }

    /// Right from Play to Trailer, then Select.
    private func selectTrailer(_ app: XCUIApplication) {
        let trailer = trailerButton(app)
        XCTAssertTrue(moveFocus(to: trailer, pressing: .right, limit: 3), "Trailer takes focus")
        press(.select)
    }

    /// Trailer, a button or (with several trailers) a menu, which XCUITest
    /// doesn't list as a button; More Actions is found the same way.
    private func trailerButton(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[A11yID.TV.Detail.trailer]
    }

    private func opened(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any)[A11yID.UITest.openedURL].value as? String ?? ""
    }

    private var cancel: (XCUIApplication) -> XCUIElement { { $0.buttons[A11yID.TV.confirmationCancel] } }

    func testNoTrailerNoButton() {
        let app = launchSignedIn()
        openPage(UITestFixtureIdentity.primaryMovieID, app)
        XCTAssertFalse(trailerButton(app).exists)
    }

    func testTrailerFilePlaysInThePlayer() {
        let app = launchSignedIn(["-UITestDisableControlAutoHide", "YES"])
        openPage(UITestFixtureIdentity.trailerFileMovieID, app)
        selectTrailer(app)

        let title = app.descendants(matching: .any)[A11yID.TV.Player.titleBlock]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "The player")
        XCTAssertTrue(title.label.hasPrefix("Trailer - "), "The player names the trailer: \(title.label)")
        leavePlayer(app)
        XCTAssertTrue(waitForFocus(trailerButton(app), timeout: 5), "Back on Trailer")
        XCTAssertEqual(opened(app), "", "A file never leaves the app")
    }

    func testYouTubeInstalledAsksThenOpens() {
        let app = launchSignedIn(["-UITestYouTubeInstalled", "YES"])
        openPage(UITestFixtureIdentity.youTubeTrailerMovieID, app)
        selectTrailer(app)
        XCTAssertTrue(waitForFocus(cancel(app), timeout: 5), "Cancel is focused")
        press(.select)
        XCTAssertTrue(waitForFocus(trailerButton(app), timeout: 5), "Cancel closes onto Trailer")
        XCTAssertEqual(opened(app), "", "Cancel opens nothing")

        press(.select)
        let open = app.buttons[A11yID.TV.Detail.trailerOpenYouTube]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertTrue(moveFocus(to: open, pressing: .up, limit: 2))
        press(.select)
        XCTAssertTrue(poll(timeout: 5) { self.opened(app) == "youtube://www.youtube.com/watch?v=Kv6apbWxb5M" },
                      "Opened \(opened(app))")
    }

    func testYouTubeMissingOffersTheAppStore() {
        let app = launchSignedIn(["-UITestYouTubeInstalled", "NO", "-UITestAppStoreLinkOpens", "YES"])
        openPage(UITestFixtureIdentity.youTubeTrailerMovieID, app)
        selectTrailer(app)
        let store = app.buttons[A11yID.TV.Detail.trailerOpenAppStore]
        XCTAssertTrue(store.waitForExistence(timeout: 5), "Get YouTube offers the App Store")
        XCTAssertTrue(moveFocus(to: store, pressing: .up, limit: 2))
        press(.select)
        XCTAssertTrue(poll(timeout: 5) { self.opened(app) == "itms-apps://apps.apple.com/app/id544007664" },
                      "Opened \(opened(app))")
    }

    func testYouTubeMissingWithoutStoreLinkSaysOK() {
        let app = launchSignedIn(["-UITestYouTubeInstalled", "NO", "-UITestAppStoreLinkOpens", "NO"])
        openPage(UITestFixtureIdentity.youTubeTrailerMovieID, app)
        selectTrailer(app)
        XCTAssertTrue(waitForFocus(cancel(app), timeout: 5), "OK is focused")
        XCTAssertFalse(app.buttons[A11yID.TV.Detail.trailerOpenAppStore].exists, "No store link to offer")
        press(.select)
        XCTAssertTrue(waitForFocus(trailerButton(app), timeout: 5))
        XCTAssertEqual(opened(app), "")
    }

    /// Trailers at three levels make Trailer a menu: the show's, Season 1's,
    /// then the episode Play starts; the season's file plays titled for it.
    func testShowAndSeasonTrailersMenuListsTheShowFirst() {
        let app = launchSignedIn(["-UITestDisableControlAutoHide", "YES"], scenario: "showTrailers")
        openPage(UITestFixtureIdentity.seriesID, app)
        // XCUITest doesn't report focus on a system menu (More Actions'
        // journeys don't wait for it either): Trailer is the one right of
        // Play, as this page has no Restart.
        press(.right)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        press(.select)

        let show = app.descendants(matching: .any)[A11yID.TV.Detail.trailerRow(UITestFixtureIdentity.seriesID)]
        let season = app.descendants(matching: .any)[A11yID.TV.Detail.trailerRow("season-1")]
        XCTAssertTrue(show.waitForExistence(timeout: 5), "The menu lists the show's trailer")
        XCTAssertTrue(season.exists, "and Season 1's")
        XCTAssertLessThan(show.frame.minY, season.frame.minY, "The show's comes first")
        // The episode Play starts (S1:E2) adds its own, last: the list's
        // copy carries it, the resolved episode doesn't.
        let episode = app.descendants(matching: .any)[
            A11yID.TV.Detail.trailerRow(UITestFixtureIdentity.episodeID(season: 1, episode: 2))]
        XCTAssertTrue(episode.exists, "and Play's episode's")
        XCTAssertLessThan(season.frame.minY, episode.frame.minY, "The episode's comes last")

        // The menu opens on its first row, the show's; Down is Season 1's.
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        press(.down)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        press(.select)
        let title = app.descendants(matching: .any)[A11yID.TV.Player.titleBlock]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "The player")
        XCTAssertEqual(title.label, "Trailer - \(UITestFixtureIdentity.seriesName) S1")
        leavePlayer(app)
        // Back on Trailer, the menu: Left from it reaches Play.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        press(.left)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.play], timeout: 5), "Back on Trailer, left of which is Play")
    }
}
