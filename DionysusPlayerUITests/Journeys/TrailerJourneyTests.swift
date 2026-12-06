import XCTest

/// Trailers (#34): a compact card below the tabs. A trailer file on the
/// server plays in the app's player, titled "Trailer - {title}"; a YouTube
/// trailer asks first, then opens in YouTube. The harness records what
/// would have opened (`A11yID.UITest.openedURL`) instead of leaving the app.
/// Fixtures: movie 11 has a trailer file (and a link, which the file
/// beats), movie 12 a YouTube link only, movie 1 nothing; under
/// `showTrailers` the show has a YouTube link and Season 1 a file.
final class TrailerJourneyTests: UITestCase {
    private func open(_ itemID: String, scenario: String = "standard") -> AssetDetailScreen {
        launch(scenario: scenario)
        HomeScreen(app: app).awaitLoaded()
        XCUIDevice.shared.system.open(URL(string: "dionysus://item/\(itemID)")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.buttons["Open"].waitForExistence(timeout: 2) { springboard.buttons["Open"].tap() }
        let detail = AssetDetailScreen(app: app)
        detail.awaitLoaded()
        return detail
    }

    func testNoTrailerNoCard() {
        let detail = open(UITestFixtureIdentity.primaryMovieID)
        detail.playButton.awaitExistence("Play")
        XCTAssertFalse(detail.trailerCard.waitForExistence(timeout: 2))
    }

    func testTrailerFilePlaysInThePlayer() {
        let detail = open(UITestFixtureIdentity.trailerFileMovieID)
        let playLabel = detail.playButton.label
        detail.tapTrailer()

        let player = PlayerScreen(app: app)
        player.awaitControls()
        XCTAssertTrue(player.title.label.hasPrefix("Trailer - "), "the player names the trailer: \(player.title.label)")
        player.close()

        // The title's own Play is untouched by the trailer's session.
        detail.playButton.awaitExistence("Play, after the trailer")
        XCTAssertEqual(detail.playButton.label, playLabel)
        XCTAssertEqual(detail.openedURL, "", "a file never leaves the app")
    }

    func testYouTubeTrailerAsksThenOpens() {
        let detail = open(UITestFixtureIdentity.youTubeTrailerMovieID)
        detail.tapTrailer()
        detail.trailerCancelButton.awaitExistence("YouTube's question")
        detail.trailerCancelButton.tap()
        XCTAssertTrue(detail.trailerCancelButton.waitForNonExistence(timeout: 3))
        XCTAssertEqual(detail.openedURL, "", "Cancel opens nothing")

        detail.tapTrailer()
        detail.trailerOpenYouTubeButton.awaitExistence("Open YouTube")
        detail.trailerOpenYouTubeButton.tap()
        let expected = "https://www.youtube.com/watch?v=Kv6apbWxb5M"
        let opened = expectation(for: NSPredicate { _, _ in detail.openedURL == expected }, evaluatedWith: nil)
        wait(for: [opened], timeout: 5)
    }

    /// A show with trailers at two levels lists both, the show's first, in
    /// a rail; Season 1's file plays titled for the season.
    func testShowAndSeasonTrailersShowFirst() {
        let detail = open(UITestFixtureIdentity.seriesID, scenario: "showTrailers")
        let show = detail.trailerCard(ownerID: UITestFixtureIdentity.seriesID)
        let season = detail.trailerCard(ownerID: "season-1")
        show.awaitExistence("the show's trailer")
        season.awaitExistence("Season 1's trailer")
        XCTAssertEqual(detail.trailerCards.count, 2)
        XCTAssertLessThan(show.frame.minX, season.frame.minX, "the show's trailer comes first")
        // In a rail each card says whose it is, then the link's own name.
        XCTAssertTrue(show.label.contains(UITestFixtureIdentity.seriesName), "the show's card names it: \(show.label)")

        for _ in 0..<5 where !show.isHittable && detail.synopsis.exists { detail.synopsis.swipeUp() }
        // Until the whole card is on screen: iOS 18 calls a card hittable while
        // its centre, where tap() lands, is still past the edge (iPad, portrait).
        let screen = app.windows.firstMatch.frame
        for _ in 0..<3 where !season.isHittable || season.frame.maxX > screen.maxX { show.swipeLeft() }
        season.tap()
        let player = PlayerScreen(app: app)
        player.awaitControls()
        XCTAssertEqual(player.title.label, "Trailer - \(UITestFixtureIdentity.seriesName) S1")
    }
}
