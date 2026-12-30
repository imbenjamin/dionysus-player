import XCTest
@testable import Dionysus

/// The player's episode list (#33): which sessions offer it, how the show's
/// episodes group into season tabs, and that a failed load can be retried.
@MainActor
final class PlayerEpisodeListViewModelTests: XCTestCase {
    private let baseURL = URL(string: "https://jellyfin.example.com")!
    private var images: ImageURLBuilder { ImageURLBuilder(baseURL: baseURL, accessToken: "tok") }

    override func tearDown() async throws {
        MockURLProtocol.reset()
        try await super.tearDown()
    }

    private func episodeDTO(
        _ id: String, season: String? = "s1", seasonName: String? = "Season 1", locationType: String? = nil
    ) -> BaseItemDto {
        var dto = BaseItemDto(id: id, name: id, type: .episode)
        dto.seriesId = "show"
        dto.seasonId = season
        dto.seasonName = seasonName
        dto.locationType = locationType
        return dto
    }

    private func episode(_ id: String, season: String? = "s1", seasonName: String? = "Season 1", locationType: String? = nil) -> MediaItem {
        MediaItem(dto: episodeDTO(id, season: season, seasonName: seasonName, locationType: locationType), images: images)
    }

    private func makeList(current: String) -> PlayerEpisodeListViewModel {
        let client = JellyfinAPIClient(baseURL: baseURL, accessToken: "tok", session: MockURLProtocol.makeSession())
        return PlayerEpisodeListViewModel(client: client, userID: "user-1", seriesID: "show", currentEpisodeID: current, images: images)
    }

    private func stubEpisodes(_ dtos: [BaseItemDto]) {
        MockURLProtocol.requestHandler = { request in
            XCTAssertTrue(request.url?.path.hasSuffix("/Shows/show/Episodes") ?? false)
            return try MockURLProtocol.encodedJSONResponse(
                for: request, value: BaseItemDtoQueryResult(items: dtos, totalRecordCount: dtos.count)
            )
        }
    }

    // MARK: sections(from:)

    func test_sections_groupsBySeasonInServerOrder() {
        let sections = PlayerEpisodeListViewModel.sections(from: [
            episode("a"), episode("b"), episode("c", season: "s2", seasonName: "Season 2"),
        ])
        XCTAssertEqual(sections.map(\.id), ["s1", "s2"])
        XCTAssertEqual(sections.map(\.title), ["Season 1", "Season 2"])
        XCTAssertEqual(sections[0].episodes.map(\.id), ["a", "b"])
        XCTAssertEqual(sections[1].episodes.map(\.id), ["c"])
    }

    func test_sections_dropsVirtualEpisodes() {
        let sections = PlayerEpisodeListViewModel.sections(from: [episode("a"), episode("missing", locationType: "Virtual")])
        XCTAssertEqual(sections.flatMap(\.episodes).map(\.id), ["a"])
    }

    func test_sections_episodeWithoutSeasonGoesUnderEmptyTitledSection() {
        let sections = PlayerEpisodeListViewModel.sections(from: [episode("a", season: nil, seasonName: nil)])
        XCTAssertEqual(sections.map(\.id), [""])
        XCTAssertEqual(sections.map(\.title), [""])
    }

    // MARK: offers(item:trailerTitle:playbackQueue:)

    func test_offers_episodeOnly() {
        let ep = episode("a")
        XCTAssertTrue(PlayerEpisodeListViewModel.offers(item: ep, trailerTitle: nil, playbackQueue: []))
        let movie = MediaItem(dto: BaseItemDto(id: "m", name: "Dune", type: .movie), images: images)
        XCTAssertFalse(PlayerEpisodeListViewModel.offers(item: movie, trailerTitle: nil, playbackQueue: []))
        XCTAssertFalse(PlayerEpisodeListViewModel.offers(item: ep, trailerTitle: "Trailer - X", playbackQueue: []))
        XCTAssertFalse(PlayerEpisodeListViewModel.offers(item: ep, trailerTitle: nil, playbackQueue: [ep]))
        var orphan = episodeDTO("o")
        orphan.seriesId = nil
        XCTAssertFalse(PlayerEpisodeListViewModel.offers(
            item: MediaItem(dto: orphan, images: images), trailerTitle: nil, playbackQueue: []
        ))
    }

    // MARK: load and season selection

    func test_load_selectsCurrentEpisodesSeason() async {
        stubEpisodes([episodeDTO("a"), episodeDTO("b", season: "s2", seasonName: "Season 2"), episodeDTO("c", season: "s2", seasonName: "Season 2")])
        let list = makeList(current: "c")
        await list.load()
        XCTAssertEqual(list.state, .loaded)
        XCTAssertEqual(list.selectedSeasonIndex, 1)
        XCTAssertEqual(list.selectedEpisodes.map(\.id), ["b", "c"])
        XCTAssertEqual(list.currentIndexInSelectedSeason, 1)
        XCTAssertEqual(list.currentIndex, 2)
        XCTAssertFalse(list.isFromDownloads, "Streaming, rows ask the server for artwork")
    }

    func test_selectSeason_clampsAndClearsCurrentIndex() async {
        stubEpisodes([episodeDTO("a"), episodeDTO("b", season: "s2", seasonName: "Season 2")])
        let list = makeList(current: "b")
        await list.load()
        list.selectSeason(at: 0)
        XCTAssertEqual(list.selectedEpisodes.map(\.id), ["a"])
        XCTAssertNil(list.currentIndexInSelectedSeason)
        list.selectSeason(at: 9)
        XCTAssertEqual(list.selectedSeasonIndex, 1)
        XCTAssertEqual(list.currentIndexInSelectedSeason, 0)
    }

    func test_currentIndexAndHasOtherEpisodes() async {
        stubEpisodes([episodeDTO("a")])
        let list = makeList(current: "a")
        await list.load()
        XCTAssertEqual(list.currentIndex, 0)
        XCTAssertFalse(list.hasOtherEpisodes)
    }

    func test_load_failureThenRetry() async {
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
        }
        let list = makeList(current: "a")
        await list.load()
        XCTAssertEqual(list.state, .failed)
        XCTAssertTrue(list.sections.isEmpty)

        stubEpisodes([episodeDTO("a"), episodeDTO("b")])
        await list.load()
        XCTAssertEqual(list.state, .loaded)
        XCTAssertTrue(list.hasOtherEpisodes)
    }

    // MARK: Downloads (#33: only the show's other downloads)

    private func download(
        _ id: String, series: String = "show", season: Int = 1, episode: Int,
        status: DownloadStatus = .completed, userID: String = "user-1", markedForDeletion: Bool = false
    ) -> DownloadedItem {
        DownloadTestHelpers.makeItem(
            itemID: id, markedForDeletion: markedForDeletion, thumbImagePath: "img/\(id).jpg", status: status,
            userID: userID, kind: .episode, seriesID: series, seasonID: "season-\(season)",
            seasonNumber: season, episodeNumber: episode
        )
    }

    func test_offline_onlyThisShowsCompletedDownloadsForThisUser() {
        let current = download("e1", episode: 1)
        let items = [
            current, download("e2", episode: 2),
            download("other", series: "other-show", episode: 3),
            download("theirs", episode: 4, userID: "user-2"),
            download("partial", episode: 5, status: .downloading),
            download("deleted", episode: 6, markedForDeletion: true),
        ]
        XCTAssertEqual(PlayerEpisodeListViewModel.downloadedEpisodes(of: current, among: items).map(\.itemID), ["e1", "e2"])
    }

    func test_offline_sortedBySeasonThenEpisode() {
        let current = download("s1e2", episode: 2)
        let items = [download("s2e1", season: 2, episode: 1), current, download("s1e1", episode: 1)]
        XCTAssertEqual(
            PlayerEpisodeListViewModel.downloadedEpisodes(of: current, among: items).map(\.itemID), ["s1e1", "s1e2", "s2e1"]
        )
    }

    func test_offline_selectsCurrentDownloadsSeason() {
        let current = download("s2e1", season: 2, episode: 1)
        let list = PlayerEpisodeListViewModel(offline: current, among: [download("s1e1", episode: 1), current])
        XCTAssertEqual(list.state, .loaded)
        XCTAssertEqual(list.sections.map(\.title), ["Season 1", "Season 2"])
        XCTAssertEqual(list.selectedSeasonIndex, 1)
        XCTAssertEqual(list.currentIndexInSelectedSeason, 0)
        XCTAssertEqual(list.localThumbnailURLs["s1e1"], DownloadFileStore.url(forRelativePath: "img/s1e1.jpg"))
    }

    /// Offline, with no download carrying artwork, rows show the placeholder
    /// rather than ask the server (`offline.invalid`) for it.
    func test_offline_isFromDownloads_evenWithNoArtwork() {
        let current = download("e1", episode: 1)
        let list = PlayerEpisodeListViewModel(sections: [], currentEpisodeID: current.itemID, localThumbnailURLs: [:])
        XCTAssertTrue(list.localThumbnailURLs.isEmpty)
        XCTAssertTrue(list.isFromDownloads)
    }

    func test_offline_onlyCurrentDownloaded_hasNoOtherEpisodes() {
        let current = download("e1", episode: 1)
        let list = PlayerEpisodeListViewModel(offline: current, among: [current, download("other", series: "x", episode: 2)])
        XCTAssertFalse(list.hasOtherEpisodes)
    }
}
