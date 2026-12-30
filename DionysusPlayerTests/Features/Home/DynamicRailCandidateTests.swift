import XCTest
@testable import Dionysus

/// `DynamicRailCandidate.railTitle` is pure formatting logic, cheap to pin
/// down directly — see `HomeViewModelTests` for the networking/discovery
/// side of Home's dynamic rails.
final class DynamicRailCandidateTests: XCTestCase {
    func test_railTitle_movieGenre() {
        XCTAssertEqual(DynamicRailCandidate.genre(kind: .movie, name: "Action").railTitle, "Action Movies")
    }

    func test_railTitle_showGenre() {
        XCTAssertEqual(DynamicRailCandidate.genre(kind: .series, name: "Documentary").railTitle, "Documentary Shows")
    }

    func test_railTitle_movieStudio() {
        XCTAssertEqual(DynamicRailCandidate.studio(kind: .movie, name: "Marvel Studios").railTitle, "Movies from Marvel Studios")
    }

    func test_railTitle_showStudio() {
        XCTAssertEqual(DynamicRailCandidate.studio(kind: .series, name: "HBO").railTitle, "Shows from HBO")
    }

    func test_railTitle_actor() {
        XCTAssertEqual(DynamicRailCandidate.actor(name: "Tom Hanks").railTitle, "Starring Tom Hanks")
    }

    func test_railTitle_director() {
        XCTAssertEqual(DynamicRailCandidate.director(name: "Christopher Nolan").railTitle, "Directed by Christopher Nolan")
    }

    // MARK: seeAllQuery

    func test_seeAllQuery_movieGenre_scopesToMoviesLibraryWithGenrePreset() {
        let query = DynamicRailCandidate.genre(kind: .movie, name: "Action")
            .seeAllQuery(moviesLibraryID: "lib-movies", showsLibraryID: "lib-shows")

        XCTAssertEqual(query?.title, "Movies")
        XCTAssertEqual(query?.parentID, "lib-movies")
        XCTAssertEqual(query?.includeItemTypes, ["Movie"])
        XCTAssertEqual(query?.initialGenre, "Action")
        XCTAssertNil(query?.initialStudio)
    }

    func test_seeAllQuery_showGenre_scopesToShowsLibraryWithGenrePreset() {
        let query = DynamicRailCandidate.genre(kind: .series, name: "Documentary")
            .seeAllQuery(moviesLibraryID: "lib-movies", showsLibraryID: "lib-shows")

        XCTAssertEqual(query?.title, "Shows")
        XCTAssertEqual(query?.parentID, "lib-shows")
        XCTAssertEqual(query?.includeItemTypes, ["Series"])
        XCTAssertEqual(query?.initialGenre, "Documentary")
    }

    func test_seeAllQuery_movieStudio_scopesToMoviesLibraryWithStudioPreset() {
        let query = DynamicRailCandidate.studio(kind: .movie, name: "Marvel Studios")
            .seeAllQuery(moviesLibraryID: "lib-movies", showsLibraryID: "lib-shows")

        XCTAssertEqual(query?.title, "Movies")
        XCTAssertEqual(query?.parentID, "lib-movies")
        XCTAssertEqual(query?.includeItemTypes, ["Movie"])
        XCTAssertEqual(query?.initialStudio, "Marvel Studios")
        XCTAssertNil(query?.initialGenre)
    }

    func test_seeAllQuery_showStudio_scopesToShowsLibraryWithStudioPreset() {
        let query = DynamicRailCandidate.studio(kind: .series, name: "HBO")
            .seeAllQuery(moviesLibraryID: "lib-movies", showsLibraryID: "lib-shows")

        XCTAssertEqual(query?.title, "Shows")
        XCTAssertEqual(query?.parentID, "lib-shows")
        XCTAssertEqual(query?.includeItemTypes, ["Series"])
        XCTAssertEqual(query?.initialStudio, "HBO")
    }

    /// Actor/director rails span both movies and shows at once, which
    /// doesn't map onto a single-library `CollectionQuery` — see
    /// `seeAllQuery`'s doc comment.
    func test_seeAllQuery_actorAndDirector_areNil() {
        XCTAssertNil(DynamicRailCandidate.actor(name: "Tom Hanks").seeAllQuery(moviesLibraryID: "lib-movies", showsLibraryID: "lib-shows"))
        XCTAssertNil(
            DynamicRailCandidate.director(name: "Christopher Nolan")
                .seeAllQuery(moviesLibraryID: "lib-movies", showsLibraryID: "lib-shows")
        )
    }

    func test_seeAllQuery_nilLibraryIDsStillProducesAQuery() {
        // A library ID being nil (e.g. genuinely no Movies library on this
        // server) shouldn't suppress the See All link entirely — it should
        // still filter correctly, just without a parent scope.
        let query = DynamicRailCandidate.genre(kind: .movie, name: "Action")
            .seeAllQuery(moviesLibraryID: nil, showsLibraryID: nil)
        XCTAssertNotNil(query)
        XCTAssertNil(query?.parentID)
    }

    // MARK: decades (#169)

    func test_railTitle_decades_twoDigitsFrom1930s_fourBefore() {
        XCTAssertEqual(DynamicRailCandidate.decade(kind: .movie, startYear: 1990).railTitle, "90s Movies")
        XCTAssertEqual(DynamicRailCandidate.decade(kind: .series, startYear: 2000).railTitle, "00s Shows")
        XCTAssertEqual(DynamicRailCandidate.decade(kind: .series, startYear: 2020).railTitle, "20s Shows")
        XCTAssertEqual(DynamicRailCandidate.decade(kind: .movie, startYear: 1930).railTitle, "30s Movies")
        XCTAssertEqual(DynamicRailCandidate.decade(kind: .movie, startYear: 1920).railTitle, "1920s Movies")
    }

    func test_seeAllQuery_movieDecade_presetsTheDecade() {
        let query = DynamicRailCandidate.decade(kind: .movie, startYear: 2010)
            .seeAllQuery(moviesLibraryID: "lib-movies", showsLibraryID: "lib-shows")
        XCTAssertEqual(query?.title, "Movies")
        XCTAssertEqual(query?.parentID, "lib-movies")
        XCTAssertEqual(query?.includeItemTypes, ["Movie"])
        XCTAssertEqual(query?.initialDecade, 2010)
        XCTAssertEqual(query?.identifierKey, "lib-movies.Movie.decade-2010",
                       "Distinct from Recently Added Movies' key, which shares library and type")
    }

    func test_seeAllQuery_showDecade_scopesToShowsLibrary() {
        let query = DynamicRailCandidate.decade(kind: .series, startYear: 2000)
            .seeAllQuery(moviesLibraryID: "lib-movies", showsLibraryID: "lib-shows")
        XCTAssertEqual(query?.parentID, "lib-shows")
        XCTAssertEqual(query?.includeItemTypes, ["Series"])
        XCTAssertEqual(query?.initialDecade, 2000)
    }

    /// Implausible years are dropped: "20251" would title a rail "50s",
    /// the 1950s' name, and the Apple TV tells rails apart by title.
    func test_decadesFromYears_groupsDistinctDecades_andSkipsNonYears() {
        let years = ["1994", "1998", "2016", "abc", "", "5", "20251"].enumerated().map {
            BaseItemDto(id: "y\($0.offset)", name: $0.element, type: .unknown)
        }
        XCTAssertEqual(DynamicRailCandidate.decades(fromYears: years), [1990, 2010])
    }
}
