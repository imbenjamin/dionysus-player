import XCTest

/// Getting around the signed-in shell: the rail is always on screen, and
/// how many of its rows are enabled tells whether it's open (only the
/// anchor collapsed, every row open).
extension TVUITestCase {
    /// Signed in, on Home, with focus on the hero's Play.
    func launchAtHome(scenario: String = "standard") -> XCUIApplication {
        let app = launch(scenario: scenario, seedSession: true)
        let play = app.buttons[A11yID.TV.Main.heroPlay]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "Home's hero shows Play")
        XCTAssertTrue(waitForFocus(play), "Home opens with focus on the hero's Play")
        return app
    }

    /// Signed in, on Home, with focus moved down from the hero to Continue
    /// Watching's first tile: where journeys that open a tile start.
    @discardableResult
    func launchAtHomeTile(scenario: String = "standard") -> XCUIApplication {
        let app = launchAtHome(scenario: scenario)
        focusFirstRailTile(app)
        return app
    }

    /// Whatever launch was used, waits for Home's hero to take focus, then
    /// moves down to the first tile.
    func waitForHomeThenFirstTile(_ app: XCUIApplication) {
        let play = app.buttons[A11yID.TV.Main.heroPlay]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "Home's hero shows Play")
        XCTAssertTrue(waitForFocus(play), "Home opens with focus on the hero's Play")
        focusFirstRailTile(app)
    }

    /// From the hero, Down to Continue Watching's first tile.
    @discardableResult
    func focusFirstRailTile(_ app: XCUIApplication) -> XCUIElement {
        let tile = app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.partWatchedMovieID)]
        press(.down)
        XCTAssertTrue(waitForFocus(tile), "Down from the hero focuses Continue Watching's first tile")
        return tile
    }

    /// Whether the rail is open is read from how many of its rows can take
    /// focus, not from its width: collapsed, only the anchor row can
    /// (`TVShellNavigation.focusableRows`), the rest disabled, and open,
    /// every row can. Width can't be trusted: on tvOS 27.2, once the rail has
    /// opened, XCUITest goes on reporting the container's (and the anchor
    /// row's) open 520pt frame after it closes, while the screen shows the
    /// narrow rail (2026-11-05, TQ-15). Rows hidden from accessibility while
    /// collapsed (M5) are either absent or disabled, so they never count.
    private var enabledRailRows: Int {
        XCUIApplication().descendants(matching: .any)[A11yID.TV.Sidebar.container]
            .buttons.matching(NSPredicate(format: "isEnabled == true")).count
    }

    func isCollapsed(_ row: XCUIElement) -> Bool { row.exists && enabledRailRows == 1 }

    /// Waits for the rail to open: every row takes focus as focus enters it.
    func waitForExpanded(_ row: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        poll(timeout: timeout) { row.exists && self.enabledRailRows > 1 }
    }

    /// Waits for the rail to close again after focus leaves it.
    func waitForCollapsed(_ row: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        poll(timeout: timeout) { self.isCollapsed(row) }
    }

    /// Focus back on Home's `tile` after a page that played something is
    /// popped. On tvOS 27, after playback, focus Home's restore puts back on
    /// a rail tile sometimes goes unreported (2026-11-04): the app has the
    /// tile focused (its `@FocusState`, UIKit's focused item, the lift on
    /// screen, and Right going on to its neighbour all say so), but no element
    /// in any tree XCUITest reads reports focus until the next focus move.
    /// Not seen without the player first, nor when the pop lands on the
    /// hero's Play (12 of 12 runs under load each); why is unconfirmed
    /// (`TESTING.md`). So with nothing reported focused, the tile's lift
    /// stands in: `.card` draws only a focused tile larger than `peer`, an
    /// unfocused tile of the same shape in the same rail. It can't tell
    /// whether VoiceOver announces the tile.
    func waitForFocusOrLift(_ tile: XCUIElement, beside peer: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let anyFocused = XCUIApplication().descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true"))
        return poll(timeout: timeout) {
            if tile.hasFocus { return true }
            guard tile.exists, peer.exists, anyFocused.count == 0 else { return false }
            return tile.frame.width > peer.frame.width * 1.05
        }
    }

    /// `frame` can't be read through an `NSPredicate` key path (it never
    /// matches), so geometry is polled.
    func poll(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        attachTree()
        return false
    }

    /// Left from the hero's first item opens the rail on Home's row.
    func openRailFromHome(_ app: XCUIApplication) {
        press(.left)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Sidebar.home]), "Left from the hero focuses the rail's Home row")
    }

    /// Chooses a library in the standard scenario, where Movies is the row
    /// below Search, and waits for its first tile to take focus.
    func openMovies(_ app: XCUIApplication) -> XCUIElement {
        openRailFromHome(app)
        press(.down)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Sidebar.search]), "Down from Home focuses the rail's Search row")
        let movies = app.buttons[A11yID.TV.Sidebar.library(UITestFixtureIdentity.moviesLibraryID)]
        press(.down)
        XCTAssertTrue(waitForFocus(movies), "Down from Search focuses the rail's Movies row")
        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Library.title(UITestFixtureIdentity.moviesLibraryID)].waitForExistence(timeout: 10), "Select on Movies opens its library")
        XCTAssertTrue(waitForFocus(firstLibraryTile(app)), "The first tile takes focus when the library opens")
        return movies
    }

    /// Chooses a library from the rail and opens one of its tiles: a box
    /// set or a playlist, which have libraries of their own.
    @discardableResult
    func openLibraryTile(_ itemID: String, inLibrary libraryID: String, _ app: XCUIApplication) -> XCUIElement {
        openRailFromHome(app)
        pressDown(until: app.buttons[A11yID.TV.Sidebar.library(libraryID)])
        press(.select)
        let tile = app.buttons[A11yID.TV.Library.tile(itemID)]
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "The library lists \(tile)")
        XCTAssertTrue(waitForFocus(firstLibraryTile(app)), "The first tile takes focus when the library opens")
        for _ in 0..<6 where !tile.hasFocus { press(.right) }
        XCTAssertTrue(waitForFocus(tile), "Right through the library focuses \(tile)")
        press(.select)
        return tile
    }

    func firstLibraryTile(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tv.library.tile.")).firstMatch
    }

    /// Presses Down until `element` has focus, up to `presses` (a sidebar's
    /// worth by default; Profile's rows need more), letting focus settle
    /// after each press: read straight after one, focus still sits on the
    /// row before and the loop overshoots.
    func pressDown(until element: XCUIElement, presses: Int = 10) {
        for _ in 0..<presses {
            if element.hasFocus { break }
            press(.down)
            _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: element)], timeout: 1)
        }
        XCTAssertTrue(waitForFocus(element), "Down presses focus \(element)")
    }

    /// A tile opens its detail page, with focus on Play (or Resume).
    @discardableResult
    func openDetailFromFocusedTile(_ app: XCUIApplication) -> XCUIElement {
        press(.select)
        let play = app.buttons[A11yID.TV.Detail.play]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "Select on a tile opens its detail page")
        XCTAssertTrue(waitForFocus(play), "A detail page opens with focus on Play")
        return play
    }

    /// Tile, then Play on its detail page: the way to the player since M3.
    func playFromFocusedTile(_ app: XCUIApplication) {
        openDetailFromFocusedTile(app)
        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Player.elapsed].waitForExistence(timeout: 10), "Play on the detail page opens the player")
    }
}
