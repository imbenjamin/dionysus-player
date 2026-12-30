import XCTest

/// `performAccessibilityAudit()` on every screen the app can reach.
///
/// Different in kind from the journey tests: those assert that a specific
/// thing happens, these assert that *nothing is wrong* with whatever is on
/// screen — contrast, hit-region size, clipped text at large Dynamic Type,
/// elements with no label, and traits that contradict what the element
/// actually is. XCTest supplies the checks; all this file has to do is get
/// each screen on screen and ask.
///
/// That makes them the cheapest coverage in the suite (roughly ten lines
/// per screen) and the only tests here that can fail for a reason nobody
/// thought to write an assertion about. It also makes them worth reading
/// carefully when they *do* fail: an audit failure is a real finding about
/// the UI, not a broken test.
///
/// This app has had a systematic VoiceOver pass already, so these are a
/// regression net over that work rather than a first sweep.
///
/// **On suppressions.** `auditIssueHandler` returning `true` means "ignore
/// this issue". Every suppression below names the specific element and the
/// reason, and is scoped as narrowly as the API allows — never a blanket
/// `return true`. If a suppression starts hiding more than the case it was
/// written for, that is a bug in the suppression.
final class AccessibilityAuditTests: UITestCase {
    // MARK: - Auth

    func testWelcomeHasNoAccessibilityIssues() throws {
        launch(signedIn: false, skipsWelcome: false)
        WelcomeScreen(app: app).awaitLoaded()

        try auditCurrentScreen()
    }

    /// With the arrival scan's results listed.
    func testServerSetupScanResultsHaveNoAccessibilityIssues() throws {
        launch(signedIn: false)
        ServerSetupScreen(app: app).scanForStubServer()

        try auditCurrentScreen()
    }

    /// A server listed while the scan still runs, under "Still searching…".
    func testServerSetupMidScanHasNoAccessibilityIssues() throws {
        launch(scenario: "slowScan", signedIn: false)
        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.scanForStubServer()
        serverSetup.scanningIndicator.awaitExistence("the still-searching indicator")

        try auditCurrentScreen()
    }

    func testServerAddressSheetHasNoAccessibilityIssues() throws {
        launch(signedIn: false)
        ServerSetupScreen(app: app).openAddressSheet()

        try auditCurrentScreen()
    }

    /// The HTTP-port prompt a discovered HTTPS server with an unverifiable
    /// certificate raises when its default HTTP port is silent.
    func testServerSetupHTTPPortPromptHasNoAccessibilityIssues() throws {
        launch(scenario: "customHTTPPort", signedIn: false)
        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.chooseUnencryptedHTTP()
        serverSetup.httpPortField.awaitExistence("the HTTP port field")

        try auditCurrentScreen(underModal: true)
    }

    /// The confirmation before connecting to that server unencrypted.
    func testServerSetupInsecureFallbackPromptHasNoAccessibilityIssues() throws {
        launch(signedIn: false)
        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.chooseUnencryptedHTTP()
        serverSetup.insecureFallbackConfirmButton.awaitExistence("the connect-over-HTTP button")

        try auditCurrentScreen(underModal: true)
    }

    /// The certificate trust offer (#466), for a self-signed certificate.
    func testServerSetupCertificateTrustSheetHasNoAccessibilityIssues() throws {
        launch(scenario: "selfSignedCertificate", signedIn: false)
        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.openCertificateTrustOffer()
        serverSetup.certificateTrustFingerprint.awaitExistence("the fingerprint row")

        try auditCurrentScreen(underModal: true)
    }

    /// The changed-certificate warning (#466), both fingerprints showing.
    func testChangedCertificateWarningHasNoAccessibilityIssues() throws {
        launch(scenario: "changedCertificate")
        let warning = CertificateWarningScreen(app: app)
        warning.awaitShown()
        warning.previousFingerprint.awaitExistence("the trusted certificate's fingerprint")

        try auditCurrentScreen(underModal: true)
    }

    /// The warning's `untrusted` kind: the setup offer's details.
    func testUntrustedCertificateWarningHasNoAccessibilityIssues() throws {
        launch(scenario: "untrustedCertificate")
        let warning = CertificateWarningScreen(app: app)
        warning.awaitShown()
        warning.newFingerprint.awaitExistence("the certificate's fingerprint")

        try auditCurrentScreen(underModal: true)
    }

    /// The user grid, with the server's disclaimer under it.
    func testLoginHasNoAccessibilityIssues() throws {
        launch(signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)
        let login = LoginScreen(app: app)
        login.awaitLoaded()
        login.disclaimer.awaitExistence("the server's disclaimer")

        try auditCurrentScreen()
    }

    /// A user with a password chosen: the password step under the grid.
    func testLoginPasswordStepHasNoAccessibilityIssues() throws {
        launch(signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)
        let login = LoginScreen(app: app)
        login.awaitLoaded()
        login.fixtureUserTile.tap()
        login.passwordField.awaitExistence("the password field")

        // On iPad the password step is a popover over the user grid.
        try auditCurrentScreen(underModal: true)
    }

    func testOtherUserSheetHasNoAccessibilityIssues() throws {
        launch(signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)
        LoginScreen(app: app).openOtherUser()

        try auditCurrentScreen()
    }

    /// The form a server with every user hidden gets instead of the grid.
    func testLoginFormHasNoAccessibilityIssues() throws {
        launch(scenario: "hiddenUsers", signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)
        LoginScreen(app: app).usernameField.awaitExistence("the username field")

        try auditCurrentScreen()
    }

    /// Held on its code by `.quickConnectPending`, which never approves it.
    /// A sheet, which on a closed iPhone Duo stops short of the top and
    /// leaves the sign-in screen showing behind it.
    func testQuickConnectHasNoAccessibilityIssues() throws {
        launch(scenario: "quickConnectPending", signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)
        LoginScreen(app: app).openQuickConnect()
        QuickConnectScreen(app: app).awaitCode(UITestFixtureIdentity.quickConnectCode(1))

        try auditCurrentScreen(underModal: true)
    }

    // MARK: - Browse

    func testHomeHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()

        try auditCurrentScreen()
    }

    func testCollectionGridHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.moviesLibraryID)
        CollectionScreen(app: app).awaitLoaded(UITestFixtureIdentity.partWatchedMovieID)

        try auditCurrentScreen()
    }

    func testMovieDetailHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        AssetDetailScreen(app: app).awaitLoaded()

        try auditCurrentScreen()
    }

    /// A page with a trailer card (#34), scrolled to it, and YouTube's
    /// question.
    func testTrailerCardHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        XCUIDevice.shared.system.open(URL(string: "dionysus://item/\(UITestFixtureIdentity.youTubeTrailerMovieID)")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.buttons["Open"].waitForExistence(timeout: 2) { springboard.buttons["Open"].tap() }
        let detail = AssetDetailScreen(app: app)
        detail.tapTrailer()
        detail.trailerCancelButton.awaitExistence("YouTube's question")
        try auditCurrentScreen(underModal: true)
        detail.trailerCancelButton.tap()
        try auditCurrentScreen()
    }

    /// The movie page's Cast & Crew and Details tabs, which the audit above
    /// (on About) never sees (TQ-19).
    func testMovieCastTabHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        let detail = AssetDetailScreen(app: app)
        detail.openTab("cast")
        detail.castMembers.firstMatch.awaitExistence("a Cast & Crew card")

        try auditCurrentScreen()
    }

    /// The person page (#18), reached from a cast card, and its portrait
    /// full-screen.
    func testPersonPageHasNoAccessibilityIssues() throws {
        try openMarasPage()
        try auditCurrentScreen()
    }

    func testPersonPortraitFullScreenHasNoAccessibilityIssues() throws {
        try openMarasPage()
        if AssetDetailScreen(app: app).isBookSpread {
            throw XCTSkip("A book spread fills its leading page with the portrait, which isn't a button.")
        }
        app.buttons[A11yID.Person.portrait].tap()
        app.buttons[A11yID.Person.fullPortraitClose].awaitExistence("the full-screen portrait's Close")
        try auditCurrentScreen()
    }

    private func openMarasPage() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        AssetDetailScreen(app: app).openTab("cast")
        app.buttons[A11yID.AssetDetail.castMember("\(UITestFixtureIdentity.personWithBioID)-0")]
            .awaitExistence("Mara Ellis's cast card").tap()
        app.descendants(matching: .any)[A11yID.Person.moviesRail].awaitExistence("her Movies rail")
    }

    func testMovieDetailsTabHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        let detail = AssetDetailScreen(app: app)
        detail.openTab("details")
        detail.detailsContainer.awaitExistence("the Details tab's container")

        try auditCurrentScreen()
    }

    /// The show layout is structurally different from the movie one — a
    /// season picker and an episode list rather than a single action row —
    /// so it is audited separately rather than treated as the same screen.
    func testShowDetailHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.seriesID)
        AssetDetailScreen(app: app).awaitLoaded()

        try auditCurrentScreen()
    }

    /// A box set's page: no Play, and a grid of its titles in place of a
    /// season picker or a playlist's rows (TQ-23).
    func testBoxSetDetailHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openLibrary(UITestFixtureIdentity.boxSetsLibraryID)
        let collection = CollectionScreen(app: app)
        collection.awaitLoaded(UITestFixtureIdentity.boxSetID)
        collection.card(UITestFixtureIdentity.boxSetID).tap()
        AssetDetailScreen(app: app).favoriteButton.awaitExistence("the box set's favourite button")

        try auditCurrentScreen()
    }

    /// A playlist's page, with its rows (TQ-23).
    func testPlaylistDetailHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openLibrary(UITestFixtureIdentity.playlistsLibraryID)
        let collection = CollectionScreen(app: app)
        collection.awaitLoaded(UITestFixtureIdentity.playlistID)
        collection.card(UITestFixtureIdentity.playlistID).tap()
        let detail = AssetDetailScreen(app: app)
        detail.awaitLoaded()
        detail.playlistRow("playlist-entry-1").awaitExistence("the playlist's first row")

        try auditCurrentScreen()
    }

    /// The "Add to Playlist" picker, audited as its own screen because it is
    /// one — a presented sheet with its own navigation stack, toolbar and
    /// list, none of which the detail-page audits above can see.
    func testAddToPlaylistPickerHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)

        let detail = AssetDetailScreen(app: app)
        detail.awaitLoaded()
        detail.openAddToPlaylist()
        AddToPlaylistScreen(app: app).awaitLoaded()

        // On iPad the picker is a form sheet over the detail page.
        try auditCurrentScreen(underModal: true)
    }

    /// The pushed "New Playlist" form, likewise: a text field, a toggle and
    /// a toolbar action that exist on no other screen.
    func testNewPlaylistFormHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)

        let detail = AssetDetailScreen(app: app)
        detail.awaitLoaded()
        detail.openAddToPlaylist()

        let picker = AddToPlaylistScreen(app: app)
        picker.awaitLoaded()
        picker.newPlaylistButton.tap()
        picker.nameField.awaitExistence("the playlist name field")

        // On iPad the picker is a form sheet over the detail page.
        try auditCurrentScreen(underModal: true)
    }

    /// The sheet a held Download opens. A `.medium` sheet leaves the detail
    /// page dimmed above it, hence `underModal`.
    func testAdvancedDownloadOptionsHaveNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        let detail = AssetDetailScreen(app: app)
        detail.awaitLoaded()
        detail.openAdvancedDownloadOptions().estimatedSize.awaitExistence("the Estimated Size")

        try auditCurrentScreen(underModal: true)
    }

    /// A season download's per-episode version sheet (#289): `multipleVersions`'
    /// Season 2 has episodes whose versions differ. Like the options sheet,
    /// it leaves the page dimmed above it.
    func testBulkVersionChoiceSheetHasNoAccessibilityIssues() throws {
        launch(scenario: "multipleVersions")
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.showsLibraryID)
        let collection = CollectionScreen(app: app)
        collection.awaitLoaded(UITestFixtureIdentity.seriesID)
        collection.card(UITestFixtureIdentity.seriesID).tap()
        let detail = AssetDetailScreen(app: app)
        detail.awaitLoaded()
        detail.selectSeason("season-2")
        detail.seasonDownloadButton.awaitExistence("the season's download button").tap()
        detail.bulkRowPicker(UITestFixtureIdentity.episodeID(season: 2, episode: 2))
            .awaitExistence("the per-episode version sheet")

        try auditCurrentScreen(underModal: true)
    }

    func testSearchHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).search.tap()

        let search = SearchScreen(app: app)
        search.search(for: "Quiet")
        search.result(UITestFixtureIdentity.primaryMovieID)
            .awaitExistence("a search result to audit against")

        // Submit, so the software keyboard goes away before the audit runs.
        // Not cosmetic: on iPhone the keyboard is on screen at this point
        // and its predictive-text bar is part of the audited tree, which
        // reports `TUIPredictionViewCell` as "missing useful accessibility
        // information" — UIKit's own chrome, in a process this app does not
        // own and cannot annotate. Measured live: iPhone failed here while
        // iPad, whose keyboard had already dismissed, passed. Dismissing it
        // is better than suppressing the element, because it leaves the
        // audit looking at the app's own results screen — the thing the
        // test is actually about.
        app.typeText("\n")
        app.keyboards.firstMatch.awaitDisappearance("the software keyboard")

        try auditCurrentScreen()
    }

    // MARK: - Player

    /// Audited with the controls pinned on screen
    /// (`-UITestDisableControlAutoHide`), which is the state that actually
    /// has something to check — the bare video surface underneath has no
    /// controls at all, and under the fake engine no surface either.
    func testPlayerControlsHaveNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        AssetDetailScreen(app: app).play()

        let player = PlayerScreen(app: app)
        player.awaitControls()

        try auditCurrentScreen()
    }

    /// A download's Up Next card (#274): Cancel and Delete & Play Next.
    func testOfflineNextUpCardHasNoAccessibilityIssues() throws {
        launch(scenario: "earlyCredits")
        downloadSeasons(["season-1"])
        let downloads = relaunchOffline()
        downloads.showRow(seriesID: UITestFixtureIdentity.seriesID).awaitExistence("the show's row, offline").tap()
        downloads.episodeRow(itemID: UITestFixtureIdentity.episodeID(season: 1, episode: 1))
            .awaitExistence("S1:E1 on the show's page").tap()
        app.buttons[A11yID.Downloads.playButton].awaitExistence("S1:E1's Play").tap()

        let player = PlayerScreen(app: app)
        player.awaitControls()
        player.nextUpCard.awaitExistence("the Up Next card, in the credits", timeout: 30)

        try auditCurrentScreen()
    }

    func testAudioOffsetPageHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        AssetDetailScreen(app: app).play()

        let player = PlayerScreen(app: app)
        player.awaitControls()
        player.tracksButton.tap()
        player.trackNavigationRow("audio").tap()
        player.trackNavigationRow("audioOffset").tap()
        player.audioOffsetValue.awaitExistence("the Audio Offset page")

        try auditCurrentScreen()
    }

    /// The track picker's first page: a row each for Audio and Subtitles
    /// (TQ-23).
    func testTrackPickerHasNoAccessibilityIssues() throws {
        let player = openPlayer()
        player.tracksButton.tap()
        player.trackNavigationRow("subtitle").awaitExistence("the Subtitles row")

        try auditCurrentScreen()
    }

    /// The Audio page: a row per track and the Audio Offset row. The
    /// Subtitles page is the same view, with an Off row in place of the
    /// offset's (TQ-23).
    func testAudioTrackPageHasNoAccessibilityIssues() throws {
        let player = openPlayer()
        player.tracksButton.tap()
        player.trackNavigationRow("audio").tap()
        player.trackOption("audio", 1).awaitExistence("the second audio track")

        try auditCurrentScreen()
    }

    /// The fixture movie has four chapters (TQ-23).
    func testChapterPickerHasNoAccessibilityIssues() throws {
        let player = openPlayer()
        player.chaptersButton.tap()
        player.chapterOption(1).awaitExistence("the second chapter")

        try auditCurrentScreen()
    }

    /// The episode list (#33), with its season tabs and the playing row.
    func testEpisodeListHasNoAccessibilityIssues() throws {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.episodeID(season: 1, episode: 1))
        AssetDetailScreen(app: app).play()
        let player = PlayerScreen(app: app)
        player.awaitControls()
        player.episodesButton.tap()
        player.episodeRow(UITestFixtureIdentity.episodeID(season: 1, episode: 2)).awaitExistence("S1:E2's row")

        try auditCurrentScreen()
    }

    /// Stats for Nerds on its first page (TQ-23).
    func testPlaybackStatsHaveNoAccessibilityIssues() throws {
        let player = openPlayer()
        player.statsButton.tap()
        player.statsPageIndicator.awaitExistence("the stats panel's page counter")

        try auditCurrentScreen()
    }

    /// The Night panel, with Night Mode on so the moon's badge and the
    /// levels at full strength are audited, and Brightness at 0% so its
    /// dimmed − and 0% are too.
    func testNightPanelHasNoAccessibilityIssues() throws {
        let player = openPlayer()
        player.nightButton.tap()
        player.nightToggle.awaitExistence("the Night panel")
        player.nightToggle.switches.firstMatch.tap()
        player.nightControl("brightness", "min").tap()
        XCTAssertFalse(player.nightControl("brightness", "min").isEnabled)

        try auditCurrentScreen()
    }

    // MARK: - Downloads and Profile

    /// A movie and a show, so both kinds of row are audited (TQ-23).
    func testDownloadsListHasNoAccessibilityIssues() throws {
        launch()
        download(UITestFixtureIdentity.primaryMovieID)
        launch(resetsState: false)
        downloadSeasons(["season-1"])
        TabBar(app: app).downloads.tap()
        let downloads = DownloadsScreen(app: app)
        downloads.standaloneRow(itemID: UITestFixtureIdentity.primaryMovieID).awaitExistence("the movie's row")
        downloads.showRow(seriesID: UITestFixtureIdentity.seriesID).awaitExistence("the show's row")

        try auditCurrentScreen()
    }

    /// A downloaded movie's page, offline, where it's used (TQ-23). An
    /// episode's downloaded page is the same view.
    func testDownloadedMoviePageHasNoAccessibilityIssues() throws {
        launch()
        download(UITestFixtureIdentity.primaryMovieID)
        relaunchOffline().standaloneRow(itemID: UITestFixtureIdentity.primaryMovieID)
            .awaitExistence("the movie's row, offline").tap()
        app.buttons[A11yID.Downloads.playButton].awaitExistence("the downloaded page's Play")

        try auditCurrentScreen()
    }

    /// A downloaded show's page with two seasons, then a season's page,
    /// offline (TQ-23). One test for both: downloading two seasons is the
    /// slow part, and each page is reached only through the other.
    func testDownloadedShowAndSeasonPagesHaveNoAccessibilityIssues() throws {
        launch()
        downloadSeasons(["season-1", "season-2"])
        let downloads = relaunchOffline()
        downloads.showRow(seriesID: UITestFixtureIdentity.seriesID)
            .awaitExistence("the show's row, offline").tap()
        let season = downloads.seasonRow(seasonID: "season-2")
        season.awaitExistence("Season 2 on the show's page")

        try auditCurrentScreen()

        season.tap()
        downloads.episodeRow(itemID: UITestFixtureIdentity.episodeID(season: 2, episode: 1))
            .awaitExistence("Season 2's first episode on the season's page")

        try auditCurrentScreen()
    }

    func testDownloadsEmptyStateHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).downloads.tap()
        DownloadsScreen(app: app).emptyState.awaitExistence("the Downloads empty state")

        try auditCurrentScreen()
    }

    func testProfileHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        ProfileScreen(app: app).awaitLoaded()

        // Audited scrolled to the end: at the top, whichever paragraph
        // straddles the glass tab bar's edge is read through the blur as
        // "Potentially inaccessible text" with no element attached, so the
        // result depended on how many rows sit above it. At the end the
        // list's bottom inset keeps every line clear of the bar.
        // `scrollSettings()`, never `app.swipeUp()`: on the Duo that starts
        // on the fold and scrolls nothing (TQ-18).
        let profile = ProfileScreen(app: app)
        let lastRow = app.descendants(matching: .any)[A11yID.Profile.privacyPolicyLink]
        for _ in 0..<8 {
            let before = lastRow.exists ? lastRow.frame : .zero
            profile.scrollSettings()
            if lastRow.exists, lastRow.frame == before { break }
        }

        // Below iOS 26 there's no Spatial Audio section, so the list is short
        // enough that the Audio Offset stepper is still on screen here.
        try auditCurrentScreen(besideStepper: true)
    }

    /// A sheet on iPhone, which on a closed iPhone Duo stops short of the
    /// top; a pane beside the list on iPad (TQ-23).
    func testAccountDetailsHaveNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        ProfileScreen(app: app).openAccountDetails()
        app.buttons[A11yID.Profile.signOutButton].awaitExistence("the Sign Out row")
        ProfileScreen(app: app).quickConnectRow.awaitExistence("the Quick Connect row")

        try auditCurrentScreen(underModal: true)
    }

    func testDownloadsSettingsHaveNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        ProfileScreen(app: app).openDownloadsSettings()

        try auditCurrentScreen()
    }

    /// With one cell overridden, so its reset button is audited too.
    func testQualityLadderHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        let ladder = ProfileScreen(app: app).openDownloadsSettings().openQualityLadder()
        let resolution = QualityLadderScreen.defaultResolution
        let field = ladder.revealField(resolution, "normal")
        ladder.type("2000", into: field)
        ladder.resetButton(resolution, "normal").awaitExistence("the cell's reset")
        // The iPad's number-pad popover covers text, which the audit flags
        // (TQ-20); this closes it. The iPhone's docked pad has no way to
        // close and stays, with the rows above it audited.
        ladder.dismissNumberPad(from: field)

        try auditCurrentScreen()
    }

    /// Profile's Night Mode page, schedule on with equal times so the times
    /// and the note are audited too. Opened by link: the path there isn't
    /// what this checks.
    func testNightModeSettingsHaveNoAccessibilityIssues() throws {
        launch(extraArguments: [
            "-nightMode.schedule.enabled", "YES",
            "-nightMode.schedule.turnOn", "420",
        ])
        HomeScreen(app: app).awaitLoaded()
        XCUIDevice.shared.system.open(URL(string: "dionysus://profile/playback/night")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.buttons["Open"].waitForExistence(timeout: 2) { springboard.buttons["Open"].tap() }
        app.datePickers[A11yID.Profile.nightTurnOn].awaitExistence("Turn On's picker")

        try auditCurrentScreen()
    }

    func testLicenseHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        ProfileScreen(app: app).openAboutPage(A11yID.Profile.licenseLink)
        app.staticTexts[A11yID.About.appLicense].awaitExistence("the app's licence")

        try auditCurrentScreen()
    }

    func testPrivacyPolicyHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        ProfileScreen(app: app).openAboutPage(A11yID.Profile.privacyPolicyLink)
        app.staticTexts[A11yID.About.privacyPolicyText].awaitExistence("the privacy policy")

        try auditCurrentScreen()
    }

    /// The Spatial Audio section with both toggles on, so its layout pickers
    /// are audited too. iOS 26 and later, where the section shows.
    func testSpatialAudioSettingsHaveNoAccessibilityIssues() throws {
        try skipBelowiOS26ForSpatialAudio()
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        ProfileScreen(app: app).openPlaybackSettings()
        for toggleID in [A11yID.Profile.spatialAtmosToggle, A11yID.Profile.spatialDTSXToggle] {
            let toggle = app.switches[toggleID]
            for _ in 0..<8 where !toggle.isHittable { ProfileScreen(app: app).scrollSettings() }
            toggle.switches.firstMatch.tap()
        }
        // The picker appears below its toggle, which can sit at the foot of a
        // short pane (the Duo in book pose, 669pt tall), where the list hasn't
        // made the new row yet: scroll it into view. The swipe starts on the
        // Atmos row, since a swipe from the window's centre lands on the fold
        // between the split's columns there and scrolls neither.
        let dtsxLayout = app.buttons[A11yID.Profile.spatialDTSXLayout]
        let atmosRow = app.switches[A11yID.Profile.spatialAtmosToggle]
        for _ in 0..<4 where !dtsxLayout.exists && atmosRow.isHittable { atmosRow.swipeUp() }
        dtsxLayout.awaitExistence("the DTS:X layout picker")

        // On iPad the Audio Offset stepper shares the pane.
        try auditCurrentScreen(besideStepper: true)
    }

    func testSpatialAudioHelpHasNoAccessibilityIssues() throws {
        try skipBelowiOS26ForSpatialAudio()
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        ProfileScreen(app: app).openPlaybackSettings()
        let learnMore = app.buttons[A11yID.Profile.spatialAudioLearnMore]
        for _ in 0..<8 where !learnMore.isHittable { ProfileScreen(app: app).scrollSettings() }
        learnMore.tap()
        app.descendants(matching: .any)[A11yID.Profile.spatialAudioHelp].awaitExistence("the About Spatial Audio sheet")

        // On iPad it's a form sheet over the settings pane, whose text and
        // stepper the audit reads through the dimming with no element.
        try auditCurrentScreen(underModal: true)
    }

    func testQuickConnectApprovalHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        let quickConnect = ProfileScreen(app: app).openQuickConnect()

        // The code field takes focus on appear. From iPadOS 27.2 the iPad
        // shows its number pad as a popover anchored to the field, over the
        // instructions above it, and the audit reads the words left showing
        // ("On th… se Quick Connect …ere") as "Potentially inaccessible
        // text" with no element (TQ-20). The keypad isn't this screen's, so
        // it goes before the audit, as Search's keyboard does: a tap outside
        // dismisses the popover, and Authorize is outside it and does
        // nothing with no code entered. On the iPhone the keypad is docked
        // below the content and stays, which never troubled the audit.
        quickConnect.authorizeButton.tap()
        let uncovered = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"),
            object: quickConnect.instructions
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [uncovered], timeout: Self.defaultTimeout), .completed,
            "The instructions should be uncovered once the keypad is dismissed."
        )

        try auditCurrentScreen()
    }

    func testQuickConnectApprovalSuccessHasNoAccessibilityIssues() throws {
        launch()
        HomeScreen(app: app).awaitLoaded()
        TabBar(app: app).profile.tap()
        let quickConnect = ProfileScreen(app: app).openQuickConnect()
        quickConnect.authorize(code: UITestFixtureIdentity.quickConnectApprovableCode)
        quickConnect.successMessage.awaitExistence("the signed-in confirmation")

        try auditCurrentScreen()
    }

    // MARK: - State screens

    /// The offline branch renders `OfflineStateView` in place of the normal
    /// content — a different set of elements, and one a user in a bad spot
    /// is disproportionately likely to be relying on assistive technology
    /// to read.
    func testOfflineStateHasNoAccessibilityIssues() throws {
        launch(scenario: "offline")
        app.descendants(matching: .any)[A11yID.State.offline]
            .awaitExistence("the offline state")

        try auditCurrentScreen()
    }

    func testErrorStateHasNoAccessibilityIssues() throws {
        launch(scenario: "serverError")
        app.descendants(matching: .any)[A11yID.State.error]
            .awaitExistence("the error state")

        try auditCurrentScreen()
    }
}

@MainActor
private extension AccessibilityAuditTests {
    /// The fixture movie playing, its controls pinned on screen.
    func openPlayer() -> PlayerScreen {
        launch()
        let home = HomeScreen(app: app)
        home.awaitLoaded()
        home.openItem(UITestFixtureIdentity.primaryMovieID)
        AssetDetailScreen(app: app).play()
        let player = PlayerScreen(app: app)
        player.awaitControls()
        return player
    }

    /// Runs the full audit against whatever is currently on screen,
    /// suppressing only the documented exceptions below.
    /// `underModal`: something modal is up that leaves the screen behind it
    /// visible but dimmed — a system alert, on iPad a popover or form
    /// sheet, or on a closed iPhone Duo a sheet that stops short of the top,
    /// none of which cover the screen the way the iPhone's full-height
    /// sheet does. The audit still sees that screen's text, but iOS rightly
    /// takes it out of the accessibility tree while the modal is up. That
    /// surfaces as one `.elementDetection` issue ("Potentially inaccessible
    /// text") with no element attached, so only that exact shape is let
    /// through, and only for audits taken under a modal; everything in the
    /// modal itself is still checked.
    ///
    /// The iPad cases went unnoticed for weeks: the nightly job piped
    /// `xcodebuild` into `xcbeautify` without `pipefail`, so the three iPad
    /// audits using this failed every night while the run reported success
    /// (fixed in PR #258).
    ///
    /// `besideStepper`: a system `Stepper` is on screen. On iOS 27 the audit
    /// reads its −/+ control as text with no element (that same issue, the
    /// same shape), with the row's own label and value already exposed:
    /// Profile's Playback pane passed with the Audio Offset stepper hidden,
    /// and failed with it shown even with its label and value replaced by
    /// plain `Text`. Let through only while a stepper is actually on screen.
    func auditCurrentScreen(
        underModal: Bool = false, besideStepper: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        // A query, resolved each time it's read, so it finds a keyboard that
        // came up after the audit started.
        let keyboard = app.keyboards.firstMatch
        let stepper = app.steppers.firstMatch
        try app.performAccessibilityAudit(for: Self.auditedTypes) { issue in
            if underModal, issue.auditType == .elementDetection, issue.element == nil {
                return true
            }
            if besideStepper, issue.auditType == .elementDetection, issue.element == nil, stepper.exists {
                return true
            }
            if Self.isKnownAcceptable(issue, keyboard: keyboard) {
                return true
            }
            Self.record(issue)
            return false
        }
    }

    /// Attaches what the audit knows about an issue that fails the test.
    /// The failure itself carries only the issue's compact description
    /// ("Element has no description") and a screenshot, which on a CI run
    /// says nothing about *which* element it was.
    static func record(_ issue: XCUIAccessibilityAuditIssue) {
        let attachment = XCTAttachment(string: """
            \(issue.compactDescription)
            \(issue.detailedDescription)

            \(issue.element?.debugDescription ?? "No element attached.")
            """)
        attachment.name = "Accessibility audit issue"
        attachment.lifetime = .keepAlways
        XCTContext.runActivity(named: "Unsuppressed audit issue: \(issue.compactDescription)") { activity in
            activity.add(attachment)
        }
    }

    /// The audit types this suite gates on.
    ///
    /// Deliberately **not** `.all`. Measured across all twelve screens,
    /// `.all` reports 154 issues, and they fall into two very different
    /// groups:
    ///
    /// - **Structural problems, which this gates on and the app now passes
    ///   clean**: `.elementDetection`, `.hitRegion`,
    ///   `.sufficientElementDescription` and `.trait`. (`.action` and
    ///   `.parentChild` exist in the header but are macOS-only — they do
    ///   not compile against the iOS SDK.) These are the "this element is
    ///   wrong" checks — an
    ///   unlabeled control, a label that is not human-readable, a trait that
    ///   contradicts what the element does. A regression here is a bug by
    ///   any reading, which is exactly what a gate should catch. Two real
    ///   ones were found and fixed while writing this file (see below).
    ///
    /// - **Design-level debt, excluded and recorded rather than
    ///   suppressed silently**: `.contrast` (36 issues), `.dynamicType`
    ///   (64) and `.textClipped` (45). These are not stray mistakes; they
    ///   are consequences of deliberate, app-wide design choices — the
    ///   secondary caption color used for every "2019 · 1h 35m" subtitle,
    ///   and fixed-size poster/landscape tiles whose one-line captions
    ///   cannot grow with Dynamic Type without reflowing every grid in the
    ///   app. Turning them on today would mean 145 suppressions, which is
    ///   not a gate, it is a rubber stamp. Changing the underlying design
    ///   is a real piece of work with real visual trade-offs and belongs
    ///   in its own change, discussed on its merits — see `TESTING.md`.
    ///
    /// The split is the point: this suite refuses to report green on
    /// something it is not actually checking.
    static let auditedTypes: XCUIAccessibilityAuditType = [
        .elementDetection,
        .hitRegion,
        .sufficientElementDescription,
        .trait
    ]

    /// `true` to ignore an issue.
    ///
    /// Kept as one function rather than per-test handlers so the full set of
    /// suppressions is visible in one place — a suppression that silently
    /// applies to a screen nobody intended it for is the main way an audit
    /// suite rots. Every entry below is scoped to a kind of element, never to
    /// an audit type alone.
    static func isKnownAcceptable(_ issue: XCUIAccessibilityAuditIssue, keyboard: XCUIElement) -> Bool {
        guard let element = issue.element else { return false }

        // UIKit's own clear button inside `.searchable`'s text field, 20.5pt
        // square. Not this app's view, not reachable to resize or pad —
        // `.searchable` renders the field itself. Real for a user, but only
        // Apple can fix it; suppressed by exact element type rather than by
        // audit type so an app-owned control that is genuinely too small
        // still fails.
        if element.elementType == .button, element.label == "Clear text" {
            return true
        }

        // Any key on the system keyboard, which is up whenever a screen
        // autofocuses a text field (Login's username field does). From
        // the iOS 27 runtime the URL keyboard's ".co.uk" key fails
        // `.sufficientElementDescription` ("Label not human-readable") — the
        // audit reads the literal key caption. OS chrome, not reachable from
        // here, and only the system keyboard produces `.key` elements, so an
        // app control can't be caught by this.
        if element.elementType == .key {
            return true
        }

        // The system keyboard's own QuickType predictive-text cell
        // (`TUIPredictionViewCell`), which the audit reaches on the "New
        // Playlist" form's autofocused, still-empty name field. It exists in
        // the accessibility tree — with no label, since there is no
        // suggestion yet to label — independent of the field's own
        // `.autocorrectionDisabled()`; not this app's view, and not
        // reachable to fix from here. Scoped to the issue's own description
        // (the only place the class name shows up — `XCUIElement` doesn't
        // expose it) rather than the element itself, so a real unlabeled
        // element elsewhere still fails.
        //
        // iOS 18 reports the same cell with a generic description ("This
        // element is missing useful accessibility information") and no class
        // name, so there it's recognised by where it sits instead: its path
        // runs through the keyboard's `SystemInputAssistantView`, which only
        // the system keyboard draws. Same scoping idea: an unlabeled element
        // of this app's own never has that ancestor.
        if issue.detailedDescription.contains("TUIPredictionViewCell") {
            return true
        }
        if issue.auditType == .sufficientElementDescription,
           element.debugDescription.contains("identifier: 'SystemInputAssistantView'") {
            return true
        }

        // The same bar on iPad, iOS 26, when it offers AutoFill: the
        // username fields carry `.textContentType(.username)`, so the bar
        // shows a "Passwords" button with an empty cell beside it. That
        // cell fails `.sufficientElementDescription` with the same generic
        // description, and is caught by neither check above. It fails only
        // some nights (first on 2026-10-06, Other User sheet): the bar
        // offers Passwords only once the system's AutoFill has answered,
        // which may come after the audit has run. No element details
        // were recorded, so it's recognised by sitting wholly inside the
        // on-screen keyboard. An unlabeled app element hidden behind the
        // keyboard would pass too, so this is limited to that one audit type
        // and to a keyboard actually on screen.
        if issue.auditType == .sufficientElementDescription,
           keyboard.exists,
           keyboard.frame.contains(element.frame) {
            return true
        }

        // Non-interactive metadata lines on the detail pages ("Genres:
        // Drama", "Studios: Aurora Pictures", "Rated: 6.0 stars"). These are
        // single-line `StaticText` runs about 18pt tall, collapsed to one
        // element by `.accessibilityElement(children: .ignore)` so VoiceOver
        // reads them as a sentence. The hit-region minimum exists for things
        // a user has to *tap*; nothing here is tappable, and padding them to
        // 44pt would put a large dead gap between every metadata row purely
        // to satisfy a check about touch targets. Scoped to static text so a
        // real control this small still fails.
        if element.elementType == .staticText || element.elementType == .other {
            return issue.auditType == .hitRegion
        }

        return false
    }
}
