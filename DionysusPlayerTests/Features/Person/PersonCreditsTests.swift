import XCTest
@testable import Dionysus

/// What a person page's rails hold and how each tile names the person's part (#18).
final class PersonCreditsTests: XCTestCase {
    private let images = ImageURLBuilder(baseURL: URL(string: "https://jellyfin.example.com")!, accessToken: "tok")
    private let me = "p1"

    private func credit(_ type: String, role: String? = nil, id: String = "p1") -> BaseItemPerson {
        BaseItemPerson(id: id, name: "Someone", role: role, type: type)
    }

    private func movie(_ id: String, year: Int? = 2019, people: [BaseItemPerson]) -> BaseItemDto {
        var dto = BaseItemDto(id: id, name: id, type: .movie, people: people)
        dto.productionYear = year
        return dto
    }

    private func show(_ id: String, year: Int? = 2020, people: [BaseItemPerson] = []) -> BaseItemDto {
        var dto = BaseItemDto(id: id, name: id, type: .series, people: people)
        dto.productionYear = year
        return dto
    }

    private func episode(_ id: String, seriesID: String?, people: [BaseItemPerson]) -> BaseItemDto {
        var dto = BaseItemDto(id: id, name: id, type: .episode, people: people)
        dto.seriesId = seriesID
        return dto
    }

    private func build(direct: [BaseItemDto] = [], episodes: [BaseItemDto] = [], series: [BaseItemDto] = []) -> (movies: [PersonCredit], shows: [PersonCredit]) {
        PersonCredits.build(personID: me, direct: direct, episodes: episodes, series: series, images: images)
    }

    // MARK: Roles

    func test_actorWithCharacter() {
        XCTAssertEqual(PersonCredits.role(personID: me, people: [credit("Actor", role: "Jo March")]), "as Jo March")
    }

    func test_actorWithoutCharacter() {
        XCTAssertEqual(PersonCredits.role(personID: me, people: [credit("Actor", role: "")]), "Actor")
    }

    func test_crewUsesType() {
        XCTAssertEqual(PersonCredits.role(personID: me, people: [credit("Director")]), "Director")
    }

    func test_severalCreditsJoinedInServerOrder() {
        let people = [credit("Director"), credit("Actor", role: "Ann", id: "p2"), credit("Writer"), credit("Actor", role: "Jo")]
        XCTAssertEqual(PersonCredits.role(personID: me, people: people), "Director, Writer, as Jo")
    }

    func test_duplicateCreditsDropped() {
        XCTAssertEqual(PersonCredits.role(personID: me, people: [credit("Director"), credit("Director")]), "Director")
    }

    func test_notCredited_isNil() {
        XCTAssertNil(PersonCredits.role(personID: me, people: [credit("Actor", role: "Ann", id: "p2")]))
    }

    // MARK: Rails

    func test_splitsMoviesAndShows() {
        let result = build(direct: [movie("m1", people: [credit("Actor", role: "Jo")]), show("s1", people: [credit("Director")])])
        XCTAssertEqual(result.movies.map(\.id), ["m1"])
        XCTAssertEqual(result.shows.map(\.id), ["s1"])
        XCTAssertEqual(result.shows.first?.role, "Director")
    }

    func test_newestFirst() {
        let result = build(direct: [
            movie("old", year: 1999, people: [credit("Actor")]),
            movie("new", year: 2021, people: [credit("Actor")]),
            movie("mid", year: 2010, people: [credit("Actor")]),
        ])
        XCTAssertEqual(result.movies.map(\.id), ["new", "mid", "old"])
    }

    func test_titleListedOnce() {
        let m = movie("m1", people: [credit("Actor")])
        XCTAssertEqual(build(direct: [m, m]).movies.map(\.id), ["m1"])
    }

    func test_episodeRollUp() {
        let episodes = (1...3).map { episode("e\($0)", seriesID: "s1", people: [credit("GuestStar", role: "Ellie")]) }
        let result = build(episodes: episodes, series: [show("s1")])
        XCTAssertEqual(result.shows.map(\.id), ["s1"])
        XCTAssertEqual(result.shows.first?.role, "as Ellie · 3 episodes")
    }

    func test_singleEpisodeSingular() {
        let result = build(episodes: [episode("e1", seriesID: "s1", people: [credit("GuestStar", role: "Ellie")])], series: [show("s1")])
        XCTAssertEqual(result.shows.first?.role, "as Ellie · 1 episode")
    }

    func test_directShowPlusEpisodeRoles() {
        let result = build(
            direct: [show("s1", people: [credit("Producer")])],
            episodes: [episode("e1", seriesID: "s1", people: [credit("Actor", role: "Ellie")])]
        )
        XCTAssertEqual(result.shows.map(\.id), ["s1"])
        XCTAssertEqual(result.shows.first?.role, "Producer, as Ellie")
    }

    func test_episodeWithoutSeriesIsSkipped() {
        let result = build(episodes: [episode("e1", seriesID: nil, people: [credit("Actor", role: "Ellie")])])
        XCTAssertTrue(result.shows.isEmpty)
        XCTAssertTrue(result.movies.isEmpty)
    }

    /// An episode whose show the roll-up fetch didn't return (failed, or hidden) adds nothing.
    func test_episodeWithoutFetchedSeriesIsSkipped() {
        XCTAssertTrue(build(episodes: [episode("e1", seriesID: "s9", people: [credit("Actor")])]).shows.isEmpty)
    }

    // MARK: Captions

    func test_captionYearAndRole() {
        XCTAssertEqual(build(direct: [movie("m1", year: 2019, people: [credit("Actor", role: "Jo")])]).movies.first?.caption, "2019 · as Jo")
    }

    func test_captionWithoutYear() {
        XCTAssertEqual(build(direct: [movie("m1", year: nil, people: [credit("Director")])]).movies.first?.caption, "Director")
    }

    func test_captionWithoutRole() {
        XCTAssertEqual(build(direct: [movie("m1", year: 2019, people: [])]).movies.first?.caption, "2019")
    }
}
