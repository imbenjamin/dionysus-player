import XCTest

/// `performAccessibilityAudit()` over the Apple TV's screens, onboarding included: the
/// tvOS counterpart of the iOS suite's file of the same name, gating on the
/// same structural audit types for the same reasons (see its
/// `auditedTypes`). Each test gets a screen on screen and asks.
///
/// Every suppression in `isKnownAcceptable` names the element it's for and
/// why; none is scoped to an audit type alone.
final class AccessibilityAuditTests: TVUITestCase {
    func test_home() throws {
        let app = launchAtHome()
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.heroPlay], timeout: 10))
        try audit(app)
    }

    /// The open sidebar (M5), and with many libraries its Libraries row.
    func test_openSidebar() throws {
        let app = launchAtHome()
        openRailFromHome(app)
        XCTAssertTrue(waitForExpanded(app.buttons[A11yID.TV.Sidebar.home]))
        try audit(app)
    }

    func test_openSidebar_withLibrariesFolded() throws {
        let app = launchAtHome(scenario: "manyLibraries")
        openRailFromHome(app)
        XCTAssertTrue(waitForExpanded(app.buttons[A11yID.TV.Sidebar.home]))
        XCTAssertTrue(app.buttons[A11yID.TV.Sidebar.librariesGroup].exists)
        try audit(app)
    }

    func test_moviePage() throws {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        try audit(app)
    }

    /// More Actions' menu, open on a movie's page. Its delete question is
    /// `TVConfirmation`, audited from Profile (`test_profileConfirmation`).
    func test_moreActionsMenu() throws {
        let app = openMoreActionsMenu()
        try audit(app)
    }

    func test_addToPlaylistPicker() throws {
        let app = openMoreActionsMenu()
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Actions.newPlaylist], timeout: 10))
        try audit(app)
    }

    func test_newPlaylistForm() throws {
        let app = openMoreActionsMenu()
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Actions.newPlaylist], timeout: 10))
        press(.select)
        XCTAssertTrue(app.textFields[A11yID.TV.Actions.nameField].waitForExistence(timeout: 5))
        try audit(app)
    }

    /// A movie's page with More's menu open on Add to Playlist.
    private func openMoreActionsMenu() -> XCUIApplication {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        let more = app.descendants(matching: .any)[A11yID.TV.Detail.more]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        for _ in 0..<6 where !app.buttons[A11yID.TV.Detail.favorite].hasFocus {
            press(.right)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        press(.right)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Actions.addToPlaylist(UITestFixtureIdentity.partWatchedMovieID)].waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        return app
    }

    func test_showPage() throws {
        let app = launchAtHome()
        openRailFromHome(app)
        pressDown(until: app.buttons[A11yID.TV.Sidebar.library(UITestFixtureIdentity.showsLibraryID)])
        press(.select)
        let tile = app.buttons[A11yID.TV.Library.tile(UITestFixtureIdentity.seriesID)]
        XCTAssertTrue(waitForFocus(tile, timeout: 10))
        openDetailFromFocusedTile(app)
        XCTAssertTrue(app.buttons[A11yID.TV.Detail.episode(UITestFixtureIdentity.episodeID(season: 1, episode: 1))].waitForExistence(timeout: 10))
        try audit(app)
    }

    func test_libraryGrid() throws {
        let app = launchAtHome()
        _ = openMovies(app)
        try audit(app)
    }

    /// An open dropdown list, and the sort list with its two groups (M5).
    func test_libraryGridOpenList() throws {
        let app = launchAtHome()
        _ = openMovies(app)
        press(.up)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Library.filter("genre")]))
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Library.option("genre", "all")]))
        try audit(app)
        press(.menu)
        let sort = app.buttons[A11yID.TV.Library.sort]
        for _ in 0..<8 where !sort.hasFocus { press(.right) }
        XCTAssertTrue(waitForFocus(sort))
        press(.select)
        XCTAssertTrue(app.otherElements[A11yID.TV.Library.list("sort")].waitForExistence(timeout: 5))
        try audit(app)
    }

    /// A See All grid, pushed from Home.
    func test_seeAllGrid() throws {
        let app = launchAtHome()
        let seeAll = app.buttons[A11yID.TV.Main.seeAll("Recently Added Movies")]
        focusFirstRailTile(app)
        press(.down, times: 2)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        for _ in 0..<20 where !(seeAll.exists && seeAll.hasFocus) { press(.right) }
        XCTAssertTrue(waitForFocus(seeAll))
        press(.select)
        XCTAssertTrue(waitForFocus(firstLibraryTile(app)))
        try audit(app)
    }

    /// A person's page (#18), from Mara's cast tile, and her photo full screen.
    func test_personPage() throws {
        let app = openMarasPage()
        try audit(app)
    }

    func test_personPortrait() throws {
        let app = openMarasPage()
        press(.left)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Person.portrait]))
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Person.fullPortrait].waitForExistence(timeout: 5))
        try audit(app)
    }

    private func openMarasPage() -> XCUIApplication {
        let app = launchAtHome()
        app.open(URL(string: "dionysus://item/\(UITestFixtureIdentity.movieID(1))?section=cast")!)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.cast("\(UITestFixtureIdentity.personWithBioID)-0")], timeout: 10))
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Person.header], timeout: 10))
        return app
    }

    /// Full Details, laid over a movie's page.
    func test_fullDetails() throws {
        let app = launchAtHomeTile()
        openDetailFromFocusedTile(app)
        let details = app.buttons[A11yID.TV.Detail.details]
        for _ in 0..<5 where !details.hasFocus { press(.down) }
        XCTAssertTrue(waitForFocus(details))
        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Detail.fullDetailsTitle].waitForExistence(timeout: 5))
        try audit(app)
    }

    /// Full Details for a title with two versions (#289): its version tabs.
    func test_fullDetails_withVersions() throws {
        let app = launchAtHome(scenario: "multipleVersions")
        app.open(URL(string: "dionysus://item/\(UITestFixtureIdentity.primaryMovieID)?section=details")!)
        let details = app.buttons[A11yID.TV.Detail.details]
        XCTAssertTrue(waitForFocus(details, timeout: 10))
        press(.select)
        let tab = app.buttons[A11yID.TV.Detail.versionTab("\(UITestFixtureIdentity.primaryMovieID)-4k")]
        XCTAssertTrue(waitForFocus(tab))
        try audit(app)
    }

    /// The version question (#289), asked by Play on an unwatched title with
    /// two versions.
    func test_versionPicker() throws {
        let app = launchAtHome(scenario: "multipleVersions")
        app.open(URL(string: "dionysus://item/\(UITestFixtureIdentity.primaryMovieID)")!)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.play], timeout: 10))
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.versionOption("\(UITestFixtureIdentity.primaryMovieID)-4k")], timeout: 10))
        try audit(app)
    }

    func test_boxSet() throws {
        let app = launchAtHome()
        openLibraryTile(UITestFixtureIdentity.boxSetID, inLibrary: UITestFixtureIdentity.boxSetsLibraryID, app)
        let member = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tv.detail.member.")).firstMatch
        XCTAssertTrue(waitForFocus(member, timeout: 10))
        try audit(app)
    }

    func test_playlist() throws {
        let app = launchAtHome()
        openLibraryTile(UITestFixtureIdentity.playlistID, inLibrary: UITestFixtureIdentity.playlistsLibraryID, app)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.play], timeout: 10))
        try audit(app)
    }

    func test_search() throws {
        let app = launchAtHome()
        openRailFromHome(app)
        press(.down)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Sidebar.search]))
        press(.select)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Quiet")
        XCTAssertTrue(app.buttons[A11yID.TV.Search.result(UITestFixtureIdentity.primaryMovieID)].waitForExistence(timeout: 10))
        try audit(app)
    }

    /// No results, and Recent Searches with Clear beside its heading (M5).
    func test_searchNoResults() throws {
        let app = launchAtHome()
        openSearch(app).typeText("zzzzzz")
        XCTAssertTrue(app.staticTexts[A11yID.TV.Search.noResults].waitForExistence(timeout: 10))
        try audit(app)
    }

    func test_searchRecentSearches() throws {
        let app = launchAtHome()
        let field = openSearch(app)
        field.typeText("Quiet")
        let result = app.buttons[A11yID.TV.Search.result(UITestFixtureIdentity.primaryMovieID)]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        for _ in 0..<5 where !result.hasFocus { press(.down) }
        XCTAssertTrue(waitForFocus(result))
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.play]))
        press(.menu)
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        press(.up, times: 3)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        XCTAssertTrue(app.buttons[A11yID.TV.Search.clearRecent].waitForExistence(timeout: 10))
        try audit(app)
    }

    private func openSearch(_ app: XCUIApplication) -> XCUIElement {
        openRailFromHome(app)
        press(.down)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Sidebar.search]))
        press(.select)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        return field
    }

    func test_profile() throws {
        let app = openProfile()
        try audit(app)
    }

    func test_profileAdvanced() throws {
        let app = openProfile()
        pressDown(until: app.buttons[A11yID.TV.Profile.advanced], presses: 16)
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Profile.streamingMode]))
        try audit(app)
    }

    /// Night Mode's cover with the schedule on, so the time rows are
    /// audited too.
    func test_profileNightMode() throws {
        let app = openProfile()
        pressDown(until: app.buttons[A11yID.TV.Profile.nightMode], presses: 16)
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Profile.nightToggle]))
        pressDown(until: app.buttons[A11yID.TV.Profile.nightSchedule], presses: 8)
        press(.select)
        XCTAssertTrue(app.buttons[A11yID.TV.Profile.nightTimeControl("turnOn", "increase")].waitForExistence(timeout: 5))
        try audit(app)
    }

    func test_profileSettingsPicker() throws {
        let app = openProfile()
        pressDown(until: app.buttons[A11yID.TV.Profile.nextUpCountdown], presses: 16)
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Profile.option("30")]))
        try audit(app)
    }

    func test_profileAudioOffset() throws {
        let app = openProfile()
        pressDown(until: app.buttons[A11yID.TV.Profile.audioOffset], presses: 16)
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Profile.audioOffsetIncrease]))
        try audit(app)
    }

    /// The Spatial Audio rows with both on, then a layout page.
    func test_profileSpatialAudio() throws {
        let app = openProfile()
        for id in [A11yID.TV.Profile.spatialAtmos, A11yID.TV.Profile.spatialDTSX] {
            pressDown(until: app.buttons[id], presses: 18)
            press(.select)
        }
        let layoutRow = app.buttons[A11yID.TV.Profile.spatialDTSXLayout]
        XCTAssertTrue(layoutRow.waitForExistence(timeout: 5))
        try audit(app)
        pressDown(until: layoutRow, presses: 4)
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Profile.option("7.1.4")]))
        try audit(app)
    }

    func test_profileSpatialAudioAbout() throws {
        let app = openProfile()
        pressDown(until: app.buttons[A11yID.TV.Profile.spatialAudioAbout], presses: 18)
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Profile.textPage].waitForExistence(timeout: 5))
        try audit(app)
    }

    func test_profileQuickConnectApproval() throws {
        let app = openProfile()
        pressDown(until: app.buttons[A11yID.TV.Profile.approveQuickConnect])
        press(.select)
        XCTAssertTrue(app.textFields[A11yID.TV.Profile.quickConnectCode].waitForExistence(timeout: 5))
        try audit(app)
    }

    /// Sign Out's question, Cancel focused (M5).
    func test_profileConfirmation() throws {
        let app = openProfile()
        pressDown(until: app.buttons[A11yID.TV.Profile.signOut])
        press(.select)
        XCTAssertTrue(app.buttons[A11yID.TV.Profile.signOutConfirm].waitForExistence(timeout: 5))
        try audit(app)
    }

    func test_profileTextPage() throws {
        let app = openProfile()
        pressDown(until: app.buttons[A11yID.TV.Profile.privacyPolicy], presses: 16)
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Profile.textPage].waitForExistence(timeout: 5))
        try audit(app)
    }

    private func openProfile() -> XCUIApplication {
        let app = launchAtHome()
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Main.heroPlay], timeout: 10))
        openRailFromHome(app)
        press(.up)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Sidebar.profile]))
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Profile.switchUser]))
        return app
    }

    func test_playerTransport() throws {
        let app = openPlayer(extraArguments: ["-UITestDisableControlAutoHide", "YES"])
        try audit(app)
    }

    func test_playerAccessibleTransport() throws {
        let app = openPlayer(extraArguments: ["-UITestAccessibleTransport", "YES"])
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Player.control("playPause")]))
        try audit(app)
    }

    func test_playerAccessibleTransportPanel() throws {
        let app = openPlayer(extraArguments: ["-UITestAccessibleTransport", "YES"])
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Player.control("playPause")]))
        XCTAssertTrue(moveFocus(to: app.buttons[A11yID.TV.Player.control("info")], pressing: .right, limit: 6))
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Player.panel].waitForExistence(timeout: 5))
        try audit(app)
    }

    func test_playerPanel() throws {
        let app = openPlayer(extraArguments: ["-UITestDisableControlAutoHide", "YES"])
        press(.down)
        XCTAssertTrue(waitForPlayerFocus(app, "tab.info"))
        try audit(app)
    }

    func test_playerAudioPanel() throws {
        let app = openPlayer(extraArguments: ["-UITestDisableControlAutoHide", "YES"])
        press(.up)
        press(.right)
        XCTAssertTrue(waitForPlayerFocus(app, "icon.audio"))
        press(.select)
        XCTAssertTrue(waitForPlayerFocus(app, "content.audio.0"))
        press(.right)
        XCTAssertTrue(waitForPlayerFocus(app, "content.audio.3"))
        try audit(app)
    }

    /// The Episodes tab (#33): season tabs and the rail, the playing tile focused.
    func test_playerEpisodesPanel() throws {
        let app = openEpisodeOne(scenario: "standard", extraArguments: ["-UITestDisableControlAutoHide", "YES"])
        press(.down)
        XCTAssertTrue(waitForPlayerFocus(app, "tab.info"))
        press(.right, times: 4)
        XCTAssertTrue(waitForPlayerFocus(app, "tab.episodes"))
        press(.down)
        XCTAssertTrue(waitForPlayerFocus(app, "content.episodes.2"))
        try audit(app)
    }

    /// The Night tab, with Night Mode on so the moon by the time is audited
    /// too.
    func test_playerNightPanel() throws {
        let app = openPlayer(extraArguments: ["-UITestDisableControlAutoHide", "YES"])
        press(.down)
        XCTAssertTrue(waitForPlayerFocus(app, "tab.info"))
        press(.right, times: 4)
        XCTAssertTrue(waitForPlayerFocus(app, "tab.night"))
        press(.down)
        XCTAssertTrue(waitForPlayerFocus(app, "content.night.0"))
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Player.nightIndicator].waitForExistence(timeout: 3))
        // Onto Volume Limit's −, so a level's controls are audited focused.
        press(.down, times: 2)
        XCTAssertTrue(waitForPlayerFocus(app, "content.night.3"))
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Player.nightControl("volume", "max")].exists)
        try audit(app)
    }

    func test_playerNextUp() throws {
        let app = launch(scenario: "earlyCredits", seedSession: true)
        waitForHomeThenFirstTile(app)
        press(.right)
        openDetailFromFocusedTile(app)
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Player.nextUpCard].waitForExistence(timeout: 10))
        try audit(app)
    }

    func test_playerStats() throws {
        let app = openPlayer(extraArguments: ["-UITestDisableControlAutoHide", "YES", "-showPlaybackStatsButtonEnabled", "YES"])
        press(.up)
        press(.right, times: 3)
        XCTAssertTrue(waitForPlayerFocus(app, "icon.stats"))
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Player.statsValue("Codec")].waitForExistence(timeout: 3))
        try audit(app)
    }

    // MARK: Onboarding (M5)

    /// The splash, held by a slow sign-in until its spinner shows.
    func test_splash() throws {
        let app = launch(scenario: "slowSignIn", seedSession: true)
        XCTAssertTrue(app.descendants(matching: .any)[A11yID.TV.Onboarding.splashSpinner].waitForExistence(timeout: 6))
        try audit(app)
    }

    func test_welcome() throws {
        let app = launch(skipsWelcome: false)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Onboarding.getStarted], timeout: 10))
        try audit(app)
    }

    func test_findYourServer() throws {
        let app = launch()
        XCTAssertTrue(app.buttons[A11yID.TV.Onboarding.rescan].waitForExistence(timeout: 10))
        try audit(app)
    }

    func test_findYourServer_addressEntry() throws {
        let app = launch()
        let enter = app.buttons[A11yID.TV.Onboarding.enterAddress]
        XCTAssertTrue(enter.waitForExistence(timeout: 10))
        for _ in 0..<4 where !enter.hasFocus { press(.down) }
        XCTAssertTrue(waitForFocus(enter))
        press(.select)
        XCTAssertTrue(waitForFocus(app.textFields[A11yID.TV.Onboarding.addressField]))
        try audit(app)
    }

    /// The HTTP fallback's port page (#429), with 8096 silent.
    func test_findYourServer_httpPort() throws {
        let app = launch(scenario: "customHTTPPort")
        chooseUnencryptedHTTP(app)
        XCTAssertTrue(waitForFocus(app.textFields[A11yID.TV.Onboarding.httpPortField], timeout: 10))
        try audit(app)
    }

    /// The HTTP fallback's question (#429), Cancel focused.
    func test_findYourServer_insecureFallbackConfirmation() throws {
        let app = launch()
        chooseUnencryptedHTTP(app)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.confirmationCancel], timeout: 10))
        try audit(app)
    }

    /// The certificate trust offer's page (#466), Cancel focused.
    func test_findYourServer_certificateTrust() throws {
        let app = launch(scenario: "selfSignedCertificate")
        openCertificateTrustOffer(app)
        try audit(app)
    }

    /// The changed-certificate warning (#466), both certificates, on Not Now.
    func test_certificateWarning_changed() throws {
        let app = launch(scenario: "changedCertificate", seedSession: true)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.CertificateWarning.notNow], timeout: 10))
        try audit(app)
    }

    /// The warning's `untrusted` kind: the setup offer's details.
    func test_certificateWarning_untrusted() throws {
        let app = launch(scenario: "untrustedCertificate", seedSession: true)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.CertificateWarning.notNow], timeout: 10))
        try audit(app)
    }

    /// The question "Trust New Certificate" asks, Cancel focused.
    func test_certificateWarning_trustConfirmation() throws {
        let app = launch(scenario: "changedCertificate", seedSession: true)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.CertificateWarning.notNow], timeout: 10))
        press(.up, times: 2)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.CertificateWarning.trust]))
        press(.select)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.confirmationCancel], timeout: 10))
        try audit(app)
    }

    func test_whosWatching() throws {
        let app = launch()
        connectToDiscoveredServer(app)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Onboarding.user(UITestFixtureIdentity.userID)], timeout: 10))
        try audit(app)
    }

    func test_quickConnect() throws {
        let app = launch(scenario: "quickConnectPending")
        connectToDiscoveredServer(app)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Onboarding.user(UITestFixtureIdentity.userID)], timeout: 10))
        press(.select)
        XCTAssertTrue(app.staticTexts[A11yID.TV.Onboarding.quickConnectCode].waitForExistence(timeout: 10))
        try audit(app)
    }

    func test_passwordSignIn() throws {
        let app = launch(scenario: "quickConnectDisabled")
        connectToDiscoveredServer(app)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Onboarding.user(UITestFixtureIdentity.userID)], timeout: 10))
        press(.select)
        XCTAssertTrue(waitForFocus(app.secureTextFields[A11yID.TV.Onboarding.passwordField]))
        try audit(app)
    }

    private func audit(_ app: XCUIApplication) throws {
        try app.performAccessibilityAudit(for: Self.auditedTypes) { Self.isKnownAcceptable($0) }
    }

    /// iOS's set (`DionysusPlayerUITests/Journeys/AccessibilityAuditTests`):
    /// the structural checks only, not contrast, Dynamic Type or clipping,
    /// which are design-level and documented there and in TESTING.md.
    static let auditedTypes: XCUIAccessibilityAuditType = [
        .elementDetection,
        .hitRegion,
        .sufficientElementDescription,
        .trait
    ]

    /// `true` to ignore an issue.
    static func isKnownAcceptable(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard let element = issue.element else { return false }

        // Any key on the system keyboard (Search's, the Quick Connect code's):
        // OS chrome, and only the system keyboard produces `.key` elements.
        if element.elementType == .key {
            return true
        }

        // Non-interactive text (captions, metadata, footers). The hit-region
        // minimum is for things a user has to reach; on tvOS nothing is
        // pointed at, and text isn't focusable. Scoped to static text so a
        // real control this small still fails.
        if element.elementType == .staticText || element.elementType == .other {
            return issue.auditType == .hitRegion
        }

        // The player's test-only focus marker (`A11yID.TV.Player.focus`):
        // its label is a fixed id, not prose, and it exists only under the
        // harness.
        if element.identifier == A11yID.TV.Player.focus {
            return true
        }

        return false
    }
}
