import XCTest
@testable import Dionysus

/// The person page's loading (#18): the person, their credited titles, and
/// the shows reached only through episodes.
@MainActor
final class PersonViewModelTests: XCTestCase {
    private let baseURL = URL(string: "https://jellyfin.example.com")!

    override func tearDown() async throws {
        MockURLProtocol.reset()
        try await super.tearDown()
    }

    private func makeViewModel(preloaded: CastMember? = nil) -> PersonViewModel {
        let client = JellyfinAPIClient(baseURL: baseURL, accessToken: "tok", session: MockURLProtocol.makeSession())
        return PersonViewModel(client: client, userID: "user-1", personID: "p1", preloaded: preloaded)
    }

    private var person: BaseItemDto {
        var dto = BaseItemDto(id: "p1", name: "Mara Ellis", overview: "A biography.", type: .person)
        dto.premiereDate = ISO8601DateFormatter().date(from: "1975-04-02T00:00:00Z")
        dto.productionLocations = ["Santiago, Chile"]
        return dto
    }

    private let acting = BaseItemPerson(id: "p1", name: "Mara Ellis", role: "Jo", type: "Actor")

    /// Answers the four requests the page makes; `nil` for a route answers 500.
    private func serve(
        person: BaseItemDto? = nil, personStatus: Int = 200,
        direct: [BaseItemDto]? = [], episodes: [BaseItemDto]? = [], series: [BaseItemDto]? = [],
        onSeriesRequest: (([String: String]) -> Void)? = nil
    ) {
        let person = person ?? self.person
        MockURLProtocol.requestHandler = { request in
            let query = request.queryDictionary
            func answer(_ items: [BaseItemDto]?) throws -> (HTTPURLResponse, Data) {
                guard let items else { return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data()) }
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: items, totalRecordCount: items.count))
            }
            switch request.url?.path {
            case "/Users/user-1/Items/p1":
                XCTAssertTrue(query["Fields"]?.contains("ExternalUrls") == true, "the person's links are asked for")
                guard personStatus == 200 else { return MockURLProtocol.jsonResponse(for: request, status: personStatus, body: Data()) }
                return try MockURLProtocol.encodedJSONResponse(for: request, value: person)
            case "/Users/user-1/Items" where query["Ids"] != nil:
                onSeriesRequest?(query)
                return try answer(series)
            case "/Users/user-1/Items" where query["IncludeItemTypes"] == "Episode":
                XCTAssertEqual(query["PersonIds"], "p1")
                return try answer(episodes)
            case "/Users/user-1/Items":
                XCTAssertEqual(query["PersonIds"], "p1")
                XCTAssertEqual(query["IncludeItemTypes"], "Movie,Series")
                return try answer(direct)
            default:
                XCTFail("unexpected request \(request.url?.absoluteString ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
        }
    }

    /// IMDb, then TMDB, and only over https: the server's text decides
    /// where Safari goes (Benjamin, 2026-12-11).
    func test_links_imdbThenTmdb_httpsOnly() async {
        var dto = person
        dto.externalUrls = [
            ExternalUrl(name: "TheTVDB", url: "https://www.thetvdb.com/people/1"),
            ExternalUrl(name: "TMDB", url: "https://www.themoviedb.org/person/2"),
            ExternalUrl(name: "IMDb", url: "https://www.imdb.com/name/nm3"),
            ExternalUrl(name: "IMDb", url: "javascript:alert(1)"),
        ]
        serve(person: dto)
        let viewModel = makeViewModel()
        await viewModel.load()
        XCTAssertEqual(viewModel.links, [
            PersonLink(name: "IMDb", url: URL(string: "https://www.imdb.com/name/nm3")!),
            PersonLink(name: "TMDB", url: URL(string: "https://www.themoviedb.org/person/2")!),
        ])
    }

    /// The header's portrait is small; the full-screen one is big enough
    /// for an iPad (Benjamin, 2026-12-11). Before the load, both are the
    /// cast card's.
    func test_portraitURLs_headerAndFullScreen() async {
        var dto = person
        dto.imageTags = ["Primary": "tag1"]
        serve(person: dto)
        let preloaded = CastMember(id: "p1-0", name: "Mara Ellis", role: nil, imageURL: URL(string: "https://x/p.jpg"), personID: "p1")
        let viewModel = makeViewModel(preloaded: preloaded)
        XCTAssertEqual(viewModel.fullPortraitURL, URL(string: "https://x/p.jpg"))
        await viewModel.load()
        let header = URLComponents(url: try! XCTUnwrap(viewModel.portraitURL), resolvingAgainstBaseURL: false)!
        let full = URLComponents(url: try! XCTUnwrap(viewModel.fullPortraitURL), resolvingAgainstBaseURL: false)!
        XCTAssertEqual(header.queryItems?.first { $0.name == "maxWidth" }?.value, "600")
        XCTAssertEqual(full.queryItems?.first { $0.name == "maxWidth" }?.value, "2000")
        XCTAssertEqual(full.path, header.path)
    }

    func test_links_noneWithoutExternalUrls() async {
        serve()
        let viewModel = makeViewModel()
        await viewModel.load()
        XCTAssertEqual(viewModel.links, [])
    }

    func test_preloadedHeaderBeforeLoad() {
        let preloaded = CastMember(id: "p1-0", name: "Mara Ellis", role: "Jo", imageURL: URL(string: "https://x/p.jpg"), personID: "p1")
        let viewModel = makeViewModel(preloaded: preloaded)
        XCTAssertEqual(viewModel.name, "Mara Ellis")
        XCTAssertEqual(viewModel.portraitURL, URL(string: "https://x/p.jpg"))
        XCTAssertEqual(viewModel.loadState, .idle)
    }

    func test_load_fillsHeaderAndRails() async {
        serve(direct: [
            BaseItemDto(id: "m1", name: "Movie", type: .movie, people: [acting]),
            BaseItemDto(id: "s1", name: "Show", type: .series, people: [acting]),
        ])
        let viewModel = makeViewModel()
        await viewModel.load()
        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.name, "Mara Ellis")
        XCTAssertEqual(viewModel.bio, "A biography.")
        XCTAssertEqual(viewModel.lifeLine?.hasSuffix("Santiago, Chile"), true)
        XCTAssertEqual(viewModel.movies.map(\.id), ["m1"])
        XCTAssertEqual(viewModel.shows.map(\.id), ["s1"])
    }

    func test_load_rollsUpEpisodesWithOneSeriesFetch() async {
        var seriesQuery: [String: String]?
        var episodeOfKnown = BaseItemDto(id: "e1", name: "E1", type: .episode, people: [acting])
        episodeOfKnown.seriesId = "s1"
        var episodeOfOther = BaseItemDto(id: "e2", name: "E2", type: .episode, people: [acting])
        episodeOfOther.seriesId = "s2"
        serve(
            direct: [BaseItemDto(id: "s1", name: "Known", type: .series, people: [acting])],
            episodes: [episodeOfKnown, episodeOfOther],
            series: [BaseItemDto(id: "s2", name: "Other", type: .series)],
            onSeriesRequest: { seriesQuery = $0 }
        )
        let viewModel = makeViewModel()
        await viewModel.load()
        XCTAssertEqual(seriesQuery?["Ids"], "s2")
        XCTAssertEqual(Set(viewModel.shows.map(\.id)), ["s1", "s2"])
    }

    func test_load_noRollUpFetchWhenNoEpisodes() async {
        serve(direct: [BaseItemDto(id: "m1", name: "Movie", type: .movie, people: [acting])],
              onSeriesRequest: { _ in XCTFail("no episodes, no series fetch") })
        let viewModel = makeViewModel()
        await viewModel.load()
        XCTAssertEqual(viewModel.loadState, .loaded)
    }

    func test_load_personNotFound() async {
        serve(personStatus: 404)
        let viewModel = makeViewModel()
        await viewModel.load()
        XCTAssertEqual(viewModel.loadState, .notFound)
    }

    func test_load_creditsFailure_fails() async {
        serve(direct: nil)
        let viewModel = makeViewModel()
        await viewModel.load()
        guard case .failed = viewModel.loadState else { return XCTFail("got \(viewModel.loadState)") }
    }

    func test_load_rollUpFailure_keepsTheRest() async {
        var episode = BaseItemDto(id: "e1", name: "E1", type: .episode, people: [acting])
        episode.seriesId = "s2"
        serve(direct: [BaseItemDto(id: "m1", name: "Movie", type: .movie, people: [acting])], episodes: [episode], series: nil)
        let viewModel = makeViewModel()
        await viewModel.load()
        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.movies.map(\.id), ["m1"])
        XCTAssertTrue(viewModel.shows.isEmpty)
    }

    func test_refresh_keepsContentOnFailure() async {
        serve(direct: [BaseItemDto(id: "m1", name: "Movie", type: .movie, people: [acting])])
        let viewModel = makeViewModel()
        await viewModel.load()
        serve(direct: nil)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.movies.map(\.id), ["m1"])
    }

    func test_emptyBioIsNil() async {
        var blank = person
        blank.overview = "  \n"
        serve(person: blank)
        let viewModel = makeViewModel()
        await viewModel.load()
        XCTAssertNil(viewModel.bio)
    }
}
