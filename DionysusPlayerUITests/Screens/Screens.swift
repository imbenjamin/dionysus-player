import XCTest

/// Screen objects: one per screen, each wrapping `XCUIApplication` and
/// exposing what a *journey* does on that screen rather than which queries
/// find its controls.
///
/// The point is that every selector lives in exactly one place. When a view
/// changes, one screen object changes; the tests, which read as sequences of
/// user intent, do not. Selectors are `A11yID` constants — the same file the
/// app applies, compiled into this target (see `project.yml`) — so a renamed
/// identifier is a compile error here rather than a mysterious timeout.
///
/// Note there are no screen-root selectors: SwiftUI's
/// `.accessibilityIdentifier` on a container is not reliably scoped to that
/// container (see `A11yID`'s own note), so each screen proves it is on
/// screen via a control only it has.
@MainActor
protocol Screen {
    var app: XCUIApplication { get }
}

extension Screen {
    /// The real copy of a media tile carrying `identifier`, when more than
    /// one element in the tree carries it.
    ///
    /// Plain `.firstMatch` isn't safe for this: `HeroRailView`'s carousel
    /// keeps off-screen duplicate copies of its slides for its own paging/
    /// loop bookkeeping — measured live at a full screen-width *outside*
    /// either horizontal edge (`(-820, 0, 820, 523.5)` and
    /// `(5740, 0, 820, 523.5)` on an 820pt-wide iPad) — and those can sort
    /// *before* the actual tile in traversal order. Tapping one of those
    /// synthesizes a touch at whatever real screen point its out-of-bounds
    /// frame happens to imply, landing on a completely different,
    /// currently-visible item instead — silently, no error (confirmed live:
    /// tapping the fixture's primary movie this way opened a different
    /// show's detail page). `.isHittable` doesn't catch this either — it
    /// read `true` for the same off-window element.
    ///
    /// The horizontal position is what actually tells the two apart: a
    /// normal tile, even one below the fold that `tap()` has to scroll to
    /// first, still sits within the screen's own width — only the
    /// carousel's padding pages sit outside it. Filtering on that, rather
    /// than vertical position, is what lets a genuinely off-screen-but-real
    /// tile (auto-scrolled to on tap, same as ever) keep working.
    func onScreenMatch(identifier: String, in app: XCUIApplication) -> XCUIElement {
        let matches = app.descendants(matching: .any).matching(identifier: identifier)
        let screenWidth = app.frame.width
        for index in 0..<matches.count {
            let candidate = matches.element(boundBy: index)
            let frame = candidate.frame
            if frame.minX >= 0, frame.maxX <= screenWidth {
                return candidate
            }
        }
        return matches.firstMatch
    }

    /// `LogoImageView`'s otherwise accessibility-hidden/`.ignore`-collapsed
    /// fallback-text reveal, surfaced only under the UI test harness — see
    /// `A11yID.Media.heroLogoFallbackVisible`'s doc comment. Shared across
    /// screens rather than duplicated per screen object since the same
    /// identifier means the same thing wherever `LogoImageView` renders a
    /// text fallback (`AssetDetailScreen`'s hero header,
    /// `PlayerScreen`'s title row).
    var heroLogoFallbackVisible: XCUIElement {
        app.descendants(matching: .any)[A11yID.Media.heroLogoFallbackVisible]
    }
}

// MARK: - Welcome

struct WelcomeScreen: Screen {
    let app: XCUIApplication

    var getStartedButton: XCUIElement { app.buttons[A11yID.Welcome.getStartedButton] }
    var jellyfinLink: XCUIElement { app.descendants(matching: .any)[A11yID.Welcome.jellyfinLink] }

    func awaitLoaded(file: StaticString = #filePath, line: UInt = #line) {
        getStartedButton.awaitExistence("the Get Started button", file: file, line: line)
    }

    func getStarted(file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        getStartedButton.tap()
    }
}

// MARK: - Server setup

struct ServerSetupScreen: Screen {
    let app: XCUIApplication

    var manualEntryButton: XCUIElement { app.buttons[A11yID.ServerSetup.manualEntryButton] }
    var addressField: XCUIElement { app.textFields[A11yID.ServerSetup.addressField] }
    var connectButton: XCUIElement { app.buttons[A11yID.ServerSetup.connectButton] }
    var addressSheetCancelButton: XCUIElement { app.buttons[A11yID.ServerSetup.addressSheetCancelButton] }
    var errorMessage: XCUIElement { app.descendants(matching: .any)[A11yID.ServerSetup.errorMessage] }
    /// "Scan Again", or "Try Again" after an empty scan. A scan starts by
    /// itself on arrival, so there is none while that runs.
    var scanButton: XCUIElement { app.buttons[A11yID.ServerSetup.scanButton] }
    var scanStatus: XCUIElement { app.descendants(matching: .any)[A11yID.ServerSetup.scanStatus] }
    var scanningIndicator: XCUIElement { app.descendants(matching: .any)[A11yID.ServerSetup.scanningIndicator] }
    var httpsToggle: XCUIElement { app.switches[A11yID.ServerSetup.httpsToggle] }

    func discoveredServer(_ id: String) -> XCUIElement {
        app.buttons[A11yID.ServerSetup.discoveredServer(id)]
    }

    var insecureFallbackConfirmButton: XCUIElement {
        app.alerts.buttons.matching(identifier: A11yID.ServerSetup.insecureFallbackConfirmButton).firstMatch
    }

    var insecureFallbackCancelButton: XCUIElement {
        app.alerts.buttons.matching(identifier: A11yID.ServerSetup.insecureFallbackCancelButton).firstMatch
    }

    /// The alert's only text field. Not by identifier: SwiftUI doesn't carry
    /// `.accessibilityIdentifier` through to a `TextField` inside an alert
    /// (its buttons keep theirs), so there is none to match.
    var httpPortField: XCUIElement {
        app.alerts.textFields.firstMatch
    }

    var httpPortConfirmButton: XCUIElement {
        app.alerts.buttons.matching(identifier: A11yID.ServerSetup.httpPortConfirmButton).firstMatch
    }

    // The certificate trust offer (#466), a sheet.
    var certificateTrustSheet: XCUIElement { app.descendants(matching: .any)[A11yID.ServerSetup.certificateTrustSheet] }
    var certificateTrustButton: XCUIElement { app.buttons[A11yID.ServerSetup.certificateTrustTrustButton] }
    var certificateTrustHTTPButton: XCUIElement { app.buttons[A11yID.ServerSetup.certificateTrustHTTPButton] }
    var certificateTrustCancelButton: XCUIElement { app.buttons[A11yID.ServerSetup.certificateTrustCancelButton] }
    var certificateTrustReason: XCUIElement { app.descendants(matching: .any)[A11yID.ServerSetup.certificateTrustReason] }
    var certificateTrustFingerprint: XCUIElement { app.descendants(matching: .any)[A11yID.ServerSetup.certificateTrustFingerprint] }

    private static let trustEvaluationTimeout: TimeInterval = 120

    /// Taps the stub's HTTPS server and waits for its trust offer.
    func openCertificateTrustOffer(file: StaticString = #filePath, line: UInt = #line) {
        scanForStubServer(file: file, line: line)
        discoveredServer(UITestFixtureIdentity.serverSystemID).tap()
        // The offer waits on SecTrust evaluations, which a freshly booted
        // Simulator's trustd can take well over 15s to answer: the first
        // journey of a CI shard on iOS 18.6 timed out on both attempts (#531).
        certificateTrustSheet.awaitExistence("the trust offer", timeout: Self.trustEvaluationTimeout, file: file, line: line)
        certificateTrustButton.awaitExistence("the trust offer's Trust button", file: file, line: line)
    }

    /// Through the trust offer to today's HTTP fallback (#429).
    func chooseUnencryptedHTTP(file: StaticString = #filePath, line: UInt = #line) {
        openCertificateTrustOffer(file: file, line: line)
        certificateTrustHTTPButton.tap()
    }

    func awaitLoaded(file: StaticString = #filePath, line: UInt = #line) {
        manualEntryButton.awaitExistence("the Enter Address Manually button", file: file, line: line)
    }

    /// Waits for the stub server `UITestServerDiscovery` reports, from the
    /// scan that starts on arrival.
    @discardableResult
    func scanForStubServer(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        awaitLoaded(file: file, line: line)
        let row = discoveredServer(UITestFixtureIdentity.discoveredServerID)
        row.awaitExistence("the discovered stub server", file: file, line: line)
        return row
    }

    /// Opens the address sheet with its field focused.
    func openAddressSheet(file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        manualEntryButton.tap()
        addressField.awaitExistence("the server address field", file: file, line: line)
    }

    func connect(to address: String, file: StaticString = #filePath, line: UInt = #line) {
        openAddressSheet(file: file, line: line)
        addressField.tap()
        addressField.typeText(address)
        connectButton.awaitStillAfterTyping(keyboard: app.keyboards.firstMatch)
        connectButton.tap()
    }
}

// MARK: - Login

// MARK: - Certificate warning (#466)

/// The changed-certificate warning, full screen over the app.
struct CertificateWarningScreen: Screen {
    let app: XCUIApplication

    var page: XCUIElement { app.descendants(matching: .any)[A11yID.CertificateWarning.page] }
    var message: XCUIElement { app.descendants(matching: .any)[A11yID.CertificateWarning.message] }
    var trustButton: XCUIElement { app.buttons[A11yID.CertificateWarning.trustButton] }
    var changeServerButton: XCUIElement { app.buttons[A11yID.CertificateWarning.changeServerButton] }
    var notNowButton: XCUIElement { app.buttons[A11yID.CertificateWarning.notNowButton] }
    var previousFingerprint: XCUIElement { app.descendants(matching: .any)[A11yID.CertificateWarning.previousFingerprint] }
    var newFingerprint: XCUIElement { app.descendants(matching: .any)[A11yID.CertificateWarning.newFingerprint] }
    /// The alert "Trust New Certificate" asks first with.
    var trustConfirmButton: XCUIElement {
        app.alerts.buttons.matching(identifier: A11yID.CertificateWarning.trustConfirmButton).firstMatch
    }
    /// The confirmation dialog Change Server asks first with: an action sheet
    /// on iPhone, a popover on iPad, so not scoped to `.sheets`.
    var changeServerConfirmButton: XCUIElement {
        app.buttons.matching(identifier: A11yID.CertificateWarning.changeServerConfirmButton).firstMatch
    }

    func awaitShown(file: StaticString = #filePath, line: UInt = #line) {
        notNowButton.awaitExistence("the certificate warning's Not Now button", file: file, line: line)
    }

    func awaitGone(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            notNowButton.waitForNonExistence(timeout: UITestCase.defaultTimeout),
            "The certificate warning should close.", file: file, line: line
        )
    }
}

struct LoginScreen: Screen {
    let app: XCUIApplication

    /// A user from the server's public list. The fixture user
    /// (`UITestFixtureIdentity.userID`) has a password; the passwordless one
    /// is `UITestFixtureIdentity.passwordlessUserID`.
    func userTile(_ userID: String) -> XCUIElement {
        app.buttons[A11yID.Login.userTile(userID)]
    }

    var fixtureUserTile: XCUIElement { userTile(UITestFixtureIdentity.userID) }
    var otherUserButton: XCUIElement { app.buttons[A11yID.Login.otherUserButton] }
    var otherUserCancelButton: XCUIElement { app.buttons[A11yID.Login.otherUserCancelButton] }
    var usernameField: XCUIElement { app.textFields[A11yID.Login.usernameField] }
    var passwordField: XCUIElement { app.secureTextFields[A11yID.Login.passwordField] }
    var signInButton: XCUIElement { app.buttons[A11yID.Login.signInButton] }
    var changeServerButton: XCUIElement { app.buttons[A11yID.Login.changeServerButton] }
    var errorMessage: XCUIElement { app.descendants(matching: .any)[A11yID.Login.errorMessage] }
    var quickConnectButton: XCUIElement { app.buttons[A11yID.Login.quickConnectButton] }
    var disclaimer: XCUIElement { app.staticTexts[A11yID.Login.disclaimer] }

    /// The user grid, which every scenario but `.hiddenUsers` shows.
    func awaitLoaded(file: StaticString = #filePath, line: UInt = #line) {
        fixtureUserTile.awaitExistence("the fixture user's tile", file: file, line: line)
    }

    /// Signs in as the fixture user from their tile, typing `password` where
    /// the screen asks for it.
    func signIn(password: String, file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        fixtureUserTile.tap()
        passwordField.awaitExistence("the password field", file: file, line: line)
        passwordField.tap()
        passwordField.typeText(password)
        signInButton.awaitStillAfterTyping(keyboard: app.keyboards.firstMatch)
        signInButton.tap()
    }

    /// "Other" → the manual sheet, for a user the server doesn't list.
    func openOtherUser(file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        otherUserButton.tap()
        usernameField.awaitExistence("the username field", file: file, line: line)
    }

    /// "Other" → Quick Connect, which closes that sheet for its own.
    func openQuickConnect(file: StaticString = #filePath, line: UInt = #line) {
        openOtherUser(file: file, line: line)
        quickConnectButton.awaitExistence("the Quick Connect button", file: file, line: line)
        quickConnectButton.tap()
    }

    /// Fills whichever username and password fields are on screen — the
    /// "Other" sheet's, or the fallback form's — and submits.
    func signInManually(username: String, password: String, file: StaticString = #filePath, line: UInt = #line) {
        usernameField.awaitExistence("the username field", file: file, line: line)
        usernameField.tap()
        usernameField.typeText(username)
        passwordField.tap()
        passwordField.typeText(password)
        signInButton.awaitStillAfterTyping(keyboard: app.keyboards.firstMatch)
        signInButton.tap()
    }
}

struct QuickConnectScreen: Screen {
    let app: XCUIApplication

    /// The `Text` showing the code. Its label is the digits spelled out for
    /// VoiceOver, so a journey matches a code with `code(_:)`, not by label.
    var code: XCUIElement { app.staticTexts[A11yID.QuickConnect.code] }
    var cancelButton: XCUIElement { app.buttons[A11yID.QuickConnect.cancelButton] }
    var newCodeButton: XCUIElement { app.buttons[A11yID.QuickConnect.newCodeButton] }
    var errorMessage: XCUIElement { app.descendants(matching: .any)[A11yID.QuickConnect.errorMessage] }

    /// Whether the code on screen is `expected`. Digits aren't localized, so
    /// comparing the spoken label is safe here, unlike a word label.
    func isShowing(code expected: String) -> Bool {
        code.exists && code.label.replacingOccurrences(of: " ", with: "") == expected
    }

    func awaitCode(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in isShowing(code: expected) },
            object: nil
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [shown], timeout: UITestCase.defaultTimeout), .completed,
            "Quick Connect should show code \(expected); showing \"\(code.exists ? code.label : "nothing")\".",
            file: file, line: line
        )
    }
}

// MARK: - Tab bar

/// Resolving a tab differs by device, and neither approach works on both.
///
/// On iPad the tab bar is SwiftUI's own floating pill, and the identifier set
/// inside `.tabItem` reaches the button — but it resolves to two nested
/// buttons with identical frames, hence `.firstMatch`.
///
/// On iPhone the same `.tabItem` is converted into a UIKit `UITabBarItem`,
/// which carries no accessibility identifier at all: the buttons under
/// `TabBar` have labels and nothing else. Verified against the live tree on
/// both, after an iPhone run failed on every tab interaction while iPad
/// passed.
///
/// The fallback is positional rather than by label. Labels would work — the
/// tab titles are stable — but they are `String(localized:)` values, so a
/// label-based selector silently breaks the day the string catalogue gains a
/// second language. Tab *order* is fixed in `MainTabView` and is not
/// localized.
///
/// On an iPhone Duo, where the tab bar joins the vertical bar at the side
/// (closed, and the inner display held wide), it is neither: there is no
/// `TabBar`, the tabs are buttons in a `Toolbar` beside any toolbar items, and
/// on a tab's root screen they can carry no identifier at first (on a pushed
/// screen they do; see the paragraph below). Measured on the iPhone Duo Simulator, iOS 27.1, 2026-10-28. So the
/// last fallback is the toolbars' buttons, by the same order.
/// Which of the three shapes is up isn't known until the bar has drawn, so
/// this waits for any of them before choosing.
///
/// On a tab's root the side bar's tabs are unidentified only some of the
/// time: the same launch can draw them without identifiers and gain them a
/// moment later (CI, iPhone Duo closed, iOS 27.1, 2026-11-01: the wait saw
/// unidentified buttons, chose this fallback, and the failure's tree had
/// `tab.home` and no unidentified button, so the chosen element was gone for
/// good; locally, iOS 27.2, two launches in three drew them unidentified for
/// the first ~0.3s). So the fallback counts a toolbar button that is either unidentified
/// or a tab's, and keeps pointing at the same tab whichever way the bar
/// settles; other toolbar items carry identifiers of their own and stay out.
struct TabBar: Screen {
    let app: XCUIApplication

    var home: XCUIElement { tab(A11yID.Tabs.home, index: 0) }
    var search: XCUIElement { tab(A11yID.Tabs.search, index: 1) }
    var downloads: XCUIElement { tab(A11yID.Tabs.downloads, index: 2) }
    var profile: XCUIElement { tab(A11yID.Tabs.profile, index: 3) }

    private func tab(_ identifier: String, index: Int) -> XCUIElement {
        let identified = app.buttons.matching(identifier: identifier).firstMatch
        let inTabBar = app.tabBars.buttons.element(boundBy: index)
        let inVerticalBar = app.toolbars.buttons
            .matching(NSPredicate(format: "identifier == '' OR identifier BEGINSWITH %@", A11yID.Tabs.prefix))
            .element(boundBy: index)
        let anyShown = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in identified.exists || inTabBar.exists || inVerticalBar.exists },
            object: nil
        )
        _ = XCTWaiter().wait(for: [anyShown], timeout: UITestCase.defaultTimeout)
        if identified.exists { return identified }
        if inTabBar.exists { return inTabBar }
        if inVerticalBar.exists { return inVerticalBar }
        return identified
    }
}

// MARK: - Home

struct HomeScreen: Screen {
    let app: XCUIApplication

    var heroCarousel: XCUIElement { app.descendants(matching: .any)[A11yID.Home.heroCarousel] }
    var heroNextButton: XCUIElement { app.buttons[A11yID.Home.heroNext] }
    /// VoiceOver-only: mounted under `-UITestSimulateVoiceOver`.
    var refreshButton: XCUIElement { app.buttons[A11yID.Home.refreshButton] }
    /// The harness's record of the last VoiceOver announcement, as its label.
    /// Mounted only under `-UITestSimulateVoiceOver`.
    var lastAnnouncement: XCUIElement { app.staticTexts[A11yID.UITest.lastAnnouncement] }

    /// Every hero card's label, off-screen pages and the carousel's looping
    /// copies included: what a hero announcement may say.
    var heroCardLabels: Set<String> {
        let cards = heroCarousel.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", A11yID.Media.card("")))
        return Set(cards.allElementsBoundByIndex.map(\.label))
    }

    /// The "Recently Added Movies" rail's header link (title and chevron), pushing the
    /// Movies library's collection grid. The identifier key mirrors
    /// `CollectionQuery.identifierKey`'s format
    /// (`\(parentID ?? "all").\(includeItemTypes)`) rather than being built
    /// from a real `CollectionQuery` — that extension lives in the app
    /// module, which this target doesn't link (see its doc comment) —
    /// so this has to be kept in sync by hand if `HomeViewModel`'s rail
    /// construction changes what this rail's `seeAllQuery` looks like.
    ///
    /// `.firstMatch`, not a bare subscript: `identifierKey` only encodes
    /// `parentID`/`includeItemTypes`, not any further filter, so a
    /// genre-based dynamic rail scoped to the same library and type (a
    /// "Drama Movies" rail, say) collides with this one on identifier —
    /// measured live. Curated rails render before dynamic ones
    /// (`HomeViewModel.fetchCuratedRails`/`loadMoreDynamicRails`), so the
    /// first match is reliably this rail, not the dynamic one.
    var seeAllRecentMoviesButton: XCUIElement {
        app.buttons.matching(identifier: A11yID.Home.seeAll("\(UITestFixtureIdentity.moviesLibraryID).Movie")).firstMatch
    }

    /// `timeout` defaults to the suite-wide `UITestCase.defaultTimeout`, but
    /// takes an explicit override for `.unauthorized`'s silent-reauth path —
    /// `reauthBackoffSchedule` adds real, if invisible, latency the default
    /// budget doesn't account for.
    func awaitLoaded(timeout: TimeInterval = UITestCase.defaultTimeout, file: StaticString = #filePath, line: UInt = #line) {
        // Waits on a real media card rather than on `root`, which exists
        // during the loading and error branches too — "Home appeared" and
        // "Home has content" are different claims, and a test that means the
        // second should not pass on the first.
        card(UITestFixtureIdentity.primaryMovieID)
            .awaitExistence("Home's rails to populate", timeout: timeout, file: file, line: line)
    }

    /// One media tile, addressed by the item it shows. Works on Home, in a
    /// grid, and in search results alike — `PosterCard`/`LandscapeMediaCard`
    /// carry the same identifier everywhere they appear.
    ///
    /// Not plain `.firstMatch`: one item legitimately appears in several
    /// places at once (the hero carousel *and* Recently Added, say), so the
    /// identifier is not unique on screen — and on Home specifically, one of
    /// those duplicates can be the hero carousel's own off-screen paging
    /// buffer. See `onScreenMatch(identifier:in:)`'s doc comment for why
    /// that specific duplicate is unsafe to tap.
    func card(_ itemID: String) -> XCUIElement {
        onScreenMatch(identifier: A11yID.Media.card(itemID), in: app)
    }

    func openItem(_ itemID: String, file: StaticString = #filePath, line: UInt = #line) {
        let tile = card(itemID)
        tile.awaitExistence("the tile for \(itemID)", file: file, line: line)
        // Often below the fold, so `tap()` scrolls first — see `tapToLeave`.
        tile.tapToLeave()
    }

    /// Performs `.refreshable`'s pull gesture on Home's vertical scroll view,
    /// triggering `HomeViewModel.hardRefresh()`.
    ///
    /// A coordinate drag on the app window rather than `swipeDown()` on an
    /// element: a swipe is a flick, which scrolls rather than holding the
    /// pull past the refresh threshold. The hold at the end is what commits
    /// it. Starts mid-screen, below the hero, so the drag begins on content
    /// the outer scroll view owns.
    func pullToRefresh() {
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 1.0)
    }

    /// Opens a library card that may sit past the initial viewport on a
    /// narrower device. `LibraryRailView`'s four cards (Movies, TV Shows,
    /// Collections, Playlists) all fit on an iPad without scrolling, but
    /// the later ones run off the right edge on iPhone — measured live,
    /// tapping one there fails with "Activation point invalid" rather than
    /// XCUITest transparently auto-scrolling the way it does for a normal
    /// (non-lazy) off-screen element. A single, bounded swipe on the rail
    /// itself first — unlike the open-ended scroll gestures this suite
    /// otherwise avoids — reliably brings the later cards into view; a
    /// no-op on a device where they were already visible. Skipped where the
    /// rail is below the fold, which XCUITest can't swipe ("visible frame is
    /// empty"): that's a wide window (an iPhone Duo's inner display, 669pt
    /// tall under its hero), where all four cards fit and the tap scrolls
    /// to them.
    ///
    /// On the closed iPhone Duo in CI (iOS 27.1) the swiped-in Playlists card
    /// can report a frame far wider than any library card (1137pt for a
    /// 160pt card, its leading edge right; held for the whole attempt), and
    /// XCUITest then aims at the screen's edge under the side bar, so every
    /// tap misses (nightlies 2026-11-01 to 11-05, `grid tile for
    /// playlist-…` timeouts; never seen locally on iOS 27.2, where it reads
    /// 160pt). A frame that wide is tapped from its leading edge instead,
    /// a card's half width in, which lands on the card either way.
    func openLibrary(_ libraryID: String, file: StaticString = #filePath, line: UInt = #line) {
        let rail = app.descendants(matching: .any)[A11yID.Home.libraryRail]
        if rail.exists, rail.isHittable {
            rail.swipeLeft()
        }
        let tile = card(libraryID)
        tile.awaitExistence("the tile for \(libraryID)", file: file, line: line)
        guard tile.frame.width > Self.widestLibraryCard else {
            tile.tapToLeave()
            return
        }
        tile.tapToLeave(at: {
            tile.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                .withOffset(CGVector(dx: Self.narrowestLibraryCard / 2, dy: 0))
        })
    }

    /// `LibraryRailView`'s card widths: 160 compact, 200 regular.
    private static let narrowestLibraryCard: CGFloat = 160
    private static let widestLibraryCard: CGFloat = 200
}

// MARK: - Collection grid

struct CollectionScreen: Screen {
    let app: XCUIApplication

    var sortMenu: XCUIElement { app.buttons[A11yID.Collection.sortMenu] }
    var randomButton: XCUIElement { app.buttons[A11yID.Collection.randomButton] }
    var resetFiltersButton: XCUIElement { app.buttons[A11yID.Collection.resetFiltersButton] }
    var noFilterMatches: XCUIElement { app.descendants(matching: .any)[A11yID.Collection.noFilterMatches] }

    /// One of the five filter pills — `facet` is a `CollectionFilterFacet`
    /// raw value ("genre", "studio", "decade", "watched", "favorites"), not
    /// a label. Opens the pill's `Menu`.
    func filterPill(_ facet: String) -> XCUIElement {
        app.buttons[A11yID.Collection.filterPill(facet)]
    }

    /// Opens one filter pill's `Menu`, scrolling the pill row to it first.
    ///
    /// On iPhone the pills don't fit, so they sit in a horizontal
    /// `ScrollView` and the later ones start off-screen. iOS 26's XCUITest
    /// scrolls to them by itself on `tap()`; iOS 18's doesn't, and fails
    /// with "Activation point invalid" for a pill at x=420 on a 393pt
    /// screen. So swipe the row, on whichever pill is on screen, until this
    /// one is. On-screen is judged by frame, not `isHittable`, which on
    /// iOS 18 throws for an off-screen pill rather than answering false.
    func openFilter(_ facet: String) {
        let pill = filterPill(facet)
        let facets = ["genre", "studio", "decade", "watched", "favorites"]
        let screenWidth = app.frame.width
        func isOnScreen(_ element: XCUIElement) -> Bool {
            element.exists && element.frame.minX >= 0 && element.frame.maxX <= screenWidth
        }
        for _ in 0..<4 where !isOnScreen(pill) {
            guard let visible = facets.map(filterPill).first(where: isOnScreen) else { break }
            visible.swipeLeft()
        }
        pill.tap()
    }

    /// Picks one option out of an already-open filter `Menu` — the options
    /// render as plain `Button`s labelled with the option's own display text
    /// (fixture data — a genre/studio name, a decade, "Favorites" — not app
    /// UI copy, so matching on it isn't the localized-label trap the rest of
    /// this suite avoids). Verified live: a `Picker` alone inside a `Menu`
    /// flattens straight to top-level option buttons, no submenu.
    ///
    /// Scoped to `app.cells` rather than a bare `app.buttons[label]`: the
    /// Favorites facet's own *unselected* pill title is also "Favorites"
    /// (`FilterMenu`'s `title`, shown until something's picked), and that
    /// pill button stays in the tree behind the open menu — a plain label
    /// lookup for "Favorites" is ambiguous the moment that pill is on
    /// screen. Verified live: only the menu's own options render inside a
    /// `Cell` (`CollectionView` rows); the pill trigger doesn't.
    func selectFilterOption(_ label: String) {
        app.cells.buttons[label].tap()
    }

    /// A grid tile — the same `A11yID.Media.card(_:)` every other media tile
    /// uses, so this is a `PosterCard` specifically. Worth knowing: Home's
    /// hero carousel carries the identifier too, so a test that means "open
    /// this from a poster grid" has to be *here*, not on Home.
    func card(_ itemID: String) -> XCUIElement {
        onScreenMatch(identifier: A11yID.Media.card(itemID), in: app)
    }

    func awaitLoaded(_ itemID: String, file: StaticString = #filePath, line: UInt = #line) {
        card(itemID).awaitExistence("the grid tile for \(itemID)", file: file, line: line)
    }
}

// MARK: - Asset detail

struct AssetDetailScreen: Screen {
    let app: XCUIApplication

    /// One identifier covers Play and Resume — the label changes with watch
    /// state, the action does not.
    var playButton: XCUIElement { app.buttons[A11yID.AssetDetail.playButton] }

    /// Whether the page is an iPhone Duo's book spread (inner display held
    /// wide), whose poster page replaces the hero and its logo. The spread
    /// follows the fold, read a moment after the page loads, hence the wait.
    var isBookSpread: Bool {
        app.descendants(matching: .any)[A11yID.AssetDetail.bookSpreadPoster].waitForExistence(timeout: 2)
    }
    /// Only present for a part-watched item, alongside Resume.
    var restartButton: XCUIElement { app.buttons[A11yID.AssetDetail.restartButton] }
    /// The trailer cards below the tabs (#34), broadest first; none without a
    /// trailer. `trailerCard` is the first.
    var trailerCards: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", A11yID.AssetDetail.trailerButtonPrefix))
    }
    var trailerCard: XCUIElement { trailerCards.firstMatch }
    func trailerCard(ownerID: String) -> XCUIElement { app.buttons[A11yID.AssetDetail.trailerButton(ownerID)] }
    /// The alert's buttons, scoped to it: the system lists its Cancel twice.
    var trailerOpenYouTubeButton: XCUIElement { app.alerts.buttons[A11yID.AssetDetail.trailerOpenYouTubeButton].firstMatch }
    var trailerCancelButton: XCUIElement { app.alerts.buttons[A11yID.AssetDetail.trailerCancelButton].firstMatch }
    /// What `TrailerLauncher.open` was last asked for, under the harness.
    var openedURL: String {
        app.descendants(matching: .any)[A11yID.UITest.openedURL].value as? String ?? ""
    }

    /// Scrolls the trailer card on screen and taps it. The swipe is on the
    /// synopsis, as `openTab` does (never `app.swipeUp()`).
    func tapTrailer(file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        trailerCard.awaitExistence("the trailer card", file: file, line: line)
        for _ in 0..<5 where !trailerCard.isHittable && synopsis.exists { synopsis.swipeUp() }
        trailerCard.tap()
    }
    var favoriteButton: XCUIElement { app.buttons[A11yID.AssetDetail.favoriteButton] }
    var watchedButton: XCUIElement { app.buttons[A11yID.AssetDetail.watchedButton] }
    /// The About panel's synopsis text; see `A11yID.AssetDetail.synopsis`.
    var synopsis: XCUIElement { app.staticTexts[A11yID.AssetDetail.synopsis] }

    /// `AssetActionsButton`'s `ellipsis` overflow — always present on a
    /// movie/show/episode page, holding Add to Playlist and, with permission,
    /// Delete.
    var moreButton: XCUIElement { app.buttons[A11yID.AssetDetail.moreButton] }

    /// Present only when the server says this user may delete this item, so
    /// asserting its *absence* (with the overflow open) is asserting the
    /// permission gate — see `A11yID.AssetDetail.deleteButton`. It lives inside
    /// `moreButton`'s menu, not in the toolbar — use `openDelete()` rather
    /// than tapping this straight off the page.
    var deleteButton: XCUIElement { app.buttons[A11yID.AssetDetail.deleteButton] }

    /// Always inside `moreButton`'s menu on a movie/show/episode page — adding
    /// to a playlist needs no server permission, since a user with no editable
    /// playlist can still create one.
    var addToPlaylistButton: XCUIElement { app.buttons[A11yID.AssetDetail.addToPlaylistButton] }

    /// Opens the toolbar overflow, so the caller can then tap
    /// `deleteButton`/`addToPlaylistButton` inside it.
    func openActionsOverflow(file: StaticString = #filePath, line: UInt = #line) {
        moreButton.awaitExistence("the actions overflow", file: file, line: line)
        moreButton.tap()
    }

    /// Reaches the delete affordance inside the overflow and taps it.
    func openDelete(file: StaticString = #filePath, line: UInt = #line) {
        openActionsOverflow(file: file, line: line)
        tapOverflowRow(deleteButton, "the delete action", file: file, line: line)
    }

    /// How long a tapped overflow row may stay on screen before the menu
    /// counts as dead. A live tap takes it away within a second, into a
    /// submenu as well (measured on a show page, 2026-11-18).
    private static let deadMenuTimeout: TimeInterval = 5

    /// Taps a row of the open overflow, and if the menu ignores the tap,
    /// closes it and taps the row again in a fresh one (#431).
    ///
    /// In the first launch after an iOS 27.2 Simulator boots, the menu can be
    /// drawn and stay up while taking no touches: the row is hittable, but a
    /// tap, a second tap and 15 seconds all leave it there, while a tap
    /// outside it reaches the page beneath. It did in about two of three cold
    /// first runs of the Add to Playlist audit, the first test in the bundle
    /// to open a menu, and never in a relaunch in the same boot (2026-11-18).
    /// Nothing re-renders the menu while it's open, and pausing before
    /// querying it changed nothing. Closed and opened again, the menu worked
    /// 10 times in 11; the plan's retry, a relaunch, covers the eleventh.
    private func tapOverflowRow(
        _ row: XCUIElement, _ description: String,
        file: StaticString, line: UInt
    ) {
        row.awaitExistence(description, file: file, line: line)
        row.tap()
        guard !row.waitForNonExistence(timeout: Self.deadMenuTimeout) else { return }

        // Left of the menu, level with its first row: the navigation bar's
        // empty middle, so the tap that falls through the dead menu does
        // nothing but close it.
        let frame = row.frame
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.minX - 40, dy: frame.midY))
            .tap()
        XCTAssertTrue(
            row.waitForNonExistence(timeout: Self.deadMenuTimeout),
            "The dead overflow menu didn't close.", file: file, line: line
        )
        openActionsOverflow(file: file, line: line)
        row.awaitExistence(description, file: file, line: line)
        row.tap()
    }

    /// One row of the Show/Season/Episode submenu `openDelete()` opens on a
    /// show page, by the entity's display name, as `addToPlaylistScope(_:)`.
    /// SwiftUI drops an identifier set on a row inside a `Menu`, so there is
    /// none to key on. Scoped to the menu's cells: "Season 1" is also the
    /// season picker's label on the page behind.
    func deleteTarget(_ entityName: String) -> XCUIElement {
        app.collectionViews.cells.buttons[entityName]
    }

    /// The open Delete submenu's last row: All Watched (#437), which sits
    /// below its own divider and, being localized copy, can't be found by
    /// its label (and has no identifier, as above).
    var lastDeleteRow: XCUIElement {
        app.collectionViews.cells.allElementsBoundByIndex.last?.buttons.firstMatch
            ?? app.collectionViews.cells.buttons.firstMatch
    }

    /// The confirmation dialog's message, as one text.
    func deleteConfirmationText(containing text: String) -> XCUIElement {
        app.sheets.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Reaches "Add to Playlist" and taps it, opening `AddToPlaylistSheet`.
    /// On a show/episode page this instead opens the Show/Season/Episode
    /// submenu — see `addToPlaylistScope(_:)`.
    func openAddToPlaylist(file: StaticString = #filePath, line: UInt = #line) {
        openActionsOverflow(file: file, line: line)
        tapOverflowRow(addToPlaylistButton, "the Add to Playlist action", file: file, line: line)
    }

    /// One row of the Add to Playlist submenu on a show/episode page, keyed
    /// by the entity's display name (the submenu names entities, not types —
    /// see `AssetActionsButton.menuRowLabel(for:)`).
    func addToPlaylistScope(_ entityName: String) -> XCUIElement {
        app.buttons[entityName]
    }

    /// The confirmation dialog's own destructive action. Scoped to
    /// `app.sheets` because a bare `app.buttons[...]` subscript matches
    /// labels as well as identifiers, so an unscoped lookup can collide with
    /// the control that raised the dialog.
    /// The "Couldn't delete" alert's message, as one text.
    func deleteErrorText(containing text: String) -> XCUIElement {
        app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    var deleteErrorOKButton: XCUIElement {
        app.alerts.buttons.matching(identifier: A11yID.AssetDetail.deleteErrorOKButton).firstMatch
    }

    var deleteConfirmButton: XCUIElement {
        app.sheets.buttons.matching(identifier: A11yID.AssetDetail.deleteConfirmButton).firstMatch
    }

    /// The dialog's "…and Device" action — only offered when a local
    /// download of the target exists.
    var deleteWithDownloadButton: XCUIElement {
        app.sheets.buttons.matching(identifier: A11yID.AssetDetail.deleteWithDownloadButton).firstMatch
    }

    /// Confirms a deletion that's already been started by tapping
    /// `deleteButton` (or picking a row from its menu).
    func confirmDelete(file: StaticString = #filePath, line: UInt = #line) {
        deleteConfirmButton.awaitExistence("the delete confirmation", file: file, line: line)
        deleteConfirmButton.tap()
    }

    /// A show's episode row — its title/overview half, which switches this
    /// page's own content to that episode in place rather than pushing a
    /// new screen. See `A11yID.AssetDetail.episodeRow(_:)`'s doc comment.
    /// `SeasonEpisodeList`'s empty state for a season holding no episodes.
    var noEpisodesMessage: XCUIElement { app.descendants(matching: .any)[A11yID.AssetDetail.noEpisodesMessage] }

    func episodeRow(_ episodeID: String) -> XCUIElement {
        app.buttons[A11yID.AssetDetail.episodeRow(episodeID)]
    }

    /// A show's episode row's thumbnail, which plays that episode.
    func episodePlayButton(_ episodeID: String) -> XCUIElement {
        app.buttons[A11yID.AssetDetail.episodePlayButton(episodeID)]
    }

    /// One button of the "Choose a Version" dialog, by the version's source
    /// id (`A11yID.Versions.option(_:)`). Matched on the identifier alone:
    /// `app.buttons[...]` would also match a label.
    func versionOption(_ mediaSourceID: String) -> XCUIElement {
        app.buttons.matching(identifier: A11yID.Versions.option(mediaSourceID)).firstMatch
    }

    /// Any of the dialog's version buttons, to tell whether it is up at all.
    var anyVersionOption: XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", A11yID.Versions.option(""))).firstMatch
    }

    /// Dismisses a version question (the single title's, or a season's)
    /// without answering it, by a tap outside it, as a person would.
    ///
    /// As a popover (an iPad, the iPhone Duo open or closed) the tap goes to
    /// the popover's dismiss region, near whichever edge, top or bottom, the
    /// popover is farther from, and 30% across: clear of the Duo's vertical
    /// side bar, which isn't part of the region (a tap there closed
    /// nothing), and of a book-pose fold at the centre, where a touch does
    /// nothing. Never at a point of `app`'s frame: on
    /// the Duo's inner display XCUITest reports the app's frame in the
    /// display's native portrait (669 by 951) while the window and every
    /// element are laid out held wide (951 by 669), so
    /// `app.coordinate(withNormalizedOffset:)` landed on the Play button the
    /// popover hangs from and closed nothing (nightly, 2026-11-16: open,
    /// book and tabletop). Escape doesn't close it either. Without a
    /// popover (an iPhone's dialog) a tap near the top of the window does,
    /// above the dialog.
    func dismissVersionQuestion() {
        let region = app.otherElements["PopoverDismissRegion"]
        let popover = app.popovers.firstMatch
        guard region.exists, popover.exists else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
            return
        }
        let dy: CGFloat = popover.frame.midY > region.frame.midY ? 0.12 : 0.88
        region.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: dy)).tap()
    }

    func awaitLoaded(file: StaticString = #filePath, line: UInt = #line) {
        playButton.awaitExistence("the detail page's play button", file: file, line: line)
    }

    func play(file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        playButton.tap()
    }

    /// `DetailTabsView`'s segment by `A11yID.AssetDetail.tab(_:)`'s name.
    func tab(_ name: String) -> XCUIElement { app.buttons[A11yID.AssetDetail.tab(name)] }

    /// Every Cast & Crew card on the page.
    var castMembers: XCUIElementQuery {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", A11yID.AssetDetail.castMember("")))
    }
    var detailsContainer: XCUIElement { app.staticTexts[A11yID.AssetDetail.detailsContainer] }
    var detailsVideoCodec: XCUIElement { app.staticTexts[A11yID.AssetDetail.detailsVideoCodec] }

    /// Scrolls the tabs into view, then taps one. The swipe is on the About
    /// tab's synopsis, never `app.swipeUp()`, which on the Duo starts on the
    /// fold; the tabs fill only part of a phone's first screen below the hero.
    func openTab(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        let segment = tab(name)
        segment.awaitExistence("the \(name) tab", file: file, line: line)
        for _ in 0..<4 where !segment.isHittable && synopsis.exists { synopsis.swipeUp() }
        segment.tap()
    }

    /// One playlist member row — see `A11yID.Playlist.row(_:)`'s doc
    /// comment for why this needs its own identifier rather than being
    /// found by label.
    func playlistRow(_ playlistItemID: String) -> XCUIElement {
        app.buttons[A11yID.Playlist.row(playlistItemID)]
    }

    /// The row's thumbnail, which plays the member.
    func playlistPlayButton(_ playlistItemID: String) -> XCUIElement {
        app.buttons[A11yID.Playlist.playButton(playlistItemID)]
    }

    /// The row's `.contextMenu` "Remove from Playlist" action — the only
    /// removal path (see `PlaylistItemList.onRemove`'s doc comment), so
    /// this needs a long-press to reveal it, same as on a real device.
    func playlistRemoveMenuItem(_ playlistItemID: String) -> XCUIElement {
        app.buttons[A11yID.Playlist.removeMenuItem(playlistItemID)]
    }

    /// Long-presses `playlistItemID`'s row to reveal its context menu, then
    /// taps "Remove from Playlist" — the only removal path this feature
    /// has (see `PlaylistItemList.onRemove`'s doc comment for why).
    func removePlaylistItem(_ playlistItemID: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = playlistRow(playlistItemID)
        row.awaitExistence("playlist row \(playlistItemID)", file: file, line: line)
        row.press(forDuration: 1.0)
        let removeItem = playlistRemoveMenuItem(playlistItemID)
        removeItem.awaitExistence("the Remove from Playlist context menu item", file: file, line: line)
        removeItem.tap()
    }
}

/// `ToastHost`'s transient confirmation, which lives above every tab and
/// every pushed screen — so it is its own screen object rather than a
/// property of whichever one raised it.
struct ToastScreen: Screen {
    let app: XCUIApplication

    /// The whole capsule, collapsed to one accessibility element. Read its
    /// `label` for the message.
    var message: XCUIElement {
        app.descendants(matching: .any)[A11yID.Toast.message]
    }

    /// Waits for a toast and returns what it said. Toasts self-dismiss after
    /// `ToastCenter.visibleDuration`, so a test that wants to read one has
    /// to look promptly — hence a short, explicit wait rather than the
    /// suite's default 15s.
    @discardableResult
    func awaitMessage(file: StaticString = #filePath, line: UInt = #line) -> String {
        message.awaitExistence("a confirmation toast", timeout: 5, file: file, line: line)
        return message.label
    }
}

/// `AddToPlaylistSheet` — the destination picker presented from
/// `AssetDetailScreen.openAddToPlaylist()`, plus its pushed "New Playlist"
/// form.
struct AddToPlaylistScreen: Screen {
    let app: XCUIApplication

    /// Always present, which is why it's what `awaitLoaded` waits on: the
    /// playlist rows below are absent whenever this user can edit none.
    var newPlaylistButton: XCUIElement { app.buttons[A11yID.AddToPlaylist.newPlaylistButton] }
    var emptyState: XCUIElement { app.staticTexts[A11yID.AddToPlaylist.emptyState] }
    var nameField: XCUIElement { app.textFields[A11yID.AddToPlaylist.nameField] }
    var visibilityToggle: XCUIElement { app.switches[A11yID.AddToPlaylist.visibilityToggle] }
    var createButton: XCUIElement { app.buttons[A11yID.AddToPlaylist.createButton] }

    /// Both confirmations are `.alert`s, not `confirmationDialog`s — the
    /// dialog form dropped its Cancel action inside this sheet, so
    /// `AddToPlaylistSheet` uses alerts to guarantee both buttons. Hence
    /// `app.alerts` rather than the `app.sheets` scoping
    /// `AssetDetailScreen.deleteConfirmButton` needs. The scoping itself is
    /// for the same reason either way: a bare `app.buttons[...]` subscript
    /// matches labels too, so an unscoped "Add" or "Create" lookup collides
    /// with the control that raised the dialog.
    var addConfirmButton: XCUIElement {
        app.alerts.buttons.matching(identifier: A11yID.AddToPlaylist.addConfirmButton).firstMatch
    }
    var addCancelButton: XCUIElement {
        app.alerts.buttons.matching(identifier: A11yID.AddToPlaylist.addCancelButton).firstMatch
    }
    var createConfirmButton: XCUIElement {
        app.alerts.buttons.matching(identifier: A11yID.AddToPlaylist.createConfirmButton).firstMatch
    }
    var createCancelButton: XCUIElement {
        app.alerts.buttons.matching(identifier: A11yID.AddToPlaylist.createCancelButton).firstMatch
    }

    func playlistRow(_ playlistID: String) -> XCUIElement {
        app.buttons[A11yID.AddToPlaylist.playlistRow(playlistID)]
    }

    func awaitLoaded(file: StaticString = #filePath, line: UInt = #line) {
        newPlaylistButton.awaitExistence("the Add to Playlist picker", file: file, line: line)
    }

    /// Picks an existing playlist, confirming if the sheet stops to ask.
    /// A single movie or episode is added straight away; a show or season
    /// raises a confirmation first (see
    /// `AddToPlaylistViewModel.requiresConfirmation`), so this handles both
    /// rather than making every caller know which it is.
    func choose(_ playlistID: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = playlistRow(playlistID)
        row.awaitExistence("playlist row \(playlistID)", file: file, line: line)
        row.tap()
        if addConfirmButton.waitForExistence(timeout: 2) {
            addConfirmButton.tap()
        }
    }

    /// Walks the whole create flow: open the form, type a name, tap Create,
    /// then confirm. Creating always confirms, whatever the target.
    func createPlaylist(named name: String, file: StaticString = #filePath, line: UInt = #line) {
        newPlaylistButton.awaitExistence("the New Playlist row", file: file, line: line)
        newPlaylistButton.tap()

        nameField.awaitExistence("the playlist name field", file: file, line: line)
        nameField.tap()
        nameField.typeText(name)

        createButton.awaitExistence("the Create button", file: file, line: line)
        createButton.awaitStillAfterTyping(keyboard: app.keyboards.firstMatch)
        createButton.tap()

        createConfirmButton.awaitExistence("the create confirmation", file: file, line: line)
        createConfirmButton.tap()
    }
}

// MARK: - Search

struct SearchScreen: Screen {
    let app: XCUIApplication

    var searchField: XCUIElement { app.searchFields.firstMatch }
    var emptyState: XCUIElement { app.descendants(matching: .any)[A11yID.Search.emptyState] }

    /// A result, addressed by the item it shows — search results carry the
    /// same `A11yID.Media.card(_:)` identifier as every other media tile.
    func result(_ itemID: String) -> XCUIElement {
        onScreenMatch(identifier: A11yID.Media.card(itemID), in: app)
    }

    func awaitLoaded(file: StaticString = #filePath, line: UInt = #line) {
        searchField.awaitExistence("the search field", file: file, line: line)
    }

    func search(for term: String, file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        searchField.tap()
        searchField.typeText(term)
    }
}

// MARK: - Player

struct PlayerScreen: Screen {
    let app: XCUIApplication

    /// There is no screen-root identifier for the player — see
    /// `A11yID.Player`'s note on why one cannot be applied here. The close
    /// button stands in: it exists only while the player is up, which is the
    /// same claim a root identifier would have made.
    var closeButton: XCUIElement { app.buttons[A11yID.Player.closeButton] }
    var title: XCUIElement { app.descendants(matching: .any)[A11yID.Player.title] }
    var playPauseButton: XCUIElement { app.buttons[A11yID.Player.playPauseButton] }
    var skipForwardButton: XCUIElement { app.buttons[A11yID.Player.skipForwardButton] }
    var skipBackwardButton: XCUIElement { app.buttons[A11yID.Player.skipBackwardButton] }
    var skipSegmentButton: XCUIElement { app.descendants(matching: .any)[A11yID.Player.skipSegmentButton] }
    /// VoiceOver-only, like `voiceOverControlsButton`.
    var skipSegmentDismissButton: XCUIElement { app.buttons[A11yID.Player.skipSegmentDismissButton] }
    /// VoiceOver-only: mounted under `-UITestSimulateVoiceOver`, whether or
    /// not the controls are showing.
    var voiceOverControlsButton: XCUIElement { app.buttons[A11yID.Player.voiceOverControlsButton] }
    var nextUpCard: XCUIElement { app.descendants(matching: .any)[A11yID.Player.nextUpCard] }
    var nextUpPlayNow: XCUIElement { app.buttons[A11yID.Player.nextUpPlayNow] }
    var nextUpCancel: XCUIElement { app.buttons[A11yID.Player.nextUpCancel] }
    var nextUpDeleteAndPlayNext: XCUIElement { app.buttons[A11yID.Player.nextUpDeleteAndPlayNext] }
    var scrubber: XCUIElement { app.descendants(matching: .any)[A11yID.Player.scrubber] }
    var elapsedLabel: XCUIElement { app.descendants(matching: .any)[A11yID.Player.elapsedLabel] }
    var remainingLabel: XCUIElement { app.descendants(matching: .any)[A11yID.Player.remainingLabel] }
    var tracksButton: XCUIElement { app.buttons[A11yID.Player.tracksButton] }
    var chaptersButton: XCUIElement { app.buttons[A11yID.Player.chaptersButton] }
    var chapterPicker: XCUIElement { app.descendants(matching: .any)[A11yID.Player.chapterPicker] }
    var statsButton: XCUIElement { app.buttons[A11yID.Player.statsButton] }
    var statsPageIndicator: XCUIElement { app.staticTexts[A11yID.Player.statsPageIndicator] }
    var rotationLockButton: XCUIElement { app.buttons[A11yID.Player.rotationLockButton] }
    /// Mounted only while the engine reports PiP possible (the
    /// `pictureInPicture` scenario).
    var pictureInPictureButton: XCUIElement { app.buttons[A11yID.Player.pictureInPictureButton] }
    var pictureInPictureOverlay: XCUIElement { app.descendants(matching: .any)[A11yID.Player.pictureInPictureOverlay] }
    var reconnectingLabel: XCUIElement { app.descendants(matching: .any)[A11yID.Player.reconnecting] }

    /// The value half of a stats row, keyed by its English label. Rows on
    /// every page resolve — see `A11yID.Player.statsValue(_:)`.
    func statsValue(_ rowLabel: String) -> XCUIElement {
        app.staticTexts[A11yID.Player.statsValue(rowLabel)]
    }

    /// The stats panel's Version value, present only for a title with more
    /// than one version (#289).
    var statsVersionValue: XCUIElement { app.staticTexts[A11yID.PlaybackStats.versionValue] }

    /// The close button appearing means the controls overlay is up and
    /// drivable, not merely that the cover presented. Launched with
    /// `-UITestDisableControlAutoHide`, so it will not fade back out.
    func awaitControls(file: StaticString = #filePath, line: UInt = #line) {
        closeButton.awaitExistence("the player's controls", file: file, line: line)
    }

    func close(file: StaticString = #filePath, line: UInt = #line) {
        awaitControls(file: file, line: line)
        closeButton.tap()
    }

    /// Drags the scrubber to its trailing edge, seeking to the very end. The
    /// fake engine then reports `.ended` on its next tick, as a real item
    /// playing out would.
    func scrubToEnd(file: StaticString = #filePath, line: UInt = #line) {
        scrubber.awaitExistence("the scrubber", file: file, line: line)
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: scrubber.coordinate(withNormalizedOffset: CGVector(dx: 1.0, dy: 0.5)))
    }

    /// One of the track picker's two root-page rows — "audio" or
    /// "subtitle" — which drills into that kind's leaf page.
    ///
    /// `.descendants(matching: .any)`, not `.buttons` — measured live,
    /// `navigationRow`'s `.accessibilityElement(children: .ignore)` reports
    /// as an `Other`, not a `Button`, with the real `Button` nested one
    /// level underneath carrying no identifier of its own (unlike
    /// `ChapterPickerOverlay`'s row, which explicitly adds `.isButton` via
    /// `.accessibilityAddTraits` and so reports as `Button` correctly).
    /// `.tap()` works on the found element regardless of its reported type.
    func trackNavigationRow(_ kind: String) -> XCUIElement {
        app.descendants(matching: .any)[A11yID.Player.trackNavigationRow(kind)]
    }

    /// A leaf page's own selectable row, addressed by `PlaybackTrack.id` —
    /// see `A11yID.Player.trackOption(_:_:)`'s doc comment for the id
    /// scheme, and `trackNavigationRow(_:)`'s doc comment just above
    /// for why this is `.descendants(matching: .any)` rather than
    /// `.buttons` — `selectionRow` has the identical `Other`-not-`Button`
    /// quirk. Both leaves use `PreviewPlaybackEngine`'s fixed, canned
    /// tracks (ids 0 and 1), not anything derived from
    /// `UITestFixtureLibrary`'s own `MediaSourceInfo` — the player never
    /// touches that; only `DownloadButton`'s own `playbackInfo` fetch does.
    func trackOption(_ kind: String, _ id: Int) -> XCUIElement {
        app.descendants(matching: .any)[A11yID.Player.trackOption(kind, id)]
    }

    var subtitleOffOption: XCUIElement { app.descendants(matching: .any)[A11yID.Player.subtitleOffOption] }
    var audioOffsetValue: XCUIElement { app.descendants(matching: .any)[A11yID.Player.audioOffsetValue] }
    var audioOffsetDecrease: XCUIElement { app.buttons[A11yID.Player.audioOffsetDecrease] }
    var audioOffsetIncrease: XCUIElement { app.buttons[A11yID.Player.audioOffsetIncrease] }
    var audioOffsetReset: XCUIElement { app.buttons[A11yID.Player.audioOffsetReset] }
    var audioOffsetBack: XCUIElement { app.descendants(matching: .any)[A11yID.Player.audioOffsetBack] }
    func audioOffsetScope(_ key: String) -> XCUIElement { app.buttons[A11yID.Player.audioOffsetScope(key)] }

    /// The top row's moon; its value reads "On" or "Off".
    var nightButton: XCUIElement { app.buttons[A11yID.Player.nightButton] }
    /// The Night panel's switches (value "1" or "0"). Tap a switch's own
    /// knob, `.switches.firstMatch`, as `ProfileJourneyTests` does: the
    /// row's centre is its label.
    var nightToggle: XCUIElement { app.switches[A11yID.Player.nightToggle] }
    var nightAudioToggle: XCUIElement { app.switches[A11yID.Player.nightAudio] }
    /// A level's value text ("60%"), or under VoiceOver its whole row, one
    /// adjustable element.
    var nightVolume: XCUIElement { app.descendants(matching: .any)[A11yID.Player.nightVolume] }
    var nightBrightness: XCUIElement { app.descendants(matching: .any)[A11yID.Player.nightBrightness] }
    /// `level` is `volume` or `brightness`; `control` `min`, `decrease`,
    /// `increase` or `max`.
    func nightControl(_ level: String, _ control: String) -> XCUIElement {
        app.buttons[A11yID.Player.nightControl(level, control)]
    }
    var nightScheduleSummary: XCUIElement { app.staticTexts[A11yID.Player.nightScheduleSummary] }
    /// The capsule saying the schedule switched Night Mode; its label is the
    /// message.
    var nightModeNotice: XCUIElement { app.descendants(matching: .any)[A11yID.Player.nightModeNotice] }

    /// The composited libass bitmap. Present only while an authored ASS
    /// track is selected AND libass has produced a frame, so its mere
    /// existence is the assertion; its `label` carries the cue text.
    var styledSubtitle: XCUIElement { app.descendants(matching: .any)[A11yID.Player.styledSubtitle] }

    /// `.firstMatch` because more than one plain cue can be on screen at once
    /// — a subscript that resolves to several raises rather than picking one.
    var plainSubtitle: XCUIElement {
        app.descendants(matching: .any).matching(identifier: A11yID.Player.plainSubtitle).firstMatch
    }

    /// A chapter picker row, addressed by `Chapter.index` (0-based).
    func chapterOption(_ index: Int) -> XCUIElement {
        app.buttons[A11yID.Player.chapterOption(index)]
    }

    // MARK: Episodes (#33)

    var episodesButton: XCUIElement { app.buttons[A11yID.Player.episodesButton] }
    var episodeList: XCUIElement { app.descendants(matching: .any)[A11yID.Player.episodeList] }
    var episodesRetry: XCUIElement { app.buttons[A11yID.Player.episodesRetry] }
    func episodeRow(_ id: String) -> XCUIElement { app.buttons[A11yID.Player.episodeRow(id)] }
    func episodeSeasonTab(_ index: Int) -> XCUIElement { app.buttons[A11yID.Player.episodeSeasonTab(index)] }

    /// Taps 40pt below the episode list, on the button row it hangs over,
    /// which its full-screen catcher covers in every pose. Never at a point
    /// of `app`'s frame: on the Duo's inner display held wide XCUITest
    /// reports it in the native portrait (`dismissVersionQuestion`), and a
    /// fixed point can land on a book-pose fold or tabletop's picture, which
    /// is outside the catcher (nightly, 2026-12-19: book, open, tabletop).
    func tapOutsideEpisodeList() {
        episodeList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 40)).tap()
    }
}

// MARK: - Asset detail (download)

extension AssetDetailScreen {
    /// `DownloadButton`'s one identifier, shared across every state
    /// (idle/resolving/downloading/downloaded) — see its doc comment.
    var downloadButton: XCUIElement { app.buttons[A11yID.AssetDetail.downloadButton] }

    /// Holds the Download button, which opens the advanced options sheet
    /// instead of starting a download.
    @discardableResult
    func openAdvancedDownloadOptions(file: StaticString = #filePath, line: UInt = #line) -> AdvancedDownloadOptionsScreen {
        downloadButton.awaitExistence("the Download button", file: file, line: line).press(forDuration: 1)
        let sheet = AdvancedDownloadOptionsScreen(app: app)
        sheet.downloadButton.awaitExistence("the advanced options sheet's Download", file: file, line: line)
        return sheet
    }

    /// Waits for the download button to reach its "Downloaded" state.
    ///
    /// Asserts on the *label* rather than existence, because the identifier
    /// is deliberately the same in every state — which also means a failure
    /// here can't distinguish "still downloading" from "failed and fell
    /// back to the idle icon", so the message names both. (Measured live:
    /// a download whose bytes fail `DownloadManager`'s duration validation
    /// lands in `.failed`, whose button label is the plain "Download" it
    /// started as — indistinguishable from never having been tapped.)
    func awaitDownloadCompletion(
        timeout: TimeInterval = UITestCase.defaultTimeout,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let downloaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS[c] %@", "Downloaded"),
            object: downloadButton
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [downloaded], timeout: timeout), .completed,
            "The download button never reached its Downloaded state — the download is either still in flight or failed.",
            file: file, line: line
        )
    }
}

// MARK: - Asset detail (season download)

extension AssetDetailScreen {
    /// `SeasonDownloadButton`, for the season the episode list shows.
    var seasonDownloadButton: XCUIElement { app.buttons[A11yID.AssetDetail.seasonDownloadButton] }

    /// One option of a season download's single version question
    /// ("Download Season in Which Version?"), by its label's position.
    /// Matched on the identifier alone, as `versionOption(_:)` is.
    func bulkVersionOption(_ index: Int) -> XCUIElement {
        app.buttons.matching(identifier: A11yID.Versions.bulkOption(index)).firstMatch
    }

    /// `BulkVersionChoiceSheet`'s Version menu for one episode.
    func bulkRowPicker(_ episodeID: String) -> XCUIElement {
        app.buttons.matching(identifier: A11yID.Versions.bulkRowPicker(episodeID)).firstMatch
    }

    var bulkDownloadButton: XCUIElement { app.buttons[A11yID.Versions.bulkDownloadButton] }
    var bulkCancelButton: XCUIElement { app.buttons[A11yID.Versions.bulkCancelButton] }

    /// Picks `versionID` in the per-episode sheet's row for `episodeID`.
    func selectBulkVersion(
        episodeID: String, versionID: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        bulkRowPicker(episodeID).awaitExistence("\(episodeID)'s Version menu", file: file, line: line).tap()
        app.buttons[A11yID.Versions.bulkRowOption(episodeID, versionID)]
            .awaitExistence("the \(versionID) option", file: file, line: line).tap()
    }

    /// Switches the episode list to `seasonID` through the season menu.
    func selectSeason(_ seasonID: String, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons[A11yID.AssetDetail.seasonPicker]
            .awaitExistence("the season menu", file: file, line: line).tap()
        app.buttons[A11yID.AssetDetail.seasonOption(seasonID)]
            .awaitExistence("the menu's \(seasonID) option", file: file, line: line).tap()
    }

    /// Taps `seasonDownloadButton` and waits for every episode of the season
    /// to finish. Like `awaitDownloadCompletion`, it reads the label, the
    /// only thing that changes between the button's states.
    func downloadSeasonAndWait(
        timeout: TimeInterval = UITestCase.defaultTimeout,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        seasonDownloadButton.awaitExistence("the season's download button", file: file, line: line).tap()
        awaitSeasonDownloaded(timeout: timeout, file: file, line: line)
    }

    /// Waits for `seasonDownloadButton` to read Season Downloaded, once the
    /// download has been started (and any version question answered).
    func awaitSeasonDownloaded(
        timeout: TimeInterval = UITestCase.defaultTimeout,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let downloaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS[c] %@", "Season Downloaded"),
            object: seasonDownloadButton
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [downloaded], timeout: timeout), .completed,
            "The season's download button never reached Season Downloaded; its label is \"\(seasonDownloadButton.label)\".",
            file: file, line: line
        )
    }
}

// MARK: - Downloads

struct DownloadsScreen: Screen {
    let app: XCUIApplication

    var emptyState: XCUIElement { app.descendants(matching: .any)[A11yID.Downloads.emptyState] }
    var list: XCUIElement { app.descendants(matching: .any)[A11yID.Downloads.list] }
    var selectButton: XCUIElement { app.buttons[A11yID.Downloads.selectButton] }
    var cancelSelectionButton: XCUIElement { app.buttons[A11yID.Downloads.cancelSelectionButton] }
    var selectAllButton: XCUIElement { app.buttons[A11yID.Downloads.selectAllButton] }
    var deleteSelectedButton: XCUIElement { app.buttons[A11yID.Downloads.deleteSelectedButton] }

    /// A movie's (or lone episode's) row, in whichever layout rendered.
    func standaloneRow(itemID: String) -> XCUIElement {
        app.descendants(matching: .any)[A11yID.Downloads.row("standalone-\(itemID)")]
    }

    /// A show's row, grouping two or more of its downloaded episodes.
    func showRow(seriesID: String) -> XCUIElement {
        app.descendants(matching: .any)[A11yID.Downloads.row("show-\(seriesID)")]
    }

    /// A season row on a downloaded show's page.
    func seasonRow(seasonID: String) -> XCUIElement {
        app.descendants(matching: .any)[A11yID.Downloads.seasonRow(seasonID)]
    }

    /// An episode row (or tile) on a downloaded show's or season's page.
    func episodeRow(itemID: String) -> XCUIElement {
        app.descendants(matching: .any)[A11yID.Downloads.episodeRow(itemID)]
    }

    /// A downloaded title's About/Cast & Crew/Details segment, by
    /// `A11yID.Downloads.tab(_:)`'s name.
    func detailTab(_ name: String) -> XCUIElement { app.buttons[A11yID.Downloads.tab(name)] }

    /// The downloaded title's Details tab's Version value (#289).
    var detailsVersionValue: XCUIElement { app.staticTexts[A11yID.Downloads.detailsVersionValue] }

    /// Selects every row and deletes them, confirming the dialog.
    ///
    /// `app.buttons["Delete"]` for the confirmation dialog's own destructive
    /// button, not an `A11yID` constant — it carries no explicit identifier
    /// of its own, and nothing else on screen at that moment is labeled
    /// bare "Delete": `deleteSelectedButton`'s own accessibility *label* is
    /// "Delete Selected Downloads" (an icon-only button, see
    /// `DownloadsSelectionToolbar`), and the per-row swipe action that
    /// also says "Delete" only exists outside selection mode, which this
    /// method never leaves.
    func deleteAllRows(file: StaticString = #filePath, line: UInt = #line) {
        selectButton.awaitExistence("the Downloads selection-mode button", file: file, line: line)
        selectButton.tap()
        selectAllButton.awaitExistence("the Select All button", file: file, line: line)
        selectAllButton.tap()
        deleteSelectedButton.tap()
        let confirm = app.buttons["Delete"]
        confirm.awaitExistence("the delete confirmation dialog's Delete button", file: file, line: line)
        confirm.tap()
    }
}

// MARK: - Profile

/// Approving another device's code (`QuickConnectApprovalView`), pushed from
/// the account details.
struct QuickConnectApprovalScreen: Screen {
    let app: XCUIApplication

    var instructions: XCUIElement { app.staticTexts[A11yID.QuickConnectApproval.instructions] }
    var codeField: XCUIElement { app.textFields[A11yID.QuickConnectApproval.codeField] }
    var authorizeButton: XCUIElement { app.buttons[A11yID.QuickConnectApproval.authorizeButton] }
    var errorMessage: XCUIElement { app.descendants(matching: .any)[A11yID.QuickConnectApproval.errorMessage] }
    var successMessage: XCUIElement { app.descendants(matching: .any)[A11yID.QuickConnectApproval.successMessage] }
    var doneButton: XCUIElement { app.buttons[A11yID.QuickConnectApproval.doneButton] }

    /// Replaces whatever is in the field with `code`, whose sixth digit
    /// submits it: there's no Authorize to tap, so every journey through here
    /// checks that (TQ-20). The field takes focus on appear, but is tapped
    /// anyway so a retry after an error doesn't depend on that.
    func authorize(code: String, file: StaticString = #filePath, line: UInt = #line) {
        codeField.tap()
        if let current = codeField.value as? String, !current.isEmpty, current != codeField.placeholderValue {
            codeField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        codeField.typeText(code)
    }
}

/// Profile on both layouts. iPhone shows every section in one scrolling
/// list; iPad shows a sidebar of panes (`ProfileSettingsPane`), so a row
/// outside the account card is reached by first opening its pane
/// (`openPlaybackSettings()`), then scrolling as on iPhone. The account card
/// is a sidebar destination in its own right on both layouts (see
/// `ProfileView.sidebar`), so it needs no such step.
struct ProfileScreen: Screen {
    let app: XCUIApplication

    /// A `Button` on iPhone (`ProfileView.accountCard`), a selectable
    /// `List` row on iPad (`ProfileView.sidebar`) — both carry the same
    /// identifier, so this doesn't need to know which rendered.
    var accountCard: XCUIElement { app.descendants(matching: .any)[A11yID.Profile.accountCard] }

    func awaitLoaded(file: StaticString = #filePath, line: UInt = #line) {
        accountCard.awaitExistence("the Profile account card", file: file, line: line)
    }

    /// Whether `ProfileView` is in its split layout, which it takes when both
    /// size classes are regular and it's at least 700pt wide
    /// (`SettingsLayout.usesSplitLayout`). The runner can't read the app's
    /// size classes, so both sides of the window at least 600pt stand in for
    /// them: true on every iPad and on an iPhone Duo's inner display held
    /// wide (951 by 669pt), false held tall (669pt wide), on every other
    /// iPhone either way up and on the closed Duo (466 by 678pt). Not the
    /// idiom: the Duo's inner display splits as an iPhone.
    var usesSplitLayout: Bool {
        let frame = app.windows.firstMatch.frame
        return min(frame.width, frame.height) >= 600 && frame.width >= 700
    }

    /// Selects the split layout's Playback pane, where its rows and Spatial
    /// Audio live. Nothing to do in the one-list layout, which has them all.
    /// Keyed on the window (`usesSplitLayout`): checking for the row instead
    /// raced the sidebar's first layout.
    func openPlaybackSettings(file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        guard usesSplitLayout else { return }
        let pane = app.descendants(matching: .any).matching(identifier: A11yID.Profile.playbackPane).firstMatch
        pane.awaitExistence("the Playback pane", file: file, line: line)
        pane.tap()
    }

    /// Scrolls the settings list (the split layout's detail pane) up by about
    /// half a screen.
    ///
    /// Never `app.swipeUp()`, which starts at the window's centre: on the Duo
    /// that's on the fold, between the split's columns in book pose and across
    /// the one list in tabletop, and it scrolled nothing (eight swipes left
    /// the list at its top, v1.2.0-beta.6). So this starts below the centre,
    /// in the detail column, and clear of a row's trailing stepper or switch.
    func scrollSettings() {
        let window = app.windows.firstMatch
        let dx = usesSplitLayout ? 0.72 : 0.5
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.7))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.2))
        start.press(forDuration: 0.1, thenDragTo: end)
    }

    /// Opens `AccountDetailsContent` — a sheet on iPhone, a detail pane on
    /// iPad — where sign-out/change-server live.
    func openAccountDetails(file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        accountCard.tap()
    }

    /// Taps Sign Out, then the confirmation dialog's own Sign Out button.
    ///
    /// `app.sheets.buttons["Sign Out"]`, not an `A11yID` constant, for the
    /// dialog's button. A bare `app.buttons["Sign Out"]` is ambiguous —
    /// measured live, XCUITest's bracket subscript matches an element
    /// whose *label* equals the string just as readily as one whose
    /// `identifier` does, so it still finds both the confirmation dialog's
    /// own button *and* the row that triggered it (which keeps its label
    /// "Sign Out" even once `A11yID.Profile.signOutButton` is its
    /// `identifier`). `.sheets` scopes to the dialog's own container,
    /// which the triggering row sits outside of.
    func signOut(file: StaticString = #filePath, line: UInt = #line) {
        openAccountDetails(file: file, line: line)
        let trigger = app.buttons[A11yID.Profile.signOutButton]
        trigger.awaitExistence("the Sign Out row", file: file, line: line)
        trigger.tap()
        let confirm = app.sheets.buttons["Sign Out"]
        confirm.awaitExistence("the sign-out confirmation dialog", file: file, line: line)
        confirm.tap()
    }

    var quickConnectRow: XCUIElement { app.buttons[A11yID.Profile.quickConnectRow] }

    /// The account details' Certificate row, present only with a stored trust.
    var certificateRow: XCUIElement { app.descendants(matching: .any)[A11yID.Profile.certificateRow] }

    /// Opens the account details and pushes Quick Connect from them.
    @discardableResult
    func openQuickConnect(file: StaticString = #filePath, line: UInt = #line) -> QuickConnectApprovalScreen {
        openAccountDetails(file: file, line: line)
        quickConnectRow.awaitExistence("the Quick Connect row", file: file, line: line)
        quickConnectRow.tap()
        let screen = QuickConnectApprovalScreen(app: app)
        screen.codeField.awaitExistence("the Quick Connect code field", file: file, line: line)
        return screen
    }

    /// Taps Change Server, then the confirmation dialog's own Change Server
    /// button. See `signOut()`'s doc comment for why the dialog button is
    /// scoped to `.sheets` rather than queried as a bare `app.buttons[...]`.
    func changeServer(file: StaticString = #filePath, line: UInt = #line) {
        openAccountDetails(file: file, line: line)
        let trigger = app.buttons[A11yID.Profile.changeServerButton]
        trigger.awaitExistence("the Change Server row", file: file, line: line)
        trigger.tap()
        let confirm = app.sheets.buttons["Change Server"]
        confirm.awaitExistence("the change-server confirmation dialog", file: file, line: line)
        confirm.tap()
    }

    /// Opens Downloads settings: the Downloads row on the one list, the
    /// Downloads pane in the split layout, whose root it is.
    @discardableResult
    func openDownloadsSettings(file: StaticString = #filePath, line: UInt = #line) -> DownloadsSettingsScreen {
        awaitLoaded(file: file, line: line)
        if usesSplitLayout {
            selectPane(A11yID.Profile.downloadsPane, file: file, line: line)
        } else {
            tapRow(A11yID.Profile.downloadsSettingsLink, file: file, line: line)
        }
        let screen = DownloadsSettingsScreen(app: app)
        screen.resolutionPicker.awaitExistence("Downloads settings' Resolution picker", file: file, line: line)
        return screen
    }

    /// Opens License or Privacy Policy (`link` is its row's identifier),
    /// from the About pane in the split layout.
    func openAboutPage(_ link: String, file: StaticString = #filePath, line: UInt = #line) {
        awaitLoaded(file: file, line: line)
        if usesSplitLayout { selectPane(A11yID.Profile.aboutPane, file: file, line: line) }
        tapRow(link, file: file, line: line)
    }

    private func selectPane(_ pane: String, file: StaticString, line: UInt) {
        let row = app.descendants(matching: .any).matching(identifier: pane).firstMatch
        row.awaitExistence("the \(pane) pane", file: file, line: line)
        row.tap()
    }

    /// Scrolls the settings list until the row is hittable, then taps it.
    /// Scrolling first: the list makes a row only once it's near the screen.
    private func tapRow(_ identifier: String, file: StaticString, line: UInt) {
        let row = app.buttons[identifier]
        for _ in 0..<8 where !(row.exists && row.isHittable) { scrollSettings() }
        row.awaitExistence("the \(identifier) row", file: file, line: line)
        row.tap()
    }
}

/// Profile → Downloads (`DownloadsSettingsView`).
struct DownloadsSettingsScreen: Screen {
    let app: XCUIApplication

    var resolutionPicker: XCUIElement { app.buttons[A11yID.DownloadsSettings.resolutionPicker] }
    var qualityPicker: XCUIElement { app.buttons[A11yID.DownloadsSettings.qualityPicker] }
    var simultaneousSlider: XCUIElement { app.sliders[A11yID.DownloadsSettings.simultaneousSlider] }
    var wifiOnlyToggle: XCUIElement { app.switches[A11yID.DownloadsSettings.wifiOnlyToggle] }
    var advancedLink: XCUIElement { app.buttons[A11yID.Profile.qualityLadderLink] }

    /// What the Quality picker shows: its label and value together, since
    /// the menu-style picker puts the choice in one or the other by OS.
    var qualityReading: String {
        "\(qualityPicker.label)|\(qualityPicker.value as? String ?? "")"
    }

    /// Pushes the quality ladder from the Advanced row.
    @discardableResult
    func openQualityLadder(file: StaticString = #filePath, line: UInt = #line) -> QualityLadderScreen {
        advancedLink.awaitExistence("the Advanced row", file: file, line: line).tap()
        let screen = QualityLadderScreen(app: app)
        screen.resetAll.awaitExistence("the ladder's Reset All", file: file, line: line)
        return screen
    }
}

/// Downloads → Advanced (`DownloadsQualityLadderView`).
struct QualityLadderScreen: Screen {
    let app: XCUIApplication

    var resetAll: XCUIElement { app.buttons[A11yID.DownloadsSettings.ladderResetAll] }
    /// The dialog's button. `firstMatch`: the iPhone's dialog reports it twice.
    var resetAllConfirm: XCUIElement {
        app.buttons.matching(identifier: A11yID.DownloadsSettings.ladderResetAllConfirm).firstMatch
    }

    /// The device's default resolution (`DownloadResolution.deviceClassDefault`:
    /// 1080p on an iPad, 720p on an iPhone, the Duo included), whose cells
    /// set what Downloads settings' Quality shows.
    static var defaultResolution: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "hd1080p" : "hd720p"
    }

    /// A cell's field, scrolled into view: the list makes a section only
    /// once it's near the screen, and 720p is the third.
    func revealField(_ resolution: String, _ preset: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let cell = field(resolution, preset)
        for _ in 0..<6 where !(cell.exists && cell.isHittable) { ProfileScreen(app: app).scrollSettings() }
        return cell.awaitExistence("the \(resolution) \(preset) cell", file: file, line: line)
    }

    /// Replaces a cell's digits with `kbps`. Taps at the field's trailing
    /// edge, where its right-aligned digits end: a tap at its centre put the
    /// cursor before them, so the deletes removed nothing.
    func type(_ kbps: String, into field: XCUIElement) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let existing = (field.value as? String)?.count ?? 0
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing) + kbps)
    }

    /// Closes the iPad's number-pad popover, whose first outside tap does
    /// nothing else (TQ-20), by tapping the row left of `field`, where its
    /// labels are. Harmless on an iPhone, where the docked pad stays up
    /// and the bar's buttons stay reachable above it.
    func dismissNumberPad(from field: XCUIElement) {
        field.coordinate(withNormalizedOffset: CGVector(dx: -1.5, dy: 0.5)).tap()
    }

    func field(_ resolution: String, _ preset: String) -> XCUIElement {
        app.textFields[A11yID.DownloadsSettings.ladderField(resolution, preset)]
    }

    func resetButton(_ resolution: String, _ preset: String) -> XCUIElement {
        app.buttons[A11yID.DownloadsSettings.ladderReset(resolution, preset)]
    }
}

/// The sheet a long press on the detail page's Download button opens
/// (`AdvancedDownloadOptionsView`).
struct AdvancedDownloadOptionsScreen: Screen {
    let app: XCUIApplication

    /// Shown only for a title with two or more versions (#289).
    var versionPicker: XCUIElement { app.buttons[A11yID.AdvancedDownloadOptions.versionPicker] }
    var resolutionPicker: XCUIElement { app.buttons[A11yID.AdvancedDownloadOptions.resolutionPicker] }
    var qualityPicker: XCUIElement { app.buttons[A11yID.AdvancedDownloadOptions.qualityPicker] }
    var estimatedSize: XCUIElement { app.staticTexts[A11yID.AdvancedDownloadOptions.estimatedSize] }
    var downloadButton: XCUIElement { app.buttons[A11yID.AdvancedDownloadOptions.downloadButton] }
    var cancelButton: XCUIElement { app.buttons[A11yID.AdvancedDownloadOptions.cancelButton] }

    /// Picks a Version from the picker's menu, by its source id.
    func selectVersion(_ mediaSourceID: String, file: StaticString = #filePath, line: UInt = #line) {
        versionPicker.awaitExistence("the sheet's Version picker", file: file, line: line).tap()
        app.buttons[A11yID.AdvancedDownloadOptions.versionOption(mediaSourceID)]
            .awaitExistence("the \(mediaSourceID) option", file: file, line: line).tap()
    }

    /// Picks a Quality from the picker's menu.
    func selectQuality(_ preset: String, file: StaticString = #filePath, line: UInt = #line) {
        qualityPicker.awaitExistence("the sheet's Quality picker", file: file, line: line).tap()
        app.buttons[A11yID.AdvancedDownloadOptions.qualityOption(preset)]
            .awaitExistence("the \(preset) option", file: file, line: line).tap()
    }
}
