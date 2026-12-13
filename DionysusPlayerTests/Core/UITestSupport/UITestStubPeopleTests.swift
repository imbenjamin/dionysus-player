import XCTest
@testable import Dionysus

/// The people the person-page journeys stand on (#18): Mara Ellis with a bio,
/// dates, a place, movie credits and a guest role reached only through an
/// episode; Peter Vance with a name and nothing else.
final class UITestStubPeopleTests: XCTestCase {
    private func query(_ pairs: [String: String]) -> [URLQueryItem] {
        pairs.map { URLQueryItem(name: $0.key, value: $0.value) }
    }

    func test_peopleAreAddressable() {
        let mara = UITestFixtureLibrary.allItems[UITestFixtureIdentity.personWithBioID]
        XCTAssertEqual(mara?.type, .person)
        XCTAssertFalse(mara?.overview?.isEmpty ?? true)
        XCTAssertNotNil(mara?.premiereDate)
        XCTAssertEqual(mara?.productionLocations?.first, "Santiago, Chile")
        let peter = UITestFixtureLibrary.allItems[UITestFixtureIdentity.personWithoutBioID]
        XCTAssertEqual(peter?.type, .person)
        XCTAssertNil(peter?.overview)
        XCTAssertNil(peter?.premiereDate)
    }

    func test_personIdsFilter_returnsOnlyTheirTitles() {
        let id = UITestFixtureIdentity.personWithBioID
        let items = UITestStubURLProtocol.items(matching: query(["PersonIds": id, "IncludeItemTypes": "Movie,Series"]))
        XCTAssertFalse(items.isEmpty)
        XCTAssertTrue(items.allSatisfy { ($0.people ?? []).contains { $0.id == id } })
        // The guest role is on an episode only, so the show isn't listed directly.
        XCTAssertFalse(items.contains { $0.type == .series })
        let episodes = UITestStubURLProtocol.items(matching: query(["PersonIds": id, "IncludeItemTypes": "Episode"]))
        XCTAssertEqual(episodes.count, 1)
        XCTAssertEqual(episodes.first?.seriesId, UITestFixtureLibrary.seriesID)
    }

    func test_idsFilter_returnsExactlyThose() {
        let items = UITestStubURLProtocol.items(matching: query(["Ids": "\(UITestFixtureLibrary.seriesID),\(UITestFixtureIdentity.primaryMovieID)"]))
        XCTAssertEqual(Set(items.map(\.id)), [UITestFixtureLibrary.seriesID, UITestFixtureIdentity.primaryMovieID])
    }

    /// Not browsable: a library or search never lists a person.
    func test_peopleAreNotBrowsable() {
        XCTAssertFalse(UITestFixtureLibrary.browsableItems.contains { $0.type == .person })
    }
}
