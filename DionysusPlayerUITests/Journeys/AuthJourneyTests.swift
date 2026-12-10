import XCTest

/// Deeper coverage of the welcome → `.serverSetup` → `.login` → `.main`
/// journey than `SmokeJourneyTests.testFirstRunSetupAndSignIn` exercises —
/// that one test stays a single happy path on purpose (fast PR feedback); the
/// error and backtrack branches belong here instead, in the full plan only.
final class AuthJourneyTests: UITestCase {
    // MARK: - Welcome

    /// A first launch opens on the welcome, and "Get Started" leads to server
    /// setup — where a scan has already started by itself.
    func testFirstLaunchWelcomesThenFindsServers() {
        launch(signedIn: false, skipsWelcome: false)

        let welcome = WelcomeScreen(app: app)
        welcome.awaitLoaded()
        XCTAssertTrue(welcome.jellyfinLink.exists, "The welcome should say what Jellyfin is, for anyone without a server.")
        welcome.getStarted()

        ServerSetupScreen(app: app).scanForStubServer()
    }

    /// Once past, the welcome stays past: a relaunch still in server setup
    /// goes straight there.
    func testWelcomeIsShownOnlyOnce() {
        launch(signedIn: false, skipsWelcome: false)
        WelcomeScreen(app: app).getStarted()
        ServerSetupScreen(app: app).awaitLoaded()
        app.terminate()

        launch(signedIn: false, resetsState: false, skipsWelcome: false)
        ServerSetupScreen(app: app).awaitLoaded()
        XCTAssertFalse(WelcomeScreen(app: app).getStartedButton.exists)
    }

    // MARK: - Server setup

    /// `ServerConfiguration.parse` rejects this before any request goes out
    /// — a bare scheme has no host — so this exercises client-side
    /// validation, not the stub.
    func testInvalidServerAddressShowsAnError() {
        launch(signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.connect(to: "http://")

        serverSetup.errorMessage.awaitExistence("the server setup error message")
    }

    /// A server found while the scan is still running is listed at once, and
    /// the screen still says it's searching — then stops saying so once the
    /// scan is done.
    func testServersFoundMidScanShowTheScanIsStillRunning() {
        launch(scenario: "slowScan", signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.scanForStubServer()
        serverSetup.scanningIndicator.awaitExistence("the still-searching indicator")
        XCTAssertFalse(serverSetup.scanButton.exists, "Scan Again shouldn't be offered mid-scan.")
    }

    func testTheSearchingIndicatorGoesOnceTheScanFinishes() {
        launch(signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.scanForStubServer()
        serverSetup.scanButton.awaitExistence("the Scan Again button")
        XCTAssertFalse(serverSetup.scanningIndicator.exists)
    }

    /// Picking the server the arrival scan found connects exactly as typing
    /// its address would — through the stub's `/System/Info/Public` — landing
    /// on sign-in with no typing at all.
    func testPickingAScannedServerReachesLogin() {
        launch(signedIn: false)

        ServerSetupScreen(app: app).scanForStubServer().tap()

        LoginScreen(app: app).awaitLoaded()
    }

    /// A discovered HTTPS server whose certificate fails (the stub rejects every
    /// `https://` request it holds no trust for) but which answers over HTTP:
    /// past the trust offer's Use Unencrypted HTTP, it asks before connecting
    /// unencrypted, and accepting lands on sign-in.
    func testAcceptingTheHTTPFallbackForAnUnverifiableServerReachesLogin() {
        launch(signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.chooseUnencryptedHTTP()

        serverSetup.insecureFallbackConfirmButton.awaitExistence("the connect-over-HTTP button")
        serverSetup.insecureFallbackConfirmButton.tap()

        LoginScreen(app: app).awaitLoaded()
    }

    /// With nothing on the default HTTP port, the fallback asks which port the
    /// server's HTTP is on, then offers the same confirmation for that port.
    /// Try Port is tapped once the keyboard is back: on the iPad a number-pad
    /// popover would spend that one tap closing itself (#438).
    func testHTTPFallbackAsksForTheHTTPPortWhenTheDefaultIsSilent() {
        launch(scenario: "customHTTPPort", signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.chooseUnencryptedHTTP()

        serverSetup.httpPortField.awaitExistence("the HTTP port field")
        serverSetup.httpPortField.tap()
        serverSetup.httpPortField.typeText("8097")
        serverSetup.httpPortConfirmButton.awaitStillAfterTyping(keyboard: app.keyboards.firstMatch)
        serverSetup.httpPortConfirmButton.tap()

        serverSetup.insecureFallbackConfirmButton.awaitExistence("the connect-over-HTTP button")
        serverSetup.insecureFallbackConfirmButton.tap()

        LoginScreen(app: app).awaitLoaded()
    }

    /// Cancelling the same prompt stays on server setup, explained, with the
    /// scan results still there to pick another.
    func testCancellingTheHTTPFallbackStaysOnServerSetup() {
        launch(signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.chooseUnencryptedHTTP()

        serverSetup.insecureFallbackCancelButton.awaitExistence("the cancel button")
        serverSetup.insecureFallbackCancelButton.tap()

        serverSetup.errorMessage.awaitExistence("the certificate explanation")
        XCTAssertTrue(
            serverSetup.discoveredServer(UITestFixtureIdentity.discoveredServerID).exists,
            "The other scan results should still be there to pick from."
        )
    }

    // MARK: - Certificate trust (#466)

    /// A discovered server's self-signed certificate is offered for trust,
    /// with its details (the fingerprint among them); trusting it connects
    /// over HTTPS and lands on sign-in.
    func testTrustingASelfSignedCertificateReachesLogin() {
        launch(scenario: "selfSignedCertificate", signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.openCertificateTrustOffer()
        serverSetup.certificateTrustFingerprint.awaitExistence("the fingerprint row")
        XCTAssertTrue(
            (serverSetup.certificateTrustFingerprint.value as? String)?.isEmpty == false,
            "The fingerprint row should carry the fingerprint."
        )
        XCTAssertTrue(serverSetup.certificateTrustHTTPButton.exists, "A discovered server can still fall back to HTTP.")
        serverSetup.certificateTrustButton.tap()

        LoginScreen(app: app).awaitLoaded()
    }

    /// A certificate valid for another name says which.
    func testNameMismatchOfferNamesTheDomain() {
        launch(scenario: "nameMismatchCertificate", signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.openCertificateTrustOffer()
        let reason = serverSetup.certificateTrustReason
        reason.awaitExistence("the reason the certificate fails")
        // The name is the certificate's, not localized copy.
        XCTAssertTrue(
            reason.label.contains(UITestFixtureIdentity.nameMismatchCertificateName),
            "The reason should name \(UITestFixtureIdentity.nameMismatchCertificateName), got \(reason.label)."
        )
    }

    /// Use Unencrypted HTTP leads into today's fallback unchanged: its
    /// confirmation, then sign-in.
    func testDiscoveredServerStillOffersUnencryptedHTTP() {
        launch(scenario: "selfSignedCertificate", signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.chooseUnencryptedHTTP()
        serverSetup.insecureFallbackConfirmButton.awaitExistence("the connect-over-HTTP button")
        serverSetup.insecureFallbackConfirmButton.tap()

        LoginScreen(app: app).awaitLoaded()
    }

    /// Cancel closes the offer and stays on server setup, explained, with the
    /// scan results still there.
    func testCancellingTheTrustOfferStaysOnServerSetup() {
        launch(scenario: "selfSignedCertificate", signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.openCertificateTrustOffer()
        serverSetup.certificateTrustCancelButton.tap()

        XCTAssertTrue(
            serverSetup.certificateTrustButton.waitForNonExistence(timeout: UITestCase.defaultTimeout),
            "Cancel should close the offer."
        )
        serverSetup.errorMessage.awaitExistence("the certificate explanation")
        XCTAssertTrue(serverSetup.discoveredServer(UITestFixtureIdentity.discoveredServerID).exists)
        XCTAssertFalse(LoginScreen(app: app).fixtureUserTile.exists, "Not connected")
    }

    /// The HTTPS toggle decides how a bare address is connected to, so it has
    /// to stay reachable while one is typed. It lives in the address sheet
    /// with the field, and the sheet rises above the keyboard.
    ///
    /// Needs the software keyboard; a simulator with "Connect Hardware
    /// Keyboard" on never shows one, so the test skips rather than passing on
    /// nothing.
    func testTheHTTPSToggleStaysAboveTheKeyboardWhileTyping() throws {
        launch(signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.openAddressSheet()
        serverSetup.addressField.tap()

        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 5) else {
            throw XCTSkip("No software keyboard on this simulator.")
        }

        let toggle = serverSetup.httpsToggle
        let clear = NSPredicate { _, _ in toggle.exists && toggle.frame.maxY <= keyboard.frame.minY }
        let settled = XCTNSPredicateExpectation(predicate: clear, object: nil)
        XCTAssertEqual(
            XCTWaiter().wait(for: [settled], timeout: 5), .completed,
            "The HTTPS toggle (maxY \(toggle.frame.maxY)) should sit above the keyboard (minY \(keyboard.frame.minY))."
        )
        XCTAssertTrue(toggle.isHittable)
    }

    /// Cancelling the address sheet returns to the scan results.
    func testCancellingTheAddressSheetKeepsTheScanResults() {
        launch(signedIn: false)

        let serverSetup = ServerSetupScreen(app: app)
        serverSetup.scanForStubServer()
        serverSetup.openAddressSheet()
        serverSetup.addressSheetCancelButton.tap()

        XCTAssertTrue(
            serverSetup.addressField.waitForNonExistence(timeout: UITestCase.defaultTimeout),
            "Cancel should close the address sheet."
        )
        XCTAssertTrue(serverSetup.discoveredServer(UITestFixtureIdentity.discoveredServerID).exists)
    }

    // MARK: - Sign-in

    /// A user without a password signs in with one tap on their avatar.
    func testPasswordlessUserSignsInWithOneTap() {
        launch(signedIn: false)
        ServerSetupScreen(app: app).scanForStubServer().tap()

        let login = LoginScreen(app: app)
        login.awaitLoaded()
        login.userTile(UITestFixtureIdentity.passwordlessUserID).tap()

        HomeScreen(app: app).awaitLoaded()
    }

    /// The stub fails `/Users/AuthenticateByName` itself when the posted
    /// password doesn't match the fixture credential (see
    /// `UITestStubURLProtocol.suppliesTheFixturePassword`) — a real 401
    /// reaching `LoginViewModel`, not a client-side check.
    func testWrongPasswordShowsAnErrorAndKeepsTheUserChosen() {
        launch(signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        let login = LoginScreen(app: app)
        login.signIn(password: "definitely-wrong")

        login.errorMessage.awaitExistence("the login error message")
        XCTAssertTrue(login.passwordField.exists, "The password should still be asked for, for another try.")
    }

    /// The server's disclaimer shows under the grid, its `<br/>` turned into a
    /// line break rather than shown as markup.
    func testTheServersDisclaimerIsShownAsPlainText() {
        launch(signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        let login = LoginScreen(app: app)
        login.disclaimer.awaitExistence("the server's disclaimer")
        XCTAssertFalse(login.disclaimer.label.contains("<br"), "Markup should be stripped: \(login.disclaimer.label)")
    }

    /// On the open iPhone Duo the sign-in screen puts the fold between its
    /// header and its user picker, so no control sits on the crease: a tile
    /// straddled it in book and "Change Server" sat on it in tabletop
    /// (2026-10-31). Runs in the Duo legs' open, book and tabletop poses; the
    /// closed phone and other devices have no fold to keep clear of.
    func testSignInKeepsItsControlsOffTheDuoFold() throws {
        launch(signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        let login = LoginScreen(app: app)
        login.awaitLoaded()
        guard let fold = duoFoldBand() else {
            throw XCTSkip("Only the iPhone Duo's inner display has a fold.")
        }
        let controls = [
            login.fixtureUserTile,
            login.userTile(UITestFixtureIdentity.passwordlessUserID),
            login.otherUserButton,
            login.changeServerButton,
        ]
        // The split follows the fold, read a pass after the screen appears.
        let clear = NSPredicate { _, _ in controls.allSatisfy { $0.exists && !$0.frame.intersects(fold) } }
        let result = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: clear, object: nil)], timeout: Self.defaultTimeout)
        XCTAssertEqual(
            result, .completed,
            "No sign-in control should overlap the fold \(fold): \(controls.map { "\($0.identifier) \($0.frame)" })."
        )
    }

    /// On a phone held sideways, the pre-sign-in journey still turns upright:
    /// it's portrait-only on a phone-sized screen. The portrait lock now asks
    /// the scene to rotate only from sideways (`RotationLock.lockToPortrait`),
    /// so this guards the case that still needs the request. Skipped on iPad
    /// (not phone-sized, so never locked) and on the iPhone Duo, which
    /// `XCUIDevice` can't turn.
    func testOnboardingTurnsUprightOnASidewaysPhone() throws {
        try skipWhereXCUIDeviceCannotRotate()
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            throw XCTSkip("Onboarding is only portrait-locked on a phone-sized screen.")
        }
        let device = XCUIDevice.shared
        addTeardownBlock { @MainActor in device.orientation = .portrait }
        device.orientation = .landscapeLeft

        launch(signedIn: false)
        ServerSetupScreen(app: app).manualEntryButton.awaitExistence("server setup's Enter Address Manually button")

        let window = app.windows.firstMatch
        let upright = NSPredicate { _, _ in window.frame.height > window.frame.width }
        let result = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: upright, object: nil)], timeout: Self.defaultTimeout)
        XCTAssertEqual(result, .completed, "Server setup should be portrait on a sideways phone, but the window is \(window.frame.size).")
    }

    /// Someone the server doesn't list signs in by name from "Other".
    func testOtherUserSignsInByName() {
        launch(signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        let login = LoginScreen(app: app)
        login.openOtherUser()
        login.signInManually(username: UITestFixtureIdentity.username, password: UITestFixtureIdentity.password)

        HomeScreen(app: app).awaitLoaded()
    }

    /// Every user hidden from the login screen: a plain username and password
    /// form instead of an empty grid.
    func testHiddenUsersFallBackToTheSignInForm() {
        launch(scenario: "hiddenUsers", signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        let login = LoginScreen(app: app)
        login.signInManually(username: UITestFixtureIdentity.username, password: UITestFixtureIdentity.password)

        HomeScreen(app: app).awaitLoaded()
    }

    // MARK: - Quick Connect

    /// Quick Connect end to end: offered under "Other", the sheet shows the
    /// code the server issued, and once the stub approves it on the first poll
    /// the app signs in without a username or password ever being typed.
    func testQuickConnectSignsIn() {
        launch(signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        LoginScreen(app: app).openQuickConnect()

        QuickConnectScreen(app: app).awaitCode(UITestFixtureIdentity.quickConnectCode(1))
        HomeScreen(app: app).awaitLoaded()
    }

    /// A Quick Connect session has no password, so launch restores it by
    /// checking its token (`GET /Users/Me`) rather than signing in again. A
    /// relaunch that fell back to the password path would post an empty
    /// password, which the stub refuses, and land on sign-in instead.
    func testQuickConnectSessionSurvivesRelaunch() {
        testQuickConnectSignsIn()
        app.terminate()

        launch(signedIn: false, resetsState: false)
        HomeScreen(app: app).awaitLoaded()
    }

    /// An expired code (Jellyfin's 404, after 10 minutes) offers a new one,
    /// and the new one signs in.
    func testExpiredQuickConnectCodeCanBeReplaced() {
        launch(scenario: "quickConnectExpiring", signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        LoginScreen(app: app).openQuickConnect()

        let quickConnect = QuickConnectScreen(app: app)
        quickConnect.newCodeButton.awaitExistence("the Get New Code button")
        quickConnect.errorMessage.awaitExistence("the expiry message")
        quickConnect.newCodeButton.tap()

        quickConnect.awaitCode(UITestFixtureIdentity.quickConnectCode(2))
        HomeScreen(app: app).awaitLoaded()
    }

    /// Cancelling the sheet returns to the user grid, still signed out.
    func testCancellingQuickConnectReturnsToLogin() {
        launch(scenario: "quickConnectPending", signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        let login = LoginScreen(app: app)
        login.openQuickConnect()

        let quickConnect = QuickConnectScreen(app: app)
        quickConnect.awaitCode(UITestFixtureIdentity.quickConnectCode(1))
        quickConnect.cancelButton.tap()

        XCTAssertTrue(
            quickConnect.code.waitForNonExistence(timeout: UITestCase.defaultTimeout),
            "Cancel should close the Quick Connect sheet."
        )
        XCTAssertTrue(login.fixtureUserTile.exists, "Cancelling should leave the user grid on screen.")
    }

    /// A server with Quick Connect turned off gets no button for it.
    func testQuickConnectIsHiddenWhenTheServerDisablesIt() {
        launch(scenario: "quickConnectDisabled", signedIn: false)
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        let login = LoginScreen(app: app)
        login.openOtherUser()
        // The stub answers `/QuickConnect/Enabled` immediately, before the
        // grid this sheet was opened from had even appeared.
        XCTAssertFalse(
            login.quickConnectButton.waitForExistence(timeout: 3),
            "Sign-in shouldn't offer Quick Connect on a server that has it turned off."
        )
    }

    // MARK: - Backtracking

    /// "Change Server" discards the server configuration and returns to server
    /// setup — the backtrack `AppState.changeServer()` drives, reachable
    /// without ever having signed in — and never back to the welcome.
    func testChangingServerFromLoginReturnsToServerSetup() {
        launch(signedIn: false, skipsWelcome: false)
        WelcomeScreen(app: app).getStarted()
        ServerSetupScreen(app: app).connect(to: UITestFixtureIdentity.serverAddress)

        let login = LoginScreen(app: app)
        login.awaitLoaded()
        login.changeServerButton.tap()

        ServerSetupScreen(app: app).awaitLoaded()
        XCTAssertFalse(WelcomeScreen(app: app).getStartedButton.exists, "Changing server shouldn't replay the welcome.")
    }
}
