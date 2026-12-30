import XCTest

/// Deeper Home coverage than `SmokeJourneyTests` — the hero carousel and the
/// rail header's push to its full collection. The VoiceOver-only Refresh
/// button and the hero's announcements are `VoiceOverJourneyTests`'.
final class HomeJourneyTests: UITestCase {
    func testHeroCarouselIsVisible() {
        launch()
        HomeScreen(app: app).awaitLoaded()

        HomeScreen(app: app).heroCarousel.awaitExistence("Home's hero carousel")
    }

    /// The "Recently Added Movies" rail's header (its title and chevron) pushes the Movies
    /// library's collection grid, preset to newest-first — a different path
    /// to the same grid `SmokeJourneyTests.testOpeningAnItemFromACollectionGrid`
    /// reaches through the library card instead.
    func testSeeAllPushesTheMoviesCollectionGrid() {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()

        let seeAll = home.seeAllRecentMoviesButton
        seeAll.awaitExistence("the Recently Added Movies rail's header link")
        seeAll.tap()

        CollectionScreen(app: app).awaitLoaded(UITestFixtureIdentity.primaryMovieID)
    }

    /// A decade rail (#169) arrives among the dynamic rails, and its header
    /// opens the Movies grid already filtered to its decade: the fixture's
    /// five 2010s movies, not 2021's or 2009's. `decadeRails` makes it the
    /// only dynamic rail, so it's found without luck.
    func testDecadeRail_seeAllOpensTheGridFilteredToItsDecade() {
        launch(scenario: "decadeRails")
        let home = HomeScreen(app: app)
        home.awaitLoaded()

        let seeAll = app.buttons[A11yID.Home.seeAll("\(UITestFixtureIdentity.moviesLibraryID).Movie.decade-2010")]
        // Never `app.swipeUp()`: it starts at the window's centre, on the
        // fold of an iPhone Duo held wide, and scrolled nothing there (CI,
        // open and book, 2026-12-13). A drag down the leading half instead.
        let window = app.windows.firstMatch
        for _ in 0..<10 where !(seeAll.exists && seeAll.isHittable) {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.8))
                .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.3)))
        }
        seeAll.awaitExistence("the 2010s Movies rail's header link")
        seeAll.tap()

        let collection = CollectionScreen(app: app)
        collection.awaitLoaded(UITestFixtureIdentity.movieID(2))
        for index in 2...6 {
            XCTAssertTrue(collection.card(UITestFixtureIdentity.movieID(index)).exists, "2010s movie \(index) is listed")
        }
        XCTAssertFalse(collection.card(UITestFixtureIdentity.movieID(1)).exists, "2021's isn't")
        XCTAssertFalse(collection.card(UITestFixtureIdentity.movieID(7)).exists, "2009's isn't")
        XCTAssertTrue(collection.resetFiltersButton.exists, "the decade arrives as an ordinary, clearable filter")
    }

    /// A hard refresh must leave every rail scrolled back to its first item,
    /// so a refreshed Home reads from item #1 like a fresh launch
    /// (`HomeViewModel.railResetToken`). Asserted on the library rail, the
    /// one rail with a proven-reliable horizontal swipe in this suite (see
    /// `HomeScreen.openLibrary`): scroll the first card off the leading edge,
    /// pull to refresh, and it must be back.
    ///
    /// The `-UITestResetState` fixtures are identical across the refresh, so
    /// only the scroll offset can change here — which is exactly the claim.
    func testHardRefreshScrollsRailsBackToTheirFirstItem() {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()

        let firstLibrary = home.card(UITestFixtureIdentity.moviesLibraryID)
        firstLibrary.awaitExistence("the Movies library card")
        let restingMinX = firstLibrary.frame.minX

        app.descendants(matching: .any)[A11yID.Home.libraryRail].swipeLeft()
        XCTAssertLessThan(
            home.card(UITestFixtureIdentity.moviesLibraryID).frame.minX, restingMinX,
            "The swipe must actually move the library rail, or the rest of this test proves nothing"
        )

        home.pullToRefresh()

        // Polled rather than asserted once: the reset lands only after the
        // refresh's fetches complete, which is a few frames after the pull
        // gesture returns.
        let deadline = Date().addingTimeInterval(UITestCase.defaultTimeout)
        var minX = home.card(UITestFixtureIdentity.moviesLibraryID).frame.minX
        while minX < restingMinX, Date() < deadline {
            minX = home.card(UITestFixtureIdentity.moviesLibraryID).frame.minX
        }
        XCTAssertEqual(
            minX, restingMinX, accuracy: 1,
            "A hard refresh must scroll the library rail back to its first card"
        )
    }
}
