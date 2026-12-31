import XCTest

/// Detail pages inside the shell: a tile opens one beside the rail, Menu pops
/// it back to the tile, and a More Like This chain past the keep-alive cap
/// unwinds one page at a time.
final class DetailJourneyTests: TVUITestCase {
    func test_tile_opensItsDetailPage_besideTheRail_andMenuReturnsToTheTile() {
        let app = launchAtHomeTile()
        let tile = app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.partWatchedMovieID)]
        openDetailFromFocusedTile(app)
        XCTAssertTrue(isCollapsed(app.buttons[A11yID.TV.Sidebar.home]), "The rail stays beside a detail page")
        XCTAssertTrue(app.buttons[A11yID.TV.Detail.restart].exists, "A part-watched movie offers Restart")

        press(.menu)
        XCTAssertTrue(waitForFocus(tile), "Menu pops the page and focus returns to the tile")
        XCTAssertFalse(app.buttons[A11yID.TV.Detail.play].exists)
        XCTAssertTrue(isCollapsed(app.buttons[A11yID.TV.Sidebar.home]), "Menu popped; it did not open the rail")
    }

    func test_menuOnTheRootPage_stillOpensTheRail() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        press(.menu)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.partWatchedMovieID)]))
        // On Home below the hero, Menu first goes back to the hero
        // (Benjamin, 2026-10-07).
        press(.menu)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.heroPlay]))
        press(.menu)
        XCTAssertTrue(waitForExpanded(app.buttons[A11yID.TV.Sidebar.home]), "With the path empty, Menu opens the rail")
    }

    func test_play_thenMenu_returnsToTheDetailPage() {
        let app = launchAtHomeTile()
        let play = openDetailFromFocusedTile(app)
        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Player.elapsed].waitForExistence(timeout: 10))
        leavePlayer(app)
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertTrue(poll(timeout: 5) { !app.staticTexts[A11yID.TV.Player.elapsed].exists })
        press(.menu)
        // Continue Watching's next tile is the same shape, unfocused.
        let tile = app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.partWatchedMovieID)]
        let next = app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.episodeID(season: 1, episode: 1))]
        XCTAssertTrue(waitForFocusOrLift(tile, beside: next), "Menu pops the page and focus returns to the tile")
        let home = app.buttons[A11yID.TV.Sidebar.home]
        // An opening rail would take focus off the tile, which the wait above
        // already fails on; a timed "stays closed" wait would attach a tree to
        // every passing run (`poll` attaches one when it times out).
        XCTAssertTrue(waitForCollapsed(home), "Menu popped; it did not open the rail")
    }

    func test_watched_andFavorite_toggle() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        let watched = app.buttons[A11yID.TV.Detail.watched]
        let before = watched.label
        for _ in 0..<3 where !watched.hasFocus { press(.right) }
        XCTAssertTrue(waitForFocus(watched))
        press(.select)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: watched)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 5), .completed)
    }

    /// #528: a title marked watched on another Apple TV while this one slept
    /// shows as watched when the app comes back, on the page left open.
    func test_returningFromTheBackground_refreshesThePageOnShow() {
        let movie = UITestFixtureIdentity.primaryMovieID
        let app = launch(seedSession: true, extraArguments: ["-UITestWatchedWhileAway", movie])
        XCTAssertTrue(app.buttons[A11yID.TV.Main.heroPlay].waitForExistence(timeout: 10), "Home's hero shows Play")
        app.open(URL(string: "dionysus://item/\(movie)")!)
        let watched = app.buttons[A11yID.TV.Detail.watched]
        XCTAssertTrue(watched.waitForExistence(timeout: 10))
        let before = watched.label

        XCUIRemote.shared.press(.home)
        // tvOS takes a moment to move the app to the background; brought
        // back before then, it never left.
        XCTAssertTrue(poll(timeout: 10) { app.state == .runningBackground || app.state == .runningBackgroundSuspended }, "The app went to the background")
        app.activate()
        XCTAssertTrue(poll(timeout: 10) { watched.label != before }, "The page refreshed on return and shows the title watched")
    }

    /// Review Focus 2. Six pages deep is past the cap (four live pages), so
    /// the first detail pages are torn down and rebuilt on the way back.
    func test_moreLikeThisChain_pastTheCap_unwindsToTheRootTile() {
        let app = launchAtHomeTile()
        let tile = app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.partWatchedMovieID)]
        openDetailFromFocusedTile(app)
        let similar = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tv.detail.similar."))
        for depth in 2...6 {
            // Down from the actions to More Like This.
            let focusedSimilar = app.buttons.matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", "tv.detail.similar.")).firstMatch
            for _ in 0..<6 where !focusedSimilar.exists { press(.down) }
            XCTAssertTrue(focusedSimilar.waitForExistence(timeout: 5), "Depth \(depth): More Like This is reachable")
            XCTAssertTrue(similar.count > 0)
            press(.select)
            XCTAssertTrue(poll(timeout: 10) { !focusedSimilar.exists && app.buttons[A11yID.TV.Detail.play].hasFocus }, "Depth \(depth): the next page opens on Play")
        }
        // A page kept alive comes back on the More Like This tile it was left
        // from, below its header, so Menu first goes back to its Play and the
        // next pops (Benjamin, 2026-10-07). One rebuilt past the cap opens
        // on Play, its landing view, so one Menu pops it.
        let play = app.buttons[A11yID.TV.Detail.play]
        let focusedSimilar = app.buttons.matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", "tv.detail.similar.")).firstMatch
        press(.menu)
        for depth in stride(from: 5, through: 1, by: -1) {
            // tvOS focuses Play for a moment as a page comes back, before
            // the page puts focus back on the tile it had: let it settle.
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            XCTAssertTrue(poll(timeout: 5) { focusedSimilar.exists || play.hasFocus }, "Back at depth \(depth): focus is on the tile it left from, or on Play")
            XCTAssertTrue(isCollapsed(app.buttons[A11yID.TV.Sidebar.home]), "Back at depth \(depth): the rail did not open")
            if focusedSimilar.exists {
                press(.menu)
                XCTAssertTrue(waitForFocus(play), "Depth \(depth): Menu goes to Play first")
            }
            press(.menu)
        }
        XCTAssertTrue(waitForFocus(tile), "The last Menu lands on the tile the chain started from")
    }

    /// Review Focus 5.
    func test_failedDetail_showsRetry_andMenuPops() {
        let app = launchAtHomeTile(scenario: "failingDetail")
        _ = openMovies(app)
        let failing = app.buttons[A11yID.TV.Library.tile(UITestFixtureIdentity.movieID(3))]
        for _ in 0..<12 where !failing.hasFocus { press(.right) }
        XCTAssertTrue(waitForFocus(failing))
        press(.select)
        let retry = app.buttons[A11yID.TV.Detail.retry]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForFocus(retry), "Retry takes focus, so Menu has somewhere to go from")
        press(.menu)
        XCTAssertTrue(waitForFocus(failing))
    }

    /// Down from the actions walks the page a row at a time (Benjamin,
    /// 2026-10-02): Cast & Crew, which can be walked; More Like This; then
    /// Details, which opens the full list.
    func test_down_walksCast_thenMoreLikeThis_thenDetails() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        func focused(_ prefix: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", prefix)).firstMatch
        }

        press(.down)
        let cast = focused("tv.detail.cast.")
        XCTAssertTrue(cast.waitForExistence(timeout: 5), "Down from the actions lands in Cast & Crew")
        let firstFocused = cast.identifier
        press(.right)
        XCTAssertTrue(poll(timeout: 5) { focused("tv.detail.cast.").identifier != firstFocused }, "The rail can be walked")

        press(.down)
        let similar = focused("tv.detail.similar.")
        XCTAssertTrue(similar.waitForExistence(timeout: 5), "Down again lands in More Like This")

        press(.down)
        let details = app.buttons[A11yID.TV.Detail.details]
        XCTAssertTrue(waitForFocus(details), "Down again reaches Details")
        XCTAssertLessThanOrEqual(details.frame.maxY, app.frame.maxY, "…scrolled wholly on screen")

        // Select opens the full list over the page; Menu closes it.
        press(.select)
        let full = app.staticTexts[A11yID.TV.Detail.fullDetailsTitle]
        XCTAssertTrue(full.waitForExistence(timeout: 5), "Select on Details opens the full list")
        press(.menu)
        XCTAssertTrue(poll(timeout: 5) { !full.exists })
        XCTAssertTrue(details.exists, "Menu closes the list, back on the detail page")
        press(.up)
        XCTAssertTrue(focused("tv.detail.similar.").waitForExistence(timeout: 5), "Up returns to More Like This")
    }

    /// Cast & Crew is one container named for its heading, so VoiceOver says
    /// it on the way in, as Home's rails do (M5): a heading beside the row
    /// wasn't read.
    func test_castAndCrew_isNamedForItsHeading() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        press(.down)
        let heading = app.staticTexts[A11yID.TV.Detail.castHeading]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        let group = app.otherElements[A11yID.TV.Detail.castGroup]
        XCTAssertTrue(group.exists, "Cast & Crew is one container")
        XCTAssertEqual(group.label, heading.label, "Named for its heading")
        let row = app.otherElements[A11yID.TV.Detail.castRow]
        XCTAssertTrue(row.exists, "Its lazy row is a container too")
        XCTAssertEqual(row.label, heading.label, "Named for the heading as well")
    }

    /// More Like This's lazy row is named for its heading: VoiceOver says
    /// the name of the container focus enters, and a lazy stack is a
    /// container of its own, so the rail's name went unsaid on detail pages
    /// while Home's rails, built every tile at once, said theirs (M5).
    func test_moreLikeThis_isNamedForItsHeading() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        let heading = app.staticTexts[A11yID.TV.Detail.similarHeading]
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        let group = app.otherElements[A11yID.TV.Detail.similarGroup]
        XCTAssertTrue(group.exists, "More Like This is one container")
        XCTAssertEqual(group.label, heading.label, "Named for its heading")
        let row = app.otherElements[A11yID.TV.Detail.similarRow]
        XCTAssertTrue(row.exists, "Its lazy row is a container too")
        XCTAssertEqual(row.label, heading.label, "Named for the heading as well")
    }

    /// "Included In" sits between Cast & Crew and More Like This, as on iOS.
    /// A collection's tile opens its page, and Menu comes back to the tile.
    func test_includedIn_opensTheCollection_andMenuReturnsToItsTile() {
        let app = launchAtHome()
        // Movie 1 is in the fixture box set; Continue Watching's movie isn't.
        app.open(URL(string: "dionysus://item/\(UITestFixtureIdentity.primaryMovieID)?section=cast")!)
        func focused(_ prefix: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", prefix)).firstMatch
        }
        XCTAssertTrue(focused("tv.detail.cast.").waitForExistence(timeout: 10), "The link focuses Cast & Crew")

        let collection = app.buttons[A11yID.TV.Detail.includedIn(UITestFixtureIdentity.boxSetID)]
        press(.down)
        XCTAssertTrue(waitForFocus(collection), "Down from Cast & Crew lands in Included In")
        let heading = app.staticTexts[A11yID.TV.Detail.includedInHeading]
        XCTAssertTrue(heading.exists)
        XCTAssertEqual(app.otherElements[A11yID.TV.Detail.includedInGroup].label, heading.label, "Named for its heading")
        XCTAssertEqual(app.otherElements[A11yID.TV.Detail.includedInRow].label, heading.label, "Named for the heading as well")

        press(.select)
        XCTAssertTrue(focused("tv.detail.member.").waitForExistence(timeout: 10), "The tile opens the collection's page")
        press(.menu)
        XCTAssertTrue(waitForFocus(collection), "Menu returns to the collection's tile")

        press(.down)
        XCTAssertTrue(focused("tv.detail.similar.").waitForExistence(timeout: 5), "Down again lands in More Like This")
        press(.up)
        XCTAssertTrue(waitForFocus(collection))
        press(.menu)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.play]), "Menu below the header goes back to Play first")
    }

    /// A title in no collection has no "Included In" rail.
    func test_includedIn_isAbsentForATitleInNoCollection() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Detail.similarHeading].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts[A11yID.TV.Detail.includedInHeading].exists)
    }

    /// Each Full Details section is a container named for its heading:
    /// VoiceOver read "Dolby Digital - Stereo" with no "Audio" (M5).
    func test_fullDetails_sectionsAreNamedForTheirHeadings() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        let details = app.buttons[A11yID.TV.Detail.details]
        for _ in 0..<5 where !details.hasFocus { press(.down) }
        XCTAssertTrue(waitForFocus(details))
        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Detail.fullDetailsTitle].waitForExistence(timeout: 5))
        let heading = app.staticTexts[A11yID.TV.Detail.fullDetailsSectionTitle("about")]
        let section = app.descendants(matching: .any)[A11yID.TV.Detail.fullDetailsSection("about")]
        XCTAssertTrue(heading.exists)
        XCTAssertTrue(section.exists, "The section is one container")
        XCTAssertEqual(section.label, heading.label, "Named for its heading")
    }

    /// The format badges are one element, read in full words, as iOS's row
    /// is: one stop each, VoiceOver read "DD plus", "CC" (M5).
    func test_formatBadges_areReadAsOneElement() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        let badges = app.descendants(matching: .any)[A11yID.TV.Detail.badges]
        XCTAssertTrue(badges.waitForExistence(timeout: 10), "The badge row is one element")
        // XCUITest still lists the badges inside (as it does hidden rows),
        // so the check is the row's label: every badge's text, and more.
        let shown = badges.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        XCTAssertFalse(shown.isEmpty)
        XCTAssertTrue(shown.allSatisfy { badges.label.contains($0) || ["DD+", "DD", "CC"].contains($0) }, "\(badges.label) reads \(shown)")
        XCTAssertGreaterThan(badges.label.count, shown.joined(separator: ", ").count, "One element with its own label")
    }

    /// Back up to the actions, the page returns to its starting position:
    /// the whole logo on show, not cut off at the top (Benjamin, 2026-10-02).
    /// Down is pressed the moment the page opens: the start position is the
    /// page's top, not something recorded after a pause.
    func test_upToTheActions_scrollsBackToTheTop() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        let title = app.descendants(matching: .any)[A11yID.TV.Detail.title]
        let startY = title.frame.minY
        press(.down, times: 2)
        XCTAssertTrue(poll(timeout: 5) { !title.exists || title.frame.minY < startY - 100 }, "Moving down scrolls the header away")
        press(.up, times: 2)
        // Up from Cast & Crew lands on whichever action sits beneath the
        // focused person, not necessarily Play.
        let action = app.buttons.matching(NSPredicate(format: "hasFocus == true AND identifier IN %@", [
            A11yID.TV.Detail.play, A11yID.TV.Detail.restart, A11yID.TV.Detail.watched, A11yID.TV.Detail.favorite
        ])).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), "Up twice is back on the action row")
        XCTAssertTrue(poll(timeout: 5) { title.exists && abs(title.frame.minY - startY) < 2 }, "Back at the actions, the page is where it started")
    }

    /// Up from a cast member far to the right of the action row still
    /// reaches it (Benjamin, 2026-10-02): nothing sits directly above.
    func test_upFromAFarCastMember_reachesTheActions() {
        let app = launchAtHomeTile(scenario: "largeCast")
        openDetailFromFocusedTile(app)
        press(.down)
        let cast = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", "tv.detail.cast.")).firstMatch
        XCTAssertTrue(cast.waitForExistence(timeout: 5))
        press(.right, times: 6)
        XCTAssertTrue(poll(timeout: 5) { cast.exists && cast.frame.minX > app.buttons[A11yID.TV.Detail.favorite].frame.maxX },
                      "Focus is on a person right of the last action")
        press(.up)
        let action = app.buttons.matching(NSPredicate(format: "hasFocus == true AND identifier IN %@", [
            A11yID.TV.Detail.play, A11yID.TV.Detail.restart, A11yID.TV.Detail.watched, A11yID.TV.Detail.favorite
        ])).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), "Up reaches the action row")
    }

    /// A title with no backdrop shows its poster beside the title instead,
    /// and no placeholder glyph mid-screen; one with a backdrop shows neither.
    func test_noBackdrop_showsThePosterBesideTheTitle() {
        let app = launchAtHomeTile(scenario: "noBackdrop")
        openDetailFromFocusedTile(app)
        let art = app.descendants(matching: .any)[A11yID.TV.Detail.headerArt]
        XCTAssertTrue(art.waitForExistence(timeout: 10))
        let title = app.descendants(matching: .any)[A11yID.TV.Detail.title]
        XCTAssertGreaterThan(art.frame.minX, title.frame.maxX, "Opposite the title, on the right")
        XCTAssertLessThanOrEqual(art.frame.maxX, app.frame.maxX)
        let startY = art.frame.minY
        press(.down)
        XCTAssertTrue(poll(timeout: 5) { art.frame.minY < startY }, "It scrolls with the header")
    }

    /// An episode's wide art sits top-right, clear of the text beneath it:
    /// pinned at the foot like a poster, it ran across the synopsis
    /// (Benjamin, 2026-10-07).
    func test_noBackdrop_anEpisodesWideArt_staysAboveTheSynopsis() {
        let app = launchAtHomeTile(scenario: "noBackdrop")
        press(.right)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.episodeID(season: 1, episode: 1))]))
        openDetailFromFocusedTile(app)
        let art = app.descendants(matching: .any)[A11yID.TV.Detail.headerArt]
        XCTAssertTrue(art.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(art.frame.width, art.frame.height, "Wide art, not a poster")
        let overview = app.descendants(matching: .any)[A11yID.TV.Detail.overview]
        XCTAssertTrue(overview.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(art.frame.maxY, overview.frame.minY, "Above the synopsis")
        XCTAssertFalse(art.frame.intersects(overview.frame))
    }

    func test_withABackdrop_thereIsNoHeaderArt() {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        XCTAssertTrue(app.buttons[A11yID.TV.Detail.watched].waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)[A11yID.TV.Detail.headerArt].exists)
    }

    // MARK: Versions (#289)

    /// Full Details for `itemID`, reached by a link to its page's Details
    /// panel (the route there isn't what these test) and Select.
    private func openFullDetails(_ itemID: String, scenario: String) -> XCUIApplication {
        let app = launchAtHome(scenario: scenario)
        app.open(URL(string: "dionysus://item/\(itemID)?section=details")!)
        let details = app.buttons[A11yID.TV.Detail.details]
        XCTAssertTrue(waitForFocus(details, timeout: 10), "The link focuses the Details panel")
        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Detail.fullDetailsTitle].waitForExistence(timeout: 5))
        return app
    }

    /// A title with two versions shows one at a time, under tabs that follow
    /// focus as a tvOS tab bar does; Down reaches the sections and Up comes
    /// back to the version on show, not the nearest tab.
    func test_fullDetails_versionTabs_switchTheTechnicalSections() {
        let movie = UITestFixtureIdentity.primaryMovieID
        let app = openFullDetails(movie, scenario: "multipleVersions")
        func section(_ id: String) -> XCUIElement { app.descendants(matching: .any)[A11yID.TV.Detail.fullDetailsSection(id)] }
        let fourK = app.buttons[A11yID.TV.Detail.versionTab("\(movie)-4k")]
        let hd = app.buttons[A11yID.TV.Detail.versionTab("\(movie)-1080p")]

        XCTAssertTrue(waitForFocus(fourK), "Focus starts on the version on show, the first")
        XCTAssertTrue(fourK.isSelected)
        XCTAssertTrue(section("video.\(movie)-4k").exists)

        press(.right)
        XCTAssertTrue(waitForFocus(hd))
        XCTAssertTrue(poll(timeout: 5) { section("video.\(movie)-1080p").exists }, "Focusing a tab shows its version")
        XCTAssertFalse(section("video.\(movie)-4k").exists, "Only the version on show")
        XCTAssertTrue(hd.isSelected)
        XCTAssertFalse(fourK.isSelected)
        let heading = app.staticTexts[A11yID.TV.Detail.fullDetailsSectionTitle("video.\(movie)-1080p")]
        XCTAssertEqual(section("video.\(movie)-1080p").label, heading.label, "Named for its heading")
        XCTAssertFalse(heading.label.contains("1080p"), "No version suffix: the tab says which")

        press(.down)
        XCTAssertTrue(poll(timeout: 5) { app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", "tv.detail.fullDetails.section.")).firstMatch.exists },
                      "Down from the tabs reaches the sections")
        for _ in 0..<4 where !hd.hasFocus { press(.up) }
        XCTAssertTrue(waitForFocus(hd), "Up returns to the version on show")
        XCTAssertTrue(hd.isSelected, "Coming back up didn't switch the version")
    }

    /// One version, no tabs: Full Details looks as it always did.
    func test_fullDetails_singleVersion_hasNoTabs() {
        let movie = UITestFixtureIdentity.primaryMovieID
        let app = openFullDetails(movie, scenario: "standard")
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Detail.fullDetailsSection("video.default")].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tv.detail.fullDetails.version.")).count, 0)
    }
}
