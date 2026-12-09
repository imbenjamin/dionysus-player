import XCTest
@testable import Dionysus

/// The trailer fixtures the trailer journeys stand on (#34): one movie with a
/// trailer file (and a link, so "the file wins" shows end to end), one with a
/// YouTube link only, and the file itself, playable like any item.
final class UITestStubTrailerTests: XCTestCase {
    func test_localTrailers_listTheFileForItsMovieAndSeasonOne() {
        let fileMovie = UITestFixtureIdentity.trailerFileMovieID
        XCTAssertEqual(
            UITestStubURLProtocol.localTrailers(forPath: "/Items/\(fileMovie)/LocalTrailers").map(\.id),
            [UITestFixtureIdentity.trailerFileID])
        XCTAssertEqual(
            UITestStubURLProtocol.localTrailers(forPath: "/Items/\(UITestFixtureIdentity.youTubeTrailerMovieID)/LocalTrailers"), [])
        XCTAssertEqual(UITestStubURLProtocol.localTrailers(forPath: "/Items/\(UITestFixtureIdentity.primaryMovieID)/LocalTrailers"), [])
        // `.showTrailers` gives Season 1 a file; asked only when its count says so.
        XCTAssertEqual(
            UITestStubURLProtocol.localTrailers(forPath: "/Items/season-1/LocalTrailers").map(\.id),
            [UITestFixtureIdentity.trailerFileID])
    }

    func test_trailerFileIsAnAddressablePlayableItem() {
        let trailer = UITestFixtureLibrary.allItems[UITestFixtureIdentity.trailerFileID]
        XCTAssertNotNil(trailer)
        XCTAssertFalse(UITestStubURLProtocol.playbackInfo(
            forPath: "/Items/\(UITestFixtureIdentity.trailerFileID)/PlaybackInfo", mediaSourceID: nil, scenario: .standard
        ).mediaSources?.isEmpty ?? true)
    }

    func test_onlyTheTwoTrailerMoviesCarryTrailerFields() {
        let items = UITestFixtureLibrary.allItems
        let fileMovie = items[UITestFixtureIdentity.trailerFileMovieID]
        XCTAssertEqual(fileMovie?.localTrailerCount, 1)
        XCTAssertNotNil(fileMovie?.remoteTrailers?.first)
        let youTubeMovie = items[UITestFixtureIdentity.youTubeTrailerMovieID]
        XCTAssertNil(youTubeMovie?.localTrailerCount)
        XCTAssertEqual(youTubeMovie?.remoteTrailers?.first?.url, "https://www.youtube.com/watch?v=Kv6apbWxb5M")
        let others = items.values.filter {
            $0.id != UITestFixtureIdentity.trailerFileMovieID && $0.id != UITestFixtureIdentity.youTubeTrailerMovieID
        }
        XCTAssertTrue(others.allSatisfy { $0.localTrailerCount == nil && $0.remoteTrailers == nil })
    }
}
