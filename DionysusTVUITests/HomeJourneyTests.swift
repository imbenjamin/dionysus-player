import XCTest

final class HomeJourneyTests: TVUITestCase {
    // Its smoke journey passes on the tvOS 26.5 floor (`runsOnTVOS26`).
    override class var runsOnTVOS26: Bool { true }

    func test_home_opensOnTheHero_withRailsBelow() {
        let app = launchAtHome()
        XCTAssertTrue(app.buttons[A11yID.TV.Main.heroInfo].exists)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Main.heroTitle].exists)
        focusFirstRailTile(app)
    }

    /// Leaving the player lands on the title's detail page, over Home, so
    /// Menu there goes back to the hero (Benjamin, 2026-10-04).
    func test_heroPlay_startsPlayback_andLeavingItLandsOnTheDetailPage() {
        let app = launchAtHome()
        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Player.elapsed].waitForExistence(timeout: 10))
        leavePlayer(app)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.play]), "The title's detail page, focus on Play")
        XCTAssertFalse(app.staticTexts[A11yID.TV.Player.elapsed].exists)
        XCTAssertTrue(waitForCollapsed(app.buttons[A11yID.TV.Sidebar.home]), "The rail stays collapsed")
        press(.menu)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.heroPlay]), "Menu goes back to the hero")
    }

    /// Below the hero, Menu goes back to the top with Play focused; Menu
    /// again opens the rail (Benjamin, 2026-10-07).
    func test_menuBelowTheHero_returnsToTheTop_thenOpensTheRail() {
        let app = launchAtHome()
        let play = app.buttons[A11yID.TV.Main.heroPlay]
        let playTop = play.frame.minY
        focusFirstRailTile(app)
        press(.down)
        press(.down)
        XCTAssertTrue(poll(timeout: 5) { !play.exists || play.frame.minY < playTop - 100 }, "The page scrolled down")
        press(.menu)
        XCTAssertTrue(waitForFocus(play), "Menu goes back to the hero's Play")
        XCTAssertTrue(poll(timeout: 5) { abs(play.frame.minY - playTop) < 2 }, "At the very top")
        XCTAssertTrue(waitForCollapsed(app.buttons[A11yID.TV.Sidebar.home]), "The rail stays collapsed")
        press(.menu)
        XCTAssertTrue(waitForExpanded(app.buttons[A11yID.TV.Sidebar.home]), "Menu again opens the rail")
    }

    /// A rail is one container named for its heading, so VoiceOver says the
    /// heading as focus enters the rail, and its See All names the rail: on
    /// its own it read "See All" (M5). Labels are compared with each other,
    /// never with a localized literal.
    func test_rail_isNamedForVoiceOver_andItsSeeAllNamesIt() {
        let app = launchAtHome()
        let title = "Recently Added Movies"
        let heading = app.staticTexts[A11yID.TV.Main.rail(title)]
        focusFirstRailTile(app)
        press(.down, times: 2)
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        let group = app.otherElements[A11yID.TV.Main.railGroup(title)]
        XCTAssertTrue(group.exists, "The rail is one container")
        XCTAssertEqual(group.label, heading.label, "Named for its heading")
        let seeAll = app.buttons[A11yID.TV.Main.seeAll(title)]
        XCTAssertTrue(seeAll.waitForExistence(timeout: 5))
        XCTAssertTrue(seeAll.label.contains(heading.label), "See All names its rail")
    }

    /// A tile whose artwork didn't load holds an image as one with artwork
    /// does. Without one, VoiceOver's read-ahead read that tile's name
    /// whenever Right found nothing past a rail's end, while focus stayed
    /// put (M5, finding 9): it passes over tiles that hold an image.
    func test_tileWithoutArtwork_holdsAnImage_asOneWithArtworkDoes() {
        let app = launchAtHomeTile(scenario: "missingTileArtwork")
        // The artwork itself has no identifier; XCUITest also lists the
        // placeholder's hidden glyph, named for its symbol ("film").
        let artwork = NSPredicate(format: "identifier == ''")
        let loaded = app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.episodeID(season: 1, episode: 1))]
        XCTAssertTrue(loaded.images.matching(artwork).firstMatch.waitForExistence(timeout: 10), "A tile with artwork holds an image")
        let missing = app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.partWatchedMovieID)]
        XCTAssertTrue(missing.exists)
        XCTAssertTrue(missing.images.matching(artwork).firstMatch.waitForExistence(timeout: 5), "So does one without")
    }

    /// Far below the hero, the hero is still built, so Menu's focus lands on
    /// Play without waiting for a scroll to rebuild it: under VoiceOver that
    /// scroll never starts, and focus set on a torn-down Play was refused
    /// every time, snapping back to the tile (M5, Benjamin, 2026-10-10).
    func test_heroStaysBuilt_farBelowIt_soMenuLandsOnPlay() {
        let app = launchAtHome()
        let play = app.buttons[A11yID.TV.Main.heroPlay]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        focusFirstRailTile(app)
        press(.down, times: 10)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(play.exists, "The hero is built however far the page scrolls")
        press(.menu)
        XCTAssertTrue(waitForFocus(play), "Menu goes back to the hero's Play")
    }

    /// Back from a tile's page, Home keeps the tile on screen: tvOS's own
    /// focus on Play as Home came back sent it to its top, leaving the tile
    /// cut off at the foot (Benjamin, 2026-10-07).
    func test_backFromARailTile_keepsTheTileOnScreen() {
        let app = launchAtHome()
        focusFirstRailTile(app)
        let tileID = A11yID.TV.Main.tile(UITestFixtureIdentity.partWatchedMovieID)
        // The title is in more than one rail: read the one with focus.
        let focused = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        press(.down, times: 2)
        XCTAssertTrue(poll(timeout: 5) { focused.identifier != tileID })
        press(.up, times: 2)
        XCTAssertTrue(poll(timeout: 5) { focused.identifier == tileID })
        openDetailFromFocusedTile(app)
        press(.menu)
        XCTAssertTrue(poll(timeout: 5) { focused.identifier == tileID })
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(focused.identifier, tileID)
        XCTAssertLessThanOrEqual(focused.frame.maxY, app.frame.maxY, "The focused tile is wholly on screen")
    }

    /// Back on Home by its sidebar row from a tile's page, focus lands on
    /// Play while the page is settling, and the backdrop used to come back
    /// only once focus moved again.
    func test_backFromARailTilesPage_byTheHomeRow_showsTheHeroBackdrop() {
        let app = launchAtHome()
        let backdrop = app.otherElements[A11yID.TV.Main.heroBackdrop]
        XCTAssertTrue(backdrop.waitForExistence(timeout: 5), "The hero's backdrop shows")
        focusFirstRailTile(app)
        XCTAssertTrue(poll(timeout: 5) { !backdrop.exists }, "Below the hero the backdrop fades")
        openDetailFromFocusedTile(app)
        press(.left)
        let home = app.buttons[A11yID.TV.Sidebar.home]
        XCTAssertTrue(waitForFocus(home), "Left from the page opens the rail on Home's row")
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.heroPlay]), "Home is back on the hero")
        XCTAssertTrue(backdrop.waitForExistence(timeout: 5), "and its backdrop shows again")
    }

    func test_moreInfo_opensTheDetailPage() {
        let app = launchAtHome()
        press(.right)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.heroInfo]))
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.play]))
        press(.menu)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.heroInfo]))
    }

    /// Right from More Info pages the hero forward, wrapping to the first
    /// item after the last; Left from Play always opens the rail.
    func test_hero_pagesForwardByHand_wraps_andLeftOpensTheRail() {
        let app = launchAtHome()
        let title = app.descendants(matching: .any)[A11yID.TV.Main.heroTitle]
        let dots = app.descendants(matching: .any)[A11yID.TV.Main.heroDots]
        let first = title.label
        press(.right)
        let info = app.buttons[A11yID.TV.Main.heroInfo]
        XCTAssertTrue(waitForFocus(info))
        press(.right)
        XCTAssertTrue(poll(timeout: 5) { title.label != first }, "Right from More Info shows the next item")
        XCTAssertTrue(waitForFocus(info), "Focus stays on More Info")

        // "Item 2 of N": page on until it reads item 1 again.
        let count = Int(dots.label.split(separator: " ").last ?? "") ?? 0
        XCTAssertGreaterThan(count, 1)
        for _ in 0..<(count - 1) {
            press(.right)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        XCTAssertTrue(poll(timeout: 5) { title.label == first }, "After the last item it wraps to the first")

        press(.left)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.heroPlay]))
        press(.left)
        XCTAssertTrue(waitForExpanded(app.buttons[A11yID.TV.Sidebar.home]), "Left from Play opens the rail")
    }

    /// The harness freezes ambient motion, so the hero must not move by
    /// itself here; the timer's rules are pinned by `TVHeroPagerTests`.
    func test_hero_staysPut_underTheHarness() {
        let app = launchAtHome()
        let title = app.descendants(matching: .any)[A11yID.TV.Main.heroTitle]
        let first = title.label
        RunLoop.current.run(until: Date().addingTimeInterval(7))
        XCTAssertEqual(title.label, first)
    }

    func test_seeAll_opensAGrid_andMenuReturnsToIt() {
        let app = launchAtHome()
        // Recently Added Movies, the third rail in the fixture's order after
        // Continue Watching and Next Up, always has one. Its See All is the
        // last thing in a lazy row, so it exists only once walked to.
        let seeAll = app.buttons[A11yID.TV.Main.seeAll("Recently Added Movies")]
        focusFirstRailTile(app)
        press(.down, times: 2)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        for _ in 0..<20 where !(seeAll.exists && seeAll.hasFocus) { press(.right) }
        XCTAssertTrue(waitForFocus(seeAll))
        press(.select)
        XCTAssertTrue(waitForFocus(firstLibraryTile(app)), "See All opens a grid, with the rail still on Home's row")
        XCTAssertTrue(isCollapsed(app.buttons[A11yID.TV.Sidebar.home]))
        press(.menu)
        XCTAssertTrue(waitForFocus(seeAll))
    }

    /// Another page chosen from the sidebar, then Home again: a fresh Home,
    /// focus on the hero's Play rather than the tile it was left on
    /// (Benjamin, 2026-10-20).
    func test_leavingForAnotherPage_andComingBack_landsOnTheHero() {
        let app = launchAtHome()
        let tile = focusFirstRailTile(app)
        press(.left)
        let search = app.buttons[A11yID.TV.Sidebar.search]
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Sidebar.home]), "Left from a rail's first tile opens the rail")
        press(.down)
        XCTAssertTrue(waitForFocus(search))
        press(.select)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))

        press(.menu)
        XCTAssertTrue(waitForFocus(search))
        press(.up)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Sidebar.home]))
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.heroPlay]), "Home starts fresh, on the hero")
        XCTAssertFalse(tile.hasFocus)
    }

    /// No Libraries rail: the sidebar already lists every library
    /// (Benjamin, 2026-10-05).
    func test_home_hasNoLibrariesRail() {
        let app = launchAtHome()
        let library = app.buttons[A11yID.TV.Main.library(UITestFixtureIdentity.moviesLibraryID)]
        // Down to the bottom of Home, a rail at a time, past every rail it
        // discovers: where the Libraries rail used to be built last.
        for _ in 0..<15 where !library.exists {
            press(.down)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        XCTAssertFalse(library.exists, "Home lists no libraries")
    }

    /// Rails keep arriving while the spinner at the bottom is on screen,
    /// however many candidates come up too thin: here every one but Drama's.
    /// The spinner used to load one batch when it appeared and never again,
    /// so an empty batch left it spinning for good.
    func test_moreRails_keepLoading_pastBatchesThatFindNothing() {
        let app = launchAtHome(scenario: "thinDynamicRails")
        let drama = app.descendants(matching: .any)[A11yID.TV.Main.rail("Drama Movies")]
        let deadline = Date().addingTimeInterval(40)
        while !drama.exists, Date() < deadline {
            press(.down)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTAssertTrue(drama.exists, "The one rail with enough titles arrives")
    }

    /// A decade rail (#169) arrives among the dynamic rails; `decadeRails`
    /// leaves "2010s Movies" as the only one.
    func test_decadeRail_appears() {
        let app = launchAtHome(scenario: "decadeRails")
        let decade = app.descendants(matching: .any)[A11yID.TV.Main.rail("2010s Movies")]
        let deadline = Date().addingTimeInterval(40)
        while !decade.exists, Date() < deadline {
            press(.down)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTAssertTrue(decade.exists, "The 2010s movies make a decade rail")
    }

    func test_failedHome_showsRetry() {
        let app = launch(scenario: "failingHome", seedSession: true)
        let retry = app.buttons[A11yID.TV.Main.retry]
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        XCTAssertTrue(waitForFocus(retry))
    }
}
