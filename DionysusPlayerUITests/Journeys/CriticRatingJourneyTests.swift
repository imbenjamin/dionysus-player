import XCTest

/// The critics score beside the audience score (#79). Fixtures: movie 1 is
/// fresh (94%), movie 2 rotten (42%), movie 3 has no critics score and an
/// audience score of 85, which is a percentage and is hidden. A score's
/// identifier names the icon drawn, so fresh and rotten are told apart
/// without reading the localized label.
final class CriticRatingJourneyTests: UITestCase {
    private func openLink(_ path: String) {
        XCUIDevice.shared.system.open(URL(string: "dionysus://" + path)!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.buttons["Open"].waitForExistence(timeout: 2) { springboard.buttons["Open"].tap() }
    }

    private func open(_ itemID: String) {
        openLink("item/\(itemID)")
        AssetDetailScreen(app: app).awaitLoaded()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func test_criticScore_freshAndRotten() {
        launch()
        HomeScreen(app: app).awaitLoaded()

        open(UITestFixtureIdentity.movieID(1))
        element(A11yID.Rating.critic("tomatoFresh")).awaitExistence("movie 1's fresh tomato")
        element(A11yID.Rating.audience).awaitExistence("movie 1's audience score")

        open(UITestFixtureIdentity.movieID(2))
        element(A11yID.Rating.critic("tomatoRotten")).awaitExistence("movie 2's splat")
    }

    func test_criticScore_absentAndAudienceGuard() {
        launch()
        HomeScreen(app: app).awaitLoaded()
        open(UITestFixtureIdentity.movieID(3))
        AssetDetailScreen(app: app).playButton.awaitExistence("Play")
        let anyCritic = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", A11yID.Rating.criticPrefix)).firstMatch
        XCTAssertFalse(anyCritic.exists, "movie 3 has no critics score")
        XCTAssertFalse(element(A11yID.Rating.audience).exists, "an audience score of 85 isn't out of 10")
    }

    func test_criticScore_genericSetting() {
        launch(extraArguments: ["-criticRatingIcon", "generic"])
        HomeScreen(app: app).awaitLoaded()
        open(UITestFixtureIdentity.movieID(1))
        element(A11yID.Rating.critic("favourable")).awaitExistence("movie 1's thumbs up")
        open(UITestFixtureIdentity.movieID(2))
        element(A11yID.Rating.critic("unfavourable")).awaitExistence("movie 2's thumbs down")
    }

    /// Profile → Appearance → Critic Rating Icon redraws a page already open.
    func test_criticRatingIcon_pickerSwitchesOpenPage() {
        launch()
        HomeScreen(app: app).awaitLoaded()
        open(UITestFixtureIdentity.movieID(1))
        element(A11yID.Rating.critic("tomatoFresh")).awaitExistence("the fresh tomato before the change")

        openLink("profile/appearance")
        let picker = app.buttons[A11yID.Profile.criticRatingIcon]
        picker.awaitExistence("the Critic Rating Icon picker")
        picker.tap()
        let generic = element(A11yID.Profile.criticRatingIconOption("generic"))
        generic.awaitExistence("the Generic option")
        generic.tap()

        TabBar(app: app).home.tap()
        element(A11yID.Rating.critic("favourable")).awaitExistence("the thumbs up, on the page left open")
    }
}
