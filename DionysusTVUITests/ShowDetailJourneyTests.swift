import XCTest

/// A show's page: Play names the episode it starts, season tabs switch the
/// episode rail, and an episode tile plays.
final class ShowDetailJourneyTests: TVUITestCase {
    private func episode(_ app: XCUIApplication, season: Int, _ number: Int) -> XCUIElement {
        app.buttons[A11yID.TV.Detail.episode(UITestFixtureIdentity.episodeID(season: season, episode: number))]
    }

    /// Opens the fixture series from the TV Shows library.
    private func openSeries(_ app: XCUIApplication, waitsForPlay: Bool = true) {
        openRailFromHome(app)
        pressDown(until: app.buttons[A11yID.TV.Sidebar.library(UITestFixtureIdentity.showsLibraryID)])
        press(.select)
        let tile = app.buttons[A11yID.TV.Library.tile(UITestFixtureIdentity.seriesID)]
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForFocus(tile))
        if waitsForPlay { openDetailFromFocusedTile(app) } else { press(.select) }
    }

    func test_show_namesTheEpisodeOnPlay_andListsItsSeasonsEpisodes() {
        let app = launchAtHome()
        openSeries(app)
        let play = app.buttons[A11yID.TV.Detail.play]
        // The stub's Next Up for the series is S1:E2.
        XCTAssertTrue(poll(timeout: 10) { play.label.contains("S1:E2") }, "Play names the episode it starts")
        XCTAssertTrue(play.hasFocus, "Focus stays on Play while its episode is resolved")
        XCTAssertTrue(episode(app, season: 1, 1).waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Detail.badges].waitForExistence(timeout: 10), "The episode's format badges show, as on a movie's page")
        let subject = app.staticTexts[A11yID.TV.Detail.detailsSubject]
        XCTAssertTrue(poll(timeout: 10) { subject.exists && subject.label.contains("S1:E2") }, "Details describes the episode Play starts")
    }

    /// On its own show's page an episode reads its caption, not its show's
    /// name: VoiceOver read "American Horror Story, S1:E1 · Pilot" (M5).
    func test_episodeTile_doesNotRepeatItsShowsName() {
        let app = launchAtHome()
        openSeries(app)
        let title = app.descendants(matching: .any)[A11yID.TV.Detail.title]
        let tile = episode(app, season: 1, 1)
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        XCTAssertTrue(title.exists)
        XCTAssertFalse(title.label.isEmpty)
        XCTAssertFalse(tile.label.contains(title.label), "\(tile.label) names its show")
    }

    func test_seasonTab_switchesTheEpisodeRail() {
        let app = launchAtHome()
        openSeries(app)
        XCTAssertTrue(episode(app, season: 1, 1).waitForExistence(timeout: 10))
        let seasonTwo = app.buttons[A11yID.TV.Detail.season("season-2")]
        let seasonOne = app.buttons[A11yID.TV.Detail.season("season-1")]
        press(.down)
        XCTAssertTrue(waitForFocus(seasonOne), "Down from the actions lands on the season on show, not the tab nearest Play")
        press(.right)
        XCTAssertTrue(waitForFocus(seasonTwo))
        XCTAssertTrue(episode(app, season: 2, 1).waitForExistence(timeout: 10), "Focusing a tab shows its season, no Select needed")
        XCTAssertTrue(poll(timeout: 5) { !self.episode(app, season: 1, 1).exists })
        press(.down)
        XCTAssertTrue(waitForFocus(episode(app, season: 2, 1)))
        press(.up)
        XCTAssertTrue(waitForFocus(seasonTwo), "Up from the episodes returns to their season's tab, and the season stays")
        XCTAssertTrue(episode(app, season: 2, 1).exists)
    }

    /// Below the episodes a show has the movie page's rails.
    func test_down_fromTheEpisodes_reachesMoreLikeThis() {
        let app = launchAtHome()
        openSeries(app)
        XCTAssertTrue(episode(app, season: 1, 1).waitForExistence(timeout: 10))
        let similar = app.buttons.matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", "tv.detail.similar.")).firstMatch
        for _ in 0..<5 where !similar.exists { press(.down) }
        XCTAssertTrue(similar.waitForExistence(timeout: 5))
        press(.select)
        XCTAssertTrue(poll(timeout: 10) { !similar.exists && app.buttons[A11yID.TV.Detail.play].hasFocus }, "A More Like This tile opens its own page")
        press(.menu)
        XCTAssertTrue(similar.waitForExistence(timeout: 5), "Menu returns to the tile on the show's page")

        // Details is the last row, as on a movie's page.
        press(.down)
        let details = app.buttons[A11yID.TV.Detail.details]
        XCTAssertTrue(waitForFocus(details))
        // Walking through the rail chooses nothing: Details is still the
        // episode Play starts.
        XCTAssertTrue(app.staticTexts[A11yID.TV.Detail.detailsSubject].label.contains("S1:E2"))
        press(.select)
        let full = app.staticTexts[A11yID.TV.Detail.fullDetailsTitle]
        XCTAssertTrue(full.waitForExistence(timeout: 5), "Select on Details opens the full list")
        press(.menu)
        XCTAssertTrue(poll(timeout: 5) { !full.exists })
    }

    /// A show in a collection has the movie page's "Included In" rail too.
    func test_includedIn_opensTheCollection_andMenuReturnsToItsTile() {
        let app = launchAtHome(scenario: "showInCollection")
        openSeries(app)
        XCTAssertTrue(episode(app, season: 1, 1).waitForExistence(timeout: 10))
        let collection = app.buttons[A11yID.TV.Detail.includedIn(UITestFixtureIdentity.boxSetID)]
        XCTAssertTrue(collection.waitForExistence(timeout: 10))
        for _ in 0..<5 where !collection.hasFocus { press(.down) }
        XCTAssertTrue(waitForFocus(collection), "Included In is reachable below the episodes")
        press(.select)
        let member = app.buttons.matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", "tv.detail.member.")).firstMatch
        XCTAssertTrue(member.waitForExistence(timeout: 10), "The tile opens the collection's page")
        press(.menu)
        XCTAssertTrue(waitForFocus(collection), "Menu returns to the collection's tile")
    }

    /// An episode tile turns the page to that episode, in place, rather
    /// than playing it: focus goes to Play, which is now that episode.
    func test_episodeTile_turnsThePageToThatEpisode_withFocusOnPlay() {
        let app = launchAtHome()
        openSeries(app)
        let third = episode(app, season: 1, 3)
        XCTAssertTrue(third.waitForExistence(timeout: 10))
        let play = app.buttons[A11yID.TV.Detail.play]
        // Play, not the title: the header gains the episode's name, which
        // moves the title up.
        let startY = play.frame.minY
        press(.down, times: 2)
        XCTAssertTrue(waitForFocus(episode(app, season: 1, 1)), "Down from the tabs lands on the first episode")
        press(.right, times: 2)
        XCTAssertTrue(waitForFocus(third))
        press(.select)
        XCTAssertTrue(waitForFocus(play), "Focus goes to Play")
        XCTAssertFalse(app.staticTexts[A11yID.TV.Player.elapsed].exists, "The tile didn't play")
        XCTAssertTrue(poll(timeout: 5) { play.label.contains("S1:E3") }, "Play is the episode chosen, not the show's next one")
        XCTAssertTrue(poll(timeout: 5) { abs(play.frame.minY - startY) < 2 }, "The page is back at its top")
        let subject = app.staticTexts[A11yID.TV.Detail.detailsSubject]
        XCTAssertTrue(subject.label.contains("S1:E3"), "Details describes the episode chosen")

        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Player.elapsed].waitForExistence(timeout: 10))
        leavePlayer(app)
        XCTAssertTrue(poll(timeout: 5) { !app.staticTexts[A11yID.TV.Player.elapsed].exists })
        XCTAssertTrue(play.label.contains("S1:E3"), "Back on the same episode's page")
    }

    /// A Continue Watching episode tile opens its show's page on that
    /// episode, as iOS does.
    func test_episodeTileOnHome_opensItsShowPage_onThatEpisode() {
        let app = launchAtHomeTile()
        let episodeTile = app.buttons[A11yID.TV.Main.tile(UITestFixtureIdentity.episodeID(season: 1, episode: 1))]
        press(.right)
        XCTAssertTrue(waitForFocus(episodeTile))
        let play = openDetailFromFocusedTile(app)
        XCTAssertTrue(play.label.contains("S1:E1"), "Play is the episode the tile was for")
        XCTAssertTrue(episode(app, season: 1, 1).waitForExistence(timeout: 10))
        press(.menu)
        XCTAssertTrue(waitForFocus(episodeTile))
    }

    /// Watched acts on the episode Play starts, never the whole show
    /// (Benjamin, 2026-10-25): on the series that's Next Up, S1:E2.
    func test_watched_onTheSeries_marksTheEpisodePlayStarts() {
        let app = launchAtHome()
        openSeries(app)
        let play = app.buttons[A11yID.TV.Detail.play]
        XCTAssertTrue(poll(timeout: 10) { play.label.contains("S1:E2") })
        let target = episode(app, season: 1, 2)
        let other = episode(app, season: 1, 3)
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        XCTAssertTrue(other.exists)
        let targetBefore = target.value as? String
        let otherBefore = other.value as? String

        let watched = app.buttons[A11yID.TV.Detail.watched]
        let labelBefore = watched.label
        for _ in 0..<3 where !watched.hasFocus { press(.right) }
        XCTAssertTrue(waitForFocus(watched))
        press(.select)
        XCTAssertTrue(poll(timeout: 5) { watched.label != labelBefore }, "Watched shows the episode's new state")
        XCTAssertTrue(poll(timeout: 5) { target.value as? String != targetBefore }, "The episode Play starts is marked")
        XCTAssertEqual(other.value as? String, otherBefore, "No other episode is marked")
        XCTAssertTrue(play.label.contains("S1:E2"), "Play stays on its episode")
    }

    /// Favorite acts on the episode Play starts too (Benjamin, 2026-10-25).
    func test_favorite_onTheSeries_marksTheEpisodePlayStarts() {
        let app = launchAtHome()
        openSeries(app)
        let play = app.buttons[A11yID.TV.Detail.play]
        XCTAssertTrue(poll(timeout: 10) { play.label.contains("S1:E2") })
        let target = episode(app, season: 1, 2)
        let other = episode(app, season: 1, 3)
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        XCTAssertTrue(other.exists)
        let targetBefore = target.value as? String
        let otherBefore = other.value as? String

        let favorite = app.buttons[A11yID.TV.Detail.favorite]
        let labelBefore = favorite.label
        for _ in 0..<4 where !favorite.hasFocus { press(.right) }
        XCTAssertTrue(waitForFocus(favorite))
        press(.select)
        XCTAssertTrue(poll(timeout: 5) { favorite.label != labelBefore }, "Favorite shows the episode's new state")
        XCTAssertTrue(poll(timeout: 5) { target.value as? String != targetBefore }, "The episode Play starts is the favorite")
        XCTAssertEqual(other.value as? String, otherBefore, "No other episode is marked")
    }

    /// On an episode chosen from the rail, Watched marks that episode alone.
    func test_watched_onAChosenEpisode_marksThatEpisode() {
        let app = launchAtHome()
        openSeries(app)
        let chosen = episode(app, season: 1, 3)
        let other = episode(app, season: 1, 2)
        XCTAssertTrue(chosen.waitForExistence(timeout: 10))
        let otherBefore = other.value as? String
        press(.down)
        let firstEpisode = app.buttons.matching(NSPredicate(format: "hasFocus == true AND identifier BEGINSWITH %@", "tv.detail.episode.")).firstMatch
        for _ in 0..<3 where !firstEpisode.exists { press(.down) }
        for _ in 0..<4 where !chosen.hasFocus { press(.right) }
        XCTAssertTrue(waitForFocus(chosen))
        let chosenBefore = chosen.value as? String
        press(.select)
        let play = app.buttons[A11yID.TV.Detail.play]
        XCTAssertTrue(poll(timeout: 5) { play.hasFocus && play.label.contains("S1:E3") })

        let watched = app.buttons[A11yID.TV.Detail.watched]
        let labelBefore = watched.label
        press(.right)
        XCTAssertTrue(waitForFocus(watched))
        press(.select)
        XCTAssertTrue(poll(timeout: 5) { watched.label != labelBefore }, "Watched shows the episode's new state")
        XCTAssertTrue(poll(timeout: 5) { chosen.value as? String != chosenBefore }, "The chosen episode is marked")
        XCTAssertEqual(other.value as? String, otherBefore, "No other episode is marked")
    }

    /// A show whose seasons hold no episodes: no Play button, a message in
    /// place of the rail, and focus somewhere Menu can pop from.
    func test_showWithoutEpisodes_hasNoPlay_andMenuPops() {
        let app = launchAtHome(scenario: "showWithoutEpisodes")
        openSeries(app, waitsForPlay: false)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Detail.noEpisodes].waitForExistence(timeout: 10))
        XCTAssertTrue(poll(timeout: 5) { !app.buttons[A11yID.TV.Detail.play].exists }, "Nothing to play, so no Play button")
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.watched]))
        press(.menu)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Library.tile(UITestFixtureIdentity.seriesID)]))
    }
}
