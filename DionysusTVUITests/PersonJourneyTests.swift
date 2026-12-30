import XCTest

/// The person page (#18): a cast tile opens it with focus on the text block,
/// never the portrait; Select there opens the whole bio under the life line,
/// Left reaches the portrait, whose Select shows it full screen; the rails'
/// tiles open their titles, and Menu walks back the way it came.
final class PersonJourneyTests: TVUITestCase {
    private func focused(_ prefix: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", prefix)).firstMatch
    }

    /// The focused cast tile's position (its member id ends `-<index>`),
    /// once it has held for longer than the link's half-second hold.
    private func settledCastIndex(_ app: XCUIApplication) -> Int? {
        var last = focused("tv.detail.cast.", app).identifier
        var since = Date()
        _ = poll(timeout: 5) {
            let now = focused("tv.detail.cast.", app).identifier
            if now != last { last = now; since = Date() }
            return Date().timeIntervalSince(since) >= 0.8
        }
        return last.split(separator: "-").last.flatMap { Int($0) }
    }

    /// On `item`'s Cast & Crew, focus on `memberID`'s tile, then Select.
    @discardableResult
    private func openPerson(_ memberID: String, of item: String, rights: Int = 0) -> (XCUIApplication, XCUIElement) {
        let app = launchAtHome()
        app.open(URL(string: "dionysus://item/\(item)?section=cast")!)
        XCTAssertTrue(focused("tv.detail.cast.", app).waitForExistence(timeout: 10), "The link focuses Cast & Crew")
        // The link puts focus back on the first tile until it has held half a
        // second, so a Right inside that window is undone: step from wherever
        // focus settles, one press at a time.
        for _ in 0..<(rights * 3) {
            guard let index = settledCastIndex(app), index < rights else { break }
            press(.right)
        }
        let tile = app.buttons[A11yID.TV.Detail.cast(memberID)]
        XCTAssertTrue(waitForFocus(tile), "\(memberID)'s cast tile")
        press(.select)
        return (app, tile)
    }

    func test_castTile_opensThePage_onTheTextNotThePortrait() {
        let (app, castTile) = openPerson("\(UITestFixtureIdentity.personWithBioID)-0", of: UITestFixtureIdentity.movieID(1))
        let header = app.buttons[A11yID.TV.Person.header]
        XCTAssertTrue(header.waitForExistence(timeout: 10), "Select on a cast tile opens the person's page")
        XCTAssertTrue(waitForFocus(header), "The page lands on the text block")
        XCTAssertTrue(app.buttons[A11yID.TV.Person.portrait].exists, "Mara has a photo, so her portrait is a button")
        XCTAssertFalse(app.buttons[A11yID.TV.Person.portrait].hasFocus, "…which isn't where the page lands")
        XCTAssertTrue((header.value as? String ?? "").contains("1975"), "The text block reads the life line")
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Person.moviesGroup].exists)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Person.showsGroup].exists)

        press(.menu)
        XCTAssertTrue(waitForFocus(castTile), "Menu pops back to the cast tile")
    }

    func test_header_opensTheWholeBio_ledByTheLifeLine() {
        let (app, _) = openPerson("\(UITestFixtureIdentity.personWithBioID)-0", of: UITestFixtureIdentity.movieID(1))
        let header = app.buttons[A11yID.TV.Person.header]
        XCTAssertTrue(waitForFocus(header, timeout: 10))
        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Profile.textPage].waitForExistence(timeout: 5), "Select opens the whole bio")
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssertTrue(poll(timeout: 5) { first.exists && first.label.contains("1975") }, "The life line leads it, and has focus")
        press(.menu)
        XCTAssertTrue(waitForFocus(header), "Menu closes it onto the text block")
    }

    func test_portrait_opensFullScreen_andMenuCloses() {
        let (app, _) = openPerson("\(UITestFixtureIdentity.personWithBioID)-0", of: UITestFixtureIdentity.movieID(1))
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Person.header], timeout: 10))
        press(.left)
        let portrait = app.buttons[A11yID.TV.Person.portrait]
        XCTAssertTrue(waitForFocus(portrait), "Left from the text reaches the portrait")
        press(.select)
        let full = app.descendants(matching: .any)[A11yID.TV.Person.fullPortrait]
        XCTAssertTrue(full.waitForExistence(timeout: 5), "Select shows the photo full screen")
        press(.menu)
        XCTAssertTrue(poll(timeout: 5) { !full.exists })
        XCTAssertTrue(waitForFocus(portrait), "Menu closes it onto the portrait")
    }

    func test_tile_opensItsTitle_andMenuWalksBack() {
        let (app, castTile) = openPerson("\(UITestFixtureIdentity.personWithBioID)-0", of: UITestFixtureIdentity.movieID(1))
        let header = app.buttons[A11yID.TV.Person.header]
        XCTAssertTrue(waitForFocus(header, timeout: 10))
        press(.down)
        let tile = focused("tv.person.tile.", app)
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "Down reaches the Movies rail")
        let tileID = tile.identifier
        press(.select)
        XCTAssertTrue(app.buttons[A11yID.TV.Detail.play].waitForExistence(timeout: 10), "A tile opens its title's page")

        press(.menu)
        XCTAssertTrue(waitForFocus(app.buttons[tileID]), "Menu pops back to the tile")
        press(.menu)
        XCTAssertTrue(waitForFocus(header), "Menu from a rail goes back to the text block")
        press(.menu)
        XCTAssertTrue(waitForFocus(castTile), "…and again pops to the cast tile")
    }

    /// Peter Vance has no bio or dates: the text block still takes
    /// focus (Menu needs somewhere to go from), and Select opens nothing.
    func test_personWithoutBio_stillLandsOnTheText() {
        let (app, _) = openPerson("\(UITestFixtureIdentity.personWithoutBioID)-2", of: UITestFixtureIdentity.movieID(2), rights: 2)
        let header = app.buttons[A11yID.TV.Person.header]
        XCTAssertTrue(waitForFocus(header, timeout: 10), "The page lands on the text block")
        press(.select)
        XCTAssertFalse(app.staticTexts[A11yID.TV.Profile.textPage].waitForExistence(timeout: 2), "No bio to open")
    }
}
