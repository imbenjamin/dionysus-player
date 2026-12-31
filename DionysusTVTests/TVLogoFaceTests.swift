import XCTest
@testable import Dionysus

/// What makes a detail page's logo crossfade: another logo or title, never
/// the same logo under a new access token.
@MainActor
final class TVLogoFaceTests: XCTestCase {
    private func face(token: String, tag: String = "t1", title: String = "Movie") -> TVLogoFace {
        let images = ImageURLBuilder(baseURL: URL(string: "http://h")!, accessToken: token)
        return TVLogoFace(url: images.url(itemID: "1", imageType: "Logo", tag: tag), title: title)
    }

    func test_aNewToken_keepsTheFadeID() {
        XCTAssertEqual(face(token: "a").fadeID, face(token: "b").fadeID)
    }

    func test_anotherLogoOrTitle_changesTheFadeID() {
        XCTAssertNotEqual(face(token: "a").fadeID, face(token: "a", tag: "t2").fadeID)
        XCTAssertNotEqual(face(token: "a").fadeID, face(token: "a", title: "Other").fadeID)
    }
}
