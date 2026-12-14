import XCTest

/// The person page (#18): a live title's Cast & Crew opens it; it leads with
/// the bio, then Movies and Shows whose tiles say what the person did. A
/// downloaded title's Cast & Crew doesn't link.
final class PersonJourneyTests: UITestCase {
    private let mara = UITestFixtureIdentity.personWithBioID

    /// Opens a title's Cast & Crew tab the way a link does.
    private func openCast(of itemID: String) {
        XCUIDevice.shared.system.open(URL(string: "dionysus://item/\(itemID)?section=cast")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.buttons["Open"].waitForExistence(timeout: 2) { springboard.buttons["Open"].tap() }
    }

    /// Mara Ellis is The Quiet Ascent's first credit.
    private func openMara() {
        launch()
        HomeScreen(app: app).awaitLoaded()
        openCast(of: UITestFixtureIdentity.primaryMovieID)
        app.buttons[A11yID.AssetDetail.castMember("\(mara)-0")].awaitExistence("Mara Ellis's cast card, as a button").tap()
        app.staticTexts[A11yID.Person.name].awaitExistence("the person page's name")
    }

    func testCastCard_opensPersonPage_withBioAndRails() {
        openMara()
        XCTAssertTrue(app.staticTexts[A11yID.Person.lifeLine].exists, "the life line")
        XCTAssertTrue(app.staticTexts[A11yID.Person.bio].exists, "the bio")
        // IMDb and TMDB, not TheTVDB, which the fixture also lists.
        // Any type: iOS 18 reports a bordered `Link` as a button, iOS 27 as a link.
        let links = app.descendants(matching: .any)
        XCTAssertTrue(links[A11yID.Person.link("IMDb")].exists, "the IMDb link")
        XCTAssertTrue(links[A11yID.Person.link("TMDB")].exists, "the TMDB link")
        XCTAssertFalse(links[A11yID.Person.link("TheTVDB")].exists)
        let movies = app.descendants(matching: .any)[A11yID.Person.moviesRail]
        movies.awaitExistence("the Movies rail")
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.Person.showsRail].exists, "the Shows rail")
        // Her only show is a guest role on one episode, rolled up to the show.
        let show = app.buttons[A11yID.Media.card(UITestFixtureIdentity.seriesID)]
        show.awaitExistence("the show she guest-stars in")
        XCTAssertTrue(show.label.contains("as Ellie"), "the show tile names her part: \(show.label)")
        XCTAssertTrue(show.label.contains("1 episode"), "and how many episodes: \(show.label)")
        let directed = app.buttons[A11yID.Media.card(UITestFixtureIdentity.movieID(4))]
        XCTAssertTrue(directed.label.contains("Director"), "a crew credit's tile: \(directed.label)")
    }

    /// The big name is the title until it scrolls away; then the bar's is
    /// (Benjamin, 2026-12-11). An iPad shows Mara's whole page at once, so
    /// nothing scrolls; the iPhone Duo's vertical side bar (closed, and held
    /// wide) draws no title at all (both measured, 2026-12-13).
    func testBarTitle_appearsOnceTheNameScrollsAway() throws {
        if UIDevice.current.userInterfaceIdiom == .pad {
            throw XCTSkip("The whole page fits on an iPad: the name never scrolls away.")
        }
        openMara()
        let window = app.windows.firstMatch.frame
        if ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4",
           window.width < 500 || window.width > window.height {
            throw XCTSkip("The iPhone Duo's vertical side bar shows no title.")
        }
        let barTitle = app.staticTexts[A11yID.Person.barTitle]
        XCTAssertFalse(barTitle.exists, "no bar title at the top")
        // Never `app.swipeUp()`: it starts at the window's centre, on the fold
        // of an iPhone Duo in tabletop, and scrolled nothing there (CI,
        // 2026-12-13). A drag in the lower half instead.
        let screen = app.windows.firstMatch
        for _ in 0..<4 where !barTitle.exists {
            screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.1, thenDragTo: screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        }
        barTitle.awaitExistence("the bar title once the name has gone")
    }

    /// The portrait opens full-screen; Close, or a tap anywhere, closes it
    /// (Benjamin, 2026-12-11). A Duo book spread shows it whole on the
    /// leading page instead, with no button.
    func testPortrait_opensFullScreen_andCloses() throws {
        openMara()
        if AssetDetailScreen(app: app).isBookSpread {
            throw XCTSkip("A book spread fills its leading page with the portrait.")
        }
        let portrait = app.buttons[A11yID.Person.portrait]
        portrait.awaitExistence("the portrait, as a button").tap()
        let full = app.descendants(matching: .any)[A11yID.Person.fullPortrait]
        full.awaitExistence("the portrait full-screen")
        app.buttons[A11yID.Person.fullPortraitClose].tap()
        full.awaitDisappearance("the full-screen portrait, after Close")

        portrait.tap()
        full.awaitExistence("the portrait full-screen again")
        full.tap()
        full.awaitDisappearance("the full-screen portrait, after a tap")
        app.staticTexts[A11yID.Person.name].awaitExistence("back on the person page")
    }

    func testBioMore_expandsTheBio() {
        openMara()
        let bio = app.staticTexts[A11yID.Person.bio]
        let collapsed = bio.frame.height
        app.buttons[A11yID.Person.bioToggle].awaitExistence("More, under a long bio").tap()
        XCTAssertGreaterThan(bio.frame.height, collapsed + 20, "the whole bio")
    }

    func testTile_opensItsTitle() {
        openMara()
        app.buttons[A11yID.Media.card(UITestFixtureIdentity.movieID(4))].awaitExistence("Iron Meridian's tile").tap()
        AssetDetailScreen(app: app).playButton.awaitExistence("Iron Meridian's page")
    }

    /// Peter Vance has a name and nothing else: no life line, no bio, no More.
    func testPersonWithoutBio_showsNameOnly() {
        launch()
        HomeScreen(app: app).awaitLoaded()
        openCast(of: UITestFixtureIdentity.movieID(2))
        app.buttons[A11yID.AssetDetail.castMember("\(UITestFixtureIdentity.personWithoutBioID)-2")]
            .awaitExistence("Peter Vance's cast card").tap()
        app.staticTexts[A11yID.Person.name].awaitExistence("the person page's name")
        app.descendants(matching: .any)[A11yID.Person.moviesRail].awaitExistence("his Movies rail")
        XCTAssertFalse(app.staticTexts[A11yID.Person.lifeLine].exists)
        XCTAssertFalse(app.staticTexts[A11yID.Person.bio].exists)
        XCTAssertFalse(app.buttons[A11yID.Person.bioToggle].exists)
        XCTAssertFalse(app.descendants(matching: .any)[A11yID.Person.link("IMDb")].exists, "no links without any")
    }

    /// A downloaded title's credits carry no person id: the card is there,
    /// not a button, and tapping it opens nothing (Benjamin, 2026-12-11).
    func testDownloadedTitle_castDoesNotLink() {
        launch()
        download(UITestFixtureIdentity.primaryMovieID)
        XCUIDevice.shared.system.open(URL(string: "dionysus://downloaded/\(UITestFixtureIdentity.primaryMovieID)")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.buttons["Open"].waitForExistence(timeout: 2) { springboard.buttons["Open"].tap() }
        app.buttons[A11yID.Downloads.tab("cast")].awaitExistence("the download's Cast & Crew tab").tap()
        // Offline credits are keyed by name (`DownloadedDetailTabsView`).
        let card = app.descendants(matching: .any)[A11yID.AssetDetail.castMember("Mara Ellis-0")]
        card.awaitExistence("Mara Ellis's offline card")
        XCTAssertFalse(app.buttons[A11yID.AssetDetail.castMember("Mara Ellis-0")].exists, "not a button")
        card.tap()
        XCTAssertFalse(app.staticTexts[A11yID.Person.name].waitForExistence(timeout: 2), "no person page")
    }
}
