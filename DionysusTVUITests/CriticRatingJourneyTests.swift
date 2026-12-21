import XCTest

/// The critics score in the detail header (#79). Fixtures: movie 1 is
/// fresh (94%), movie 2 rotten (42%), movie 3 has no critics score and an
/// audience score of 85, which is hidden. A score's identifier names the
/// icon drawn. Profile's picker is `ProfileJourneyTests`'.
final class CriticRatingJourneyTests: TVUITestCase {
    private func launchSignedIn(_ extraArguments: [String] = []) -> XCUIApplication {
        let app = launch(scenario: "standard", seedSession: true, extraArguments: extraArguments)
        XCTAssertTrue(app.buttons[A11yID.TV.Main.heroPlay].waitForExistence(timeout: 10))
        return app
    }

    private func openPage(_ index: Int, _ app: XCUIApplication) {
        app.open(URL(string: "dionysus://item/\(UITestFixtureIdentity.movieID(index))")!)
        XCTAssertTrue(waitForFocus(app.buttons[A11yID.TV.Detail.play], timeout: 10), "movie \(index)'s page")
    }

    private func element(_ identifier: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func test_criticScore_freshAndRotten() {
        let app = launchSignedIn()
        openPage(1, app)
        XCTAssertTrue(element(A11yID.Rating.critic("tomatoFresh"), app).waitForExistence(timeout: 5), "the fresh tomato")
        XCTAssertTrue(element(A11yID.Rating.audience, app).exists, "the audience score")
        openPage(2, app)
        XCTAssertTrue(element(A11yID.Rating.critic("tomatoRotten"), app).waitForExistence(timeout: 5), "the splat")
    }

    func test_criticScore_absentAndAudienceGuard() {
        let app = launchSignedIn()
        openPage(3, app)
        let anyCritic = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", A11yID.Rating.criticPrefix)).firstMatch
        XCTAssertFalse(anyCritic.exists, "movie 3 has no critics score")
        XCTAssertFalse(element(A11yID.Rating.audience, app).exists, "an audience score of 85 isn't out of 10")
    }

    func test_criticScore_genericSetting() {
        let app = launchSignedIn(["-criticRatingIcon", "generic"])
        openPage(1, app)
        XCTAssertTrue(element(A11yID.Rating.critic("favourable"), app).waitForExistence(timeout: 5), "the thumbs up")
    }
}
