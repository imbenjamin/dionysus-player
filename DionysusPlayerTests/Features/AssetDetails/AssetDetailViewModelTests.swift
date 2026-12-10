import XCTest
@testable import Dionysus

/// `AssetDetailViewModel` was previously untested. The things worth pinning
/// down: the movie/series/season/episode branches in `load()` (only
/// series/season/episode fetch `Seasons`; a Season swaps `item` to its
/// parent Series' own DTO while an Episode keeps `item` as itself — see
/// `AssetDetailViewModel.item`'s doc comment), `refreshItem()` re-fetching
/// `displayedItemID` rather than `itemID` for that same Season case, and
/// `showPlaybackEpisode`'s resolution — NextUp (in-progress/next-up episode
/// → first episode of the first season) for a Series tapped directly, but
/// always that specific season's own first episode for a Season tap.
@MainActor
final class AssetDetailViewModelTests: XCTestCase {
    private let baseURL = URL(string: "https://jellyfin.example.com")!
    private var defaults: UserDefaults!
    private let suiteName = "com.dionysusplayer.tests.AssetDetailViewModelTests"

    override func setUp() async throws {
        try await super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        MockURLProtocol.reset()
        try await super.tearDown()
    }

    private func makeViewModel(itemID: String, preloadedItem: MediaItem? = nil) -> AssetDetailViewModel {
        let client = JellyfinAPIClient(baseURL: baseURL, accessToken: "tok", session: MockURLProtocol.makeSession())
        return AssetDetailViewModel(
            client: client, userID: "user-1", itemID: itemID, preloadedItem: preloadedItem,
            versionPreferenceStore: MediaVersionPreferenceStore(defaults: defaults),
            searchHistoryStore: SearchHistoryStore(defaults: defaults)
        )
    }

    // MARK: load()

    func test_load_movie_fetchesSimilarAndCollectionsButNeverSeasons() async {
        let itemDto = BaseItemDto(id: "movie-1", name: "Arrival", type: .movie)
        let similarDto = BaseItemDto(id: "movie-2", name: "Contact", type: .movie)
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/movie-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            case "/Items/movie-1/Similar":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [similarDto], totalRecordCount: 1))
            case "/Users/user-1/Items": // BoxSets probe inside collectionsContaining
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?") — movies shouldn't trigger a Seasons fetch")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.item?.id, "movie-1")
        XCTAssertEqual(viewModel.similar.map(\.id), ["movie-2"])
        XCTAssertTrue(viewModel.seasons.isEmpty)
    }

    /// AUDIO SUPPRESSION: `item`/`displayedItemID` still populate (so
    /// `AssetDetailView`'s `item.isAudioContent` check can render its "not
    /// supported" state), but nothing downstream of that fires — a pure
    /// efficiency guard, not required for the suppression itself (which
    /// lives in `AssetDetailView`).
    func test_load_audioItem_populatesItemButSkipsSimilarCollectionsAndSeasons() async {
        let itemDto = BaseItemDto(id: "track-1", name: "Bend", type: .audio, mediaType: "Audio")
        let viewModel = makeViewModel(itemID: "track-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/track-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?") — an audio item shouldn't trigger similar/collections/seasons fetches")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.item?.id, "track-1")
        XCTAssertTrue(viewModel.similar.isEmpty)
        XCTAssertTrue(viewModel.collections.isEmpty)
        XCTAssertTrue(viewModel.seasons.isEmpty)
    }

    func test_load_series_alsoFetchesSeasons() async {
        let itemDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let seasonDto = BaseItemDto(id: "season-1", name: "Season 1", type: .season)
        let viewModel = makeViewModel(itemID: "series-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [seasonDto], totalRecordCount: 1))
            case "/Items/series-1/Similar", "/Users/user-1/Items", "/Shows/NextUp", "/Shows/series-1/Episodes":
                // The latter two are `showPlaybackEpisode`'s own resolution
                // (see its doc comment) — not this test's concern, so left
                // empty; covered by its own tests further down.
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.seasons.map(\.id), ["season-1"])
    }

    /// A Season tapped directly (deep link, or a future season-level
    /// browsing entry point) swaps `item` to the parent *Series'* own DTO —
    /// a Season has no overview/artwork/media of its own worth showing as
    /// this page's content — while `seriesID`/`preselectedSeasonID` are set
    /// so `ShowDetailView`'s season picker defaults to the tapped season
    /// rather than the first.
    func test_load_season_swapsItemToParentSeriesAndPreselectsThatSeason() async {
        let seasonDto = BaseItemDto(id: "season-2", name: "Season 2", type: .season, seriesId: "series-1")
        let seriesDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let allSeasons = [
            BaseItemDto(id: "season-1", name: "Season 1", type: .season),
            BaseItemDto(id: "season-2", name: "Season 2", type: .season),
        ]
        let viewModel = makeViewModel(itemID: "season-2")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/season-2":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: seasonDto)
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: seriesDto)
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: allSeasons, totalRecordCount: 2))
            case "/Items/series-1/Similar", "/Users/user-1/Items", "/Shows/series-1/Episodes":
                // The latter is `showPlaybackEpisode`'s own resolution (see
                // its doc comment) — not this test's concern, so left
                // empty; covered by its own test further down.
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.item?.id, "series-1", "content should be the parent Series, not the tapped Season")
        XCTAssertEqual(viewModel.seriesID, "series-1")
        XCTAssertEqual(viewModel.preselectedSeasonID, "season-2")
        XCTAssertEqual(viewModel.seasons.map(\.id), ["season-1", "season-2"])
    }

    /// An Episode tapped directly (Home's Continue Watching rail, a search
    /// result, a deep link) keeps `item` as that episode itself — its own
    /// overview/artwork/technical details/versions are what actually show —
    /// while still resolving `seriesID`/`preselectedSeasonID` so
    /// `ShowDetailView` can render the season picker/episode list around it.
    func test_load_episode_keepsItemAsTheEpisodeButResolvesItsSeries() async {
        let episodeDto = BaseItemDto(
            id: "ep-5", name: "Ep 5", type: .episode, seriesId: "series-1", seasonId: "season-1"
        )
        let seriesDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let seasonDto = BaseItemDto(id: "season-1", name: "Season 1", type: .season)
        let viewModel = makeViewModel(itemID: "ep-5")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/ep-5":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: episodeDto)
            case "/Users/user-1/Items/series-1":
                // `seriesItem` — see its doc comment — needs its own
                // fetch for the Episode case, unlike Season/Series where
                // `item` is already the Show's own item.
                return try MockURLProtocol.encodedJSONResponse(for: request, value: seriesDto)
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [seasonDto], totalRecordCount: 1))
            case "/Items/series-1/Similar", "/Users/user-1/Items",
                 "/Shows/series-1/Episodes": // the show's watched episodes (#437)
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.item?.id, "ep-5", "content should stay the episode itself")
        XCTAssertEqual(viewModel.seriesItem?.id, "series-1", "the Show's own item, separate from `item`")
        XCTAssertEqual(viewModel.seriesID, "series-1")
        XCTAssertEqual(viewModel.preselectedSeasonID, "season-1")
        XCTAssertEqual(viewModel.seasons.map(\.id), ["season-1"])
    }

    func test_load_serverError_setsFailedState() async {
        let viewModel = makeViewModel(itemID: "item-1")
        MockURLProtocol.requestHandler = { request in MockURLProtocol.jsonResponse(for: request, status: 500, body: Data("<html>Oops</html>".utf8)) }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .failed("Something went wrong (HTTP 500)."), "The status, never the body")
    }

    /// An item deleted since it was listed (most often a recent search):
    /// `.notFound` rather than a failure, and its recent search goes, since it
    /// can only lead back here.
    func test_load_itemNotFound_setsNotFound_andDropsItsRecentSearch() async {
        let history = SearchHistoryStore(defaults: defaults)
        history.record(SearchResult(hint: SearchHint(id: "movie-kept", name: "Arrival", type: .movie)), userID: "user-1")
        history.record(SearchResult(hint: SearchHint(id: "movie-gone", name: "Gone", type: .movie)), userID: "user-1")
        let viewModel = makeViewModel(itemID: "movie-gone", preloadedItem: MediaItem(dto: BaseItemDto(id: "movie-gone", name: "Gone", type: .movie), images: ImageURLBuilder(baseURL: baseURL, accessToken: "tok")))
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 404, body: Data("<html><body>404 Not Found</body></html>".utf8))
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .notFound)
        XCTAssertEqual(history.history(userID: "user-1").map(\.id), ["movie-kept"])
    }

    /// Only the item itself decides "gone": a 404 from a supplementary rail
    /// leaves the page loaded and the recent search alone.
    func test_load_similarNotFound_stillLoads_andKeepsTheRecentSearch() async {
        let history = SearchHistoryStore(defaults: defaults)
        history.record(SearchResult(hint: SearchHint(id: "movie-1", name: "Arrival", type: .movie)), userID: "user-1")
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/movie-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
            case "/Items/movie-1/Similar":
                return MockURLProtocol.jsonResponse(for: request, status: 404, body: Data())
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(history.history(userID: "user-1").map(\.id), ["movie-1"])
    }

    /// `similar`/`collections`/`seasons` are all supplementary rails, not
    /// the page itself — a hiccup fetching any one of them shouldn't take
    /// down the whole page (hero, Play button, everything else that already
    /// loaded fine) the way it used to. Only that one rail should end up
    /// empty.
    func test_load_similarItemsFetchFails_stillLoadsSuccessfullyWithEverythingElseIntact() async {
        let itemDto = BaseItemDto(id: "movie-1", name: "Arrival", type: .movie)
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/movie-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            case "/Items/movie-1/Similar":
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            case "/Users/user-1/Items": // BoxSets probe inside collectionsContaining
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.item?.id, "movie-1")
        XCTAssertTrue(viewModel.similar.isEmpty)
    }

    /// See the test above — same reasoning, `seasons` instead (the BoxSets
    /// probe inside `collectionsContaining` failing outright, rather than
    /// just one collection's own membership check, is covered here too).
    func test_load_seasonsFetchFails_stillLoadsSuccessfullyWithEverythingElseIntact() async {
        let itemDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let viewModel = makeViewModel(itemID: "series-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            case "/Shows/series-1/Seasons":
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            case "/Items/series-1/Similar", "/Users/user-1/Items", "/Shows/NextUp",
                 "/Shows/series-1/Episodes": // the show's watched episodes (#437)
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.item?.id, "series-1")
        XCTAssertTrue(viewModel.seasons.isEmpty)
    }

    /// A BoxSet's own children fetch (`collectionItems`) is scoped by
    /// `ParentId=<itemID>`, hitting the exact same `/Users/user-1/Items`
    /// path as the `collectionsContaining` BoxSets probe every `load()`
    /// call already makes — this pins that the two don't get confused for
    /// each other by asserting on the actual `ParentId` query param, not
    /// just the path.
    func test_load_boxSet_fetchesCollectionItems() async {
        let collectionDto = BaseItemDto(id: "collection-1", name: "The Trilogy", type: .boxSet)
        let movieDto = BaseItemDto(id: "movie-1", name: "Part One", type: .movie)
        let viewModel = makeViewModel(itemID: "collection-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/collection-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: collectionDto)
            case "/Items/collection-1/Similar":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Users/user-1/Items":
                if request.queryDictionary["ParentId"] == "collection-1" {
                    return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [movieDto], totalRecordCount: 1))
                }
                // BoxSets probe inside collectionsContaining
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.item?.id, "collection-1")
        XCTAssertEqual(viewModel.collectionItems.map(\.id), ["movie-1"])
        XCTAssertTrue(viewModel.seasons.isEmpty)
    }

    /// Movies (and every other non-BoxSet kind) have no `ParentId`-scoped
    /// children of their own — `collectionItems` should stay untouched
    /// rather than firing a pointless fetch that would just come back empty.
    func test_load_movie_neverFetchesCollectionItems() async {
        let itemDto = BaseItemDto(id: "movie-1", name: "Arrival", type: .movie)
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/movie-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            case "/Items/movie-1/Similar", "/Users/user-1/Items": // BoxSets probe inside collectionsContaining
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertTrue(viewModel.collectionItems.isEmpty)
    }

    /// A Playlist's own member items fetch (`orderedPlaylistItems`) hits
    /// the dedicated `/Playlists/{id}/Items` endpoint — distinct from
    /// `collectionItems`' `/Users/{id}/Items?ParentId=` — and preserves the
    /// server's own returned order rather than re-sorting. `track-1`
    /// (audio) is filtered out; `movie-1` and `ep-1` (video) both pass
    /// through, pinning that AUDIO SUPPRESSION applies per-member, not
    /// per-kind.
    func test_load_playlist_fetchesOrderedPlaylistItemsInServerOrderAndExcludesAudio() async {
        let playlistDto = BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video")
        let movieDto = BaseItemDto(id: "movie-1", name: "Toy Story", type: .movie)
        let trackDto = BaseItemDto(id: "track-1", name: "Interlude", type: .audio, mediaType: "Audio")
        let episodeDto = BaseItemDto(id: "ep-1", name: "Pilot", type: .episode, seriesName: "Top Gear")
        let viewModel = makeViewModel(itemID: "playlist-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: playlistDto)
            case "/Items/playlist-1/Similar", "/Users/user-1/Items": // BoxSets probe inside collectionsContaining
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Items":
                XCTAssertEqual(request.queryDictionary["userId"], "user-1")
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: [movieDto, trackDto, episodeDto], totalRecordCount: 3)
                )
            case "/Playlists/playlist-1/Users/user-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: false))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.orderedPlaylistItems.map(\.id), ["movie-1", "ep-1"], "server order preserved, audio member dropped")
    }

    // MARK: playlistResumeTarget

    func test_playlistResumeTarget_firstUnplayedMember() async {
        let playlistDto = BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video")
        let watched = BaseItemDto(id: "movie-1", name: "Toy Story", type: .movie, userData: UserItemDataDto(played: true))
        let unwatched = BaseItemDto(id: "movie-2", name: "Cars", type: .movie, userData: UserItemDataDto(played: false))
        let viewModel = makeViewModel(itemID: "playlist-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: playlistDto)
            case "/Items/playlist-1/Similar", "/Users/user-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Items":
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: [watched, unwatched], totalRecordCount: 2)
                )
            case "/Playlists/playlist-1/Users/user-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: false))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.playlistResumeTarget?.id, "movie-2", "movie-1 is already fully played")
    }

    func test_playlistResumeTarget_everyMemberPlayed_fallsBackToFirst() async {
        let playlistDto = BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video")
        let first = BaseItemDto(id: "movie-1", name: "Toy Story", type: .movie, userData: UserItemDataDto(played: true))
        let second = BaseItemDto(id: "movie-2", name: "Cars", type: .movie, userData: UserItemDataDto(played: true))
        let viewModel = makeViewModel(itemID: "playlist-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: playlistDto)
            case "/Items/playlist-1/Similar", "/Users/user-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Items":
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: [first, second], totalRecordCount: 2)
                )
            case "/Playlists/playlist-1/Users/user-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: false))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.playlistResumeTarget?.id, "movie-1", "a full replay starts over from the beginning")
    }

    func test_playlistResumeTarget_nilWhenOrderedPlaylistItemsIsEmpty() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
        }
        await viewModel.load()

        XCTAssertNil(viewModel.playlistResumeTarget)
    }

    func test_loadIfNeeded_doesNotRefetchOnceItemIsPopulated() async {
        let itemDto = BaseItemDto(id: "movie-1", name: "Arrival", type: .movie)
        let viewModel = makeViewModel(itemID: "movie-1")
        var requestCount = 0
        MockURLProtocol.requestHandler = { request in
            requestCount += 1
            if request.url?.path == "/Users/user-1/Items/movie-1" {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        await viewModel.loadIfNeeded()
        let countAfterFirstLoad = requestCount

        await viewModel.loadIfNeeded()
        XCTAssertEqual(requestCount, countAfterFirstLoad, "Should not re-fetch once `item` is already populated")
    }

    // MARK: preloadedItem

    /// `preloadedItem` — the `MediaItem` the pushing hero/poster card
    /// already had in hand — should be visible immediately, before `load()`
    /// or `loadIfNeeded()` ever runs. This is what lets `AssetDetailView`
    /// render a real page (and a zoom navigation transition land on
    /// something real) instead of a spinner the instant the push happens.
    func test_init_withPreloadedItem_seedsItemBeforeAnyLoad() {
        let images = ImageURLBuilder(baseURL: baseURL, accessToken: "tok")
        let preloaded = MediaItem(dto: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie), images: images)

        let viewModel = makeViewModel(itemID: "movie-1", preloadedItem: preloaded)

        XCTAssertEqual(viewModel.item?.id, "movie-1")
        XCTAssertEqual(viewModel.loadState, .idle, "Seeding item shouldn't itself count as having loaded")
    }

    /// Regression test for switching the `loadIfNeeded` guard from "item is
    /// nil" to "loadState == .idle": a preloaded item makes `item` non-nil
    /// immediately, which the old guard would have mistaken for "already
    /// loaded" and skipped fetching the full item (cast, technical details,
    /// similar/collections rails) entirely.
    func test_loadIfNeeded_withPreloadedItem_stillFetchesFullItem() async {
        let images = ImageURLBuilder(baseURL: baseURL, accessToken: "tok")
        let preloaded = MediaItem(dto: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie), images: images)
        let similarDto = BaseItemDto(id: "movie-2", name: "Contact", type: .movie)
        let viewModel = makeViewModel(itemID: "movie-1", preloadedItem: preloaded)
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/movie-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
            case "/Items/movie-1/Similar":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [similarDto], totalRecordCount: 1))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.loadIfNeeded()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.similar.map(\.id), ["movie-2"], "The full fetch should still have run despite the preloaded item")
    }

    // MARK: toggleFavorite(itemID:currentlyFavorite:) / toggleWatched(itemID:currentlyWatched:)

    func test_toggleFavorite_currentlyFalse_favoritesThenPatchesItemFromARefetch() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            if request.url?.path == "/Users/user-1/Items/movie-1" {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.item?.isFavorite, false, "sanity check")

        var favoriteRequestMethod: String?
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/FavoriteItems/movie-1":
                favoriteRequestMethod = request.httpMethod
                return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
            case "/Users/user-1/Items/movie-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "movie-1", name: "Arrival", type: .movie,
                    userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: nil, played: false, isFavorite: true)
                ))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.toggleFavorite(itemID: "movie-1", currentlyFavorite: false)

        XCTAssertEqual(favoriteRequestMethod, "POST", "favoriting (currently false) should POST")
        XCTAssertEqual(viewModel.item?.isFavorite, true, "should reflect the refetch, not just assume the toggle succeeded")
    }

    func test_toggleFavorite_currentlyTrue_sendsDELETE() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
        }
        await viewModel.load()

        var favoriteRequestMethod: String?
        MockURLProtocol.requestHandler = { request in
            if request.url?.path == "/Users/user-1/FavoriteItems/movie-1" {
                favoriteRequestMethod = request.httpMethod
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
        }

        await viewModel.toggleFavorite(itemID: "movie-1", currentlyFavorite: true)

        XCTAssertEqual(favoriteRequestMethod, "DELETE", "unfavoriting (currently true) should DELETE")
    }

    func test_toggleWatched_currentlyFalse_marksWatchedThenPatchesItem() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
        }
        await viewModel.load()

        var watchedRequestMethod: String?
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/PlayedItems/movie-1":
                watchedRequestMethod = request.httpMethod
                return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
            case "/Users/user-1/Items/movie-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "movie-1", name: "Arrival", type: .movie,
                    userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: 100, played: true)
                ))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.toggleWatched(itemID: "movie-1", currentlyWatched: false)

        XCTAssertEqual(watchedRequestMethod, "POST")
        XCTAssertEqual(viewModel.item?.isPlayed, true)
    }

    /// `written` reports a successful write, for a copy of the item the view
    /// model doesn't hold (the Apple TV show page's chosen episode).
    func test_toggleWatched_reportsASuccessfulWrite() async {
        let viewModel = makeViewModel(itemID: "series-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/PlayedItems/episode-9":
                return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
            case "/Users/user-1/Items/episode-9":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "episode-9", name: "Nine", type: .episode,
                    userData: UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 100, played: true)
                ))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        var reported: [Bool] = []
        await viewModel.toggleWatched(itemID: "episode-9", currentlyWatched: false) { reported.append($0) }
        XCTAssertEqual(reported, [true])
    }

    /// `toggleWatched`'s `written`, for the favorite status.
    func test_toggleFavorite_reportsASuccessfulWrite() async {
        let viewModel = makeViewModel(itemID: "series-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/FavoriteItems/episode-9":
                return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
            case "/Users/user-1/Items/episode-9":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "episode-9", name: "Nine", type: .episode,
                    userData: UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 0, played: false, isFavorite: true)
                ))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        var reported: [Bool] = []
        await viewModel.toggleFavorite(itemID: "episode-9", currentlyFavorite: false) { reported.append($0) }
        XCTAssertEqual(reported, [true])
    }

    /// The favorite/watched refetch patches *every* property currently
    /// holding that same id, not just `item` — a Season tapped from
    /// `PlayResumeButtonRow`'s extended menu lives in `seasons`, not `item`.
    func test_toggleFavorite_patchesSeasonsEntryWhenTargetIsASeason() async {
        let seasonDto = BaseItemDto(id: "season-1", name: "Season 1", type: .season)
        let viewModel = makeViewModel(itemID: "series-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "series-1", name: "The Wire", type: .series))
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [seasonDto], totalRecordCount: 1))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.seasons.first?.isFavorite, false, "sanity check")

        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/FavoriteItems/season-1":
                return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
            case "/Users/user-1/Items/season-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "season-1", name: "Season 1", type: .season,
                    userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: nil, played: false, isFavorite: true)
                ))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.toggleFavorite(itemID: "season-1", currentlyFavorite: false)

        XCTAssertEqual(viewModel.seasons.first?.isFavorite, true)
        XCTAssertEqual(viewModel.item?.id, "series-1", "the Series itself (a different id) should be untouched")
    }

    /// The live bug this exists to fix: confirmed against a real server
    /// that a favorite/watched write can return success
    /// immediately but not actually commit server-side for several
    /// *minutes* — an order of magnitude past `userDataCommitPollSchedule`'s
    /// ~13s budget. Before `applyOptimisticFavoriteWatched` existed, the
    /// poll below kept re-fetching that still-stale value and patching it
    /// straight into `item` on *every* attempt (not just once it actually
    /// confirmed), so once the poll gave up, `item` was left showing the
    /// pre-toggle value — indistinguishable from the tap having done
    /// nothing. Same "ignore unconfirmed fetches, keep the known-correct
    /// value" shape as `test_refreshItemAfterOptimisticUpdate_serverNeverCatchesUp_keepsOptimisticValue`
    /// above, for the favorite/watched poll instead of the playback-position
    /// one.
    func test_toggleFavorite_serverNeverConfirms_keepsOptimisticValueRatherThanRegressingToStaleData() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.item?.isFavorite, false, "sanity check")

        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/FavoriteItems/movie-1":
                return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
            case "/Users/user-1/Items/movie-1":
                // The write above returned success, but every re-fetch still
                // reports the server's old, not-yet-committed value — the
                // real, confirmed-live scenario this test pins.
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "movie-1", name: "Arrival", type: .movie,
                    userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: nil, played: false, isFavorite: false)
                ))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.toggleFavorite(itemID: "movie-1", currentlyFavorite: false)

        XCTAssertEqual(
            viewModel.item?.isFavorite, true,
            "the write succeeded, so the optimistic value should stick even though the server never confirmed it"
        )
    }

    // MARK: currentFavoriteWatchedStatus(forItemID:)

    /// `HeroActionButtons` calls this right when a toggle fires rather than
    /// trusting its own button/menu-row closure's captured `MediaItem` — see
    /// this method's doc comment for the real, confirmed toolbar
    /// staleness bug that motivated it. Pins that it actually finds the
    /// right value across all four possible targets, and `nil` for anything
    /// that doesn't match one.
    func test_currentFavoriteWatchedStatus_findsTheRightTargetAmongItemSeriesItemShowPlaybackEpisodeAndSeasons() async {
        let viewModel = await loadedSeriesViewModel(
            nextUpItems: [BaseItemDto(id: "episode-1", name: "Pilot", type: .episode, userData: UserItemDataDto(isFavorite: true))],
            episodesItems: []
        )

        XCTAssertEqual(viewModel.currentFavoriteWatchedStatus(forItemID: "series-1")?.favorite, false, "matches item/seriesItem (same id for a Series-direct page)")
        XCTAssertEqual(viewModel.currentFavoriteWatchedStatus(forItemID: "episode-1")?.favorite, true, "matches showPlaybackEpisode (NextUp)")
        XCTAssertNil(viewModel.currentFavoriteWatchedStatus(forItemID: "nonexistent-id"))
    }

    // MARK: track(_:) / cancelBackgroundWork()

    /// `toggleFavorite`'s confirmation poll can run for up to ~13s
    /// (`refetchFavoriteWatchedTarget`'s retry schedule) — `AssetDetailView`
    /// backing out mid-poll shouldn't leave that running to completion
    /// against a screen nobody's looking at anymore. Simulates that by
    /// never actually confirming the toggle server-side (every refetch
    /// keeps reporting `isFavorite: false`, which would otherwise exhaust
    /// the entire retry schedule) and cancelling shortly after starting —
    /// a `refetchCount` well short of the full schedule is what proves the
    /// poll loop's own `Task.isCancelled` check actually stopped it early,
    /// not just that the outer `Task` was marked cancelled while the loop
    /// kept running regardless.
    func test_cancelBackgroundWork_stopsAnInFlightFavoriteTogglePoll() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            if request.url?.path == "/Users/user-1/Items/movie-1" {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }
        await viewModel.load()

        nonisolated(unsafe) var refetchCount = 0
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/FavoriteItems/movie-1":
                return MockURLProtocol.jsonResponse(for: request, status: 200, body: Data("{}".utf8))
            case "/Users/user-1/Items/movie-1":
                refetchCount += 1
                // Never actually confirms — every attempt still reads
                // `isFavorite: false`, so nothing but cancellation would
                // ever stop this loop short of its full 7-attempt schedule.
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "movie-1", name: "Arrival", type: .movie,
                    userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: nil, played: false, isFavorite: false)
                ))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        let task = Task { await viewModel.toggleFavorite(itemID: "movie-1", currentlyFavorite: false) }
        viewModel.track(task)
        // The poll has begun once its first re-fetch has been asked.
        try? await waitUntil { refetchCount >= 1 }
        viewModel.cancelBackgroundWork()
        await task.value

        XCTAssertLessThan(refetchCount, 7, "cancellation should stop the poll well before exhausting its full retry schedule")
    }

    // MARK: selectEpisode(_:)

    /// `SeasonEpisodeList`'s row-text tap (as opposed to its play button) —
    /// switches `item` to the tapped episode in place, on a Series-direct
    /// page, without touching `seriesID`/`seasons` (still the same Show).
    /// Does update `preselectedSeasonID` to the tapped episode's own season
    /// — a same-value reassignment for this caller specifically (the tapped
    /// episode is always within whichever season is already selected), but
    /// see `selectEpisode`'s doc comment for why that's not true of
    /// every caller.
    func test_selectEpisode_swapsItemToTheEpisodeWithoutTouchingSeriesOrSeasons() async {
        let viewModel = await loadedSeriesViewModel(nextUpItems: [], episodesItems: [])
        let selectedEpisodeDto = BaseItemDto(id: "ep-7", name: "Ep 7", type: .episode, seasonId: "season-1")
        MockURLProtocol.requestHandler = { request in
            guard request.url?.path == "/Users/user-1/Items/ep-7" else {
                XCTFail("selectEpisode should fetch the tapped episode's own full item — got \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: selectedEpisodeDto)
        }

        await viewModel.selectEpisode("ep-7")

        XCTAssertEqual(viewModel.item?.id, "ep-7")
        XCTAssertEqual(viewModel.item?.kind, .episode)
        XCTAssertEqual(viewModel.seriesID, "series-1", "shouldn't change — still browsing the same show")
        XCTAssertEqual(viewModel.preselectedSeasonID, "season-1", "should follow the tapped episode's own season")
    }

    /// Regression test for `refreshItem()`'s `displayedItemID` guard (see
    /// that property's doc comment): after `selectEpisode(_:)`, the page is
    /// displaying an episode the view model wasn't even constructed with —
    /// `refreshItem()` (called after a playback session) has to re-fetch
    /// *that* episode, not fall back to the original `itemID`.
    func test_refreshItem_afterSelectEpisode_refetchesTheSelectedEpisodeNotTheOriginalItemID() async {
        let viewModel = await loadedSeriesViewModel(nextUpItems: [], episodesItems: [])
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "ep-7", name: "Ep 7", type: .episode))
        }
        await viewModel.selectEpisode("ep-7")

        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/ep-7":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "ep-7", name: "Ep 7", type: .episode,
                    userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: 100, played: true)
                ))
            case "/Shows/series-1/Episodes":
                // The show's watched episodes, re-read after playback (#437).
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("refreshItem() should re-fetch ep-7 (the selected episode), not series-1 — got \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.refreshItem()

        XCTAssertEqual(viewModel.item?.id, "ep-7")
        XCTAssertEqual(viewModel.item?.isPlayed, true)
    }

    // MARK: refreshItem()

    /// Regression test for the Season case: `load()` swaps `item` to the
    /// parent Series' own DTO (see `test_load_season_...` above), so
    /// `refreshItem()` must re-fetch the *Series* afterward, not the
    /// originally-tapped Season — re-fetching `itemID` there would silently
    /// overwrite `item` with the Season's own (much sparser) DTO instead.
    func test_refreshItem_afterSeasonLoad_refetchesTheParentSeriesNotTheTappedSeason() async {
        let seasonDto = BaseItemDto(id: "season-2", name: "Season 2", type: .season, seriesId: "series-1")
        let seriesDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let refreshedSeriesDto = BaseItemDto(
            id: "series-1", name: "The Wire", type: .series,
            userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: 50, played: false)
        )
        let viewModel = makeViewModel(itemID: "season-2")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/season-2":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: seasonDto)
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: seriesDto)
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.item?.id, "series-1", "sanity check — see test_load_season_... above")

        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: refreshedSeriesDto)
            case "/Shows/series-1/Episodes":
                // `refreshItem()` also re-resolves `showPlaybackEpisode` —
                // its own tests cover that; here it just needs tolerating
                // so it doesn't trip the `default` XCTFail below.
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("refreshItem() should re-fetch the Series (series-1), not the tapped Season (season-2) — got \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.refreshItem()

        XCTAssertEqual(viewModel.item?.id, "series-1")
        XCTAssertEqual(viewModel.item?.dto.userData?.playedPercentage, 50)
    }

    /// A movie played directly from `CollectionItemList`'s own play button
    /// never pushes into that movie's own detail page, so it never goes
    /// through *that* page's `refreshItem()` — this page's own `refreshItem()`
    /// (fired when its `fullScreenCover` closes, same as any other item)
    /// has to re-fetch `collectionItems` itself so the played movie's
    /// watched/progress overlay updates once the player closes.
    func test_refreshItem_boxSet_refetchesCollectionItems() async {
        let collectionDto = BaseItemDto(id: "collection-1", name: "The Trilogy", type: .boxSet)
        let movieDto = BaseItemDto(id: "movie-1", name: "Part One", type: .movie)
        // `played: true` differs from the initial load's `nil` (no
        // `userData` at all) — what actually makes the poll loop below
        // break after its very first attempt instead of exhausting its
        // whole schedule; the BoxSet's own `played` value itself isn't
        // otherwise meaningful to this test.
        let refreshedCollectionDto = BaseItemDto(
            id: "collection-1", name: "The Trilogy", type: .boxSet,
            userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: nil, played: true)
        )
        let updatedMovieDto = BaseItemDto(
            id: "movie-1", name: "Part One", type: .movie,
            userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: nil, played: true)
        )
        let viewModel = makeViewModel(itemID: "collection-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/collection-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: collectionDto)
            case "/Items/collection-1/Similar":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Users/user-1/Items":
                if request.queryDictionary["ParentId"] == "collection-1" {
                    return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [movieDto], totalRecordCount: 1))
                }
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.collectionItems.first?.isPlayed, false, "sanity check")

        // Differs from the initial (all-nil) userData on the very first
        // poll attempt, same trick every other `refreshItem()` test in this
        // file uses to keep the poll loop from actually running out its
        // full schedule.
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/collection-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: refreshedCollectionDto)
            case "/Users/user-1/Items":
                XCTAssertEqual(request.queryDictionary["ParentId"], "collection-1")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [updatedMovieDto], totalRecordCount: 1))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.refreshItem()

        XCTAssertEqual(viewModel.collectionItems.map(\.id), ["movie-1"])
        XCTAssertEqual(viewModel.collectionItems.first?.isPlayed, true)
    }

    /// `orderedPlaylistItems`' own refresh — same reasoning/shape as
    /// `test_refreshItem_boxSet_refetchesCollectionItems` just above: this
    /// page's own item poll never "catches up" for a Playlist either, so
    /// `refreshItem()` re-fetches `/Playlists/{id}/Items` unconditionally
    /// once that poll finishes, keeping `playlistResumeTarget` current
    /// after a playback session closes.
    func test_refreshItem_playlist_refetchesOrderedPlaylistItems() async {
        let playlistDto = BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video")
        let movieDto = BaseItemDto(id: "movie-1", name: "Toy Story", type: .movie, userData: UserItemDataDto(played: false))
        let refreshedPlaylistDto = BaseItemDto(
            id: "playlist-1", name: "Movie Night", type: .playlist,
            userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: nil, played: true), mediaType: "Video"
        )
        let updatedMovieDto = BaseItemDto(
            id: "movie-1", name: "Toy Story", type: .movie,
            userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: nil, played: true)
        )
        let viewModel = makeViewModel(itemID: "playlist-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: playlistDto)
            case "/Items/playlist-1/Similar", "/Users/user-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [movieDto], totalRecordCount: 1))
            case "/Playlists/playlist-1/Users/user-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: false))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.orderedPlaylistItems.first?.isPlayed, false, "sanity check")

        // Differs from the initial (all-nil) userData on the very first
        // poll attempt, same trick `test_refreshItem_boxSet_refetchesCollectionItems`
        // uses to keep the poll loop from running out its full schedule.
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: refreshedPlaylistDto)
            case "/Playlists/playlist-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [updatedMovieDto], totalRecordCount: 1))
            case "/Playlists/playlist-1/Users/user-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: true))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.refreshItem()

        XCTAssertEqual(viewModel.orderedPlaylistItems.map(\.id), ["movie-1"])
        XCTAssertEqual(viewModel.orderedPlaylistItems.first?.isPlayed, true)
    }

    // MARK: canEditPlaylist / removeFromPlaylist

    func test_load_playlist_fetchesCanEditPlaylist() async {
        let playlistDto = BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video")
        let viewModel = makeViewModel(itemID: "playlist-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: playlistDto)
            case "/Items/playlist-1/Similar", "/Users/user-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Users/user-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: true))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertTrue(viewModel.canEditPlaylist)
    }

    /// A 404 ("no permission record") should read as "not permitted" —
    /// the same fail-closed direction `MediaItem.canDelete` defaults to
    /// when its own field is absent.
    func test_load_playlist_noPermissionRecord_canEditPlaylistIsFalse() async {
        let playlistDto = BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video")
        let viewModel = makeViewModel(itemID: "playlist-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: playlistDto)
            case "/Items/playlist-1/Similar", "/Users/user-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Users/user-1":
                return MockURLProtocol.jsonResponse(for: request, status: 404, body: Data())
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertFalse(viewModel.canEditPlaylist)
    }

    /// Removes the row keyed to `playlistItemID`, not the shared
    /// underlying item `id` — the same item appearing in the playlist
    /// twice must let one copy be removed independently of the other.
    func test_removeFromPlaylist_success_removesOnlyTheTargetedEntry() async throws {
        let playlistDto = BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video")
        let first = BaseItemDto(id: "movie-1", name: "Toy Story", type: .movie, playlistItemId: "entry-1")
        let second = BaseItemDto(id: "movie-1", name: "Toy Story", type: .movie, playlistItemId: "entry-2")
        let viewModel = makeViewModel(itemID: "playlist-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: playlistDto)
            case "/Items/playlist-1/Similar", "/Users/user-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [first, second], totalRecordCount: 2))
            case "/Playlists/playlist-1/Users/user-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: true))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.orderedPlaylistItems.count, 2, "sanity check — same item, two distinct playlist rows")

        // Asserted afterwards via `MockURLProtocol.lastRequest`, not a
        // local var captured by this closure — the closure runs off the
        // main actor (see that type's doc comment), and capturing a
        // local from this `@MainActor` test function here hangs the test
        // (confirmed live: the closure never returns, and the run times
        // out with no crash message at all).
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        try await viewModel.removeFromPlaylist(viewModel.orderedPlaylistItems[1])

        XCTAssertEqual(MockURLProtocol.lastRequest?.queryDictionary["entryIds"], "entry-2")
        XCTAssertEqual(viewModel.orderedPlaylistItems.map(\.playlistItemID), ["entry-1"], "only the removed row is gone; the duplicate survives")
    }

    /// The "optimistic update that can never regress" shape: a failed
    /// removal reinserts the item rather than leaving the row gone with
    /// nothing to show for it.
    func test_removeFromPlaylist_serverFailure_reinsertsAndRethrows() async throws {
        let playlistDto = BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video")
        let first = BaseItemDto(id: "movie-1", name: "Toy Story", type: .movie, playlistItemId: "entry-1")
        let second = BaseItemDto(id: "movie-2", name: "Cars", type: .movie, playlistItemId: "entry-2")
        let viewModel = makeViewModel(itemID: "playlist-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: playlistDto)
            case "/Items/playlist-1/Similar", "/Users/user-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [first, second], totalRecordCount: 2))
            case "/Playlists/playlist-1/Users/user-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: true))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()

        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 403, body: Data())
        }

        let target = viewModel.orderedPlaylistItems[0]
        do {
            try await viewModel.removeFromPlaylist(target)
            XCTFail("Expected .notPermitted")
        } catch JellyfinAPIError.notPermitted {
            // expected
        } catch {
            XCTFail("Expected .notPermitted, got \(error)")
        }

        XCTAssertEqual(viewModel.orderedPlaylistItems.map(\.playlistItemID), ["entry-1", "entry-2"], "the removed row is put back")
    }

    /// Regression test for a live bug report: resuming a movie, scrubbing
    /// to a different position, and exiting within a few
    /// seconds left the detail page's progress bar showing the pre-scrub
    /// position, even though the server had actually committed the new one
    /// correctly (confirmed by Resume itself picking up the right spot).
    /// Simulates the server needing a few poll attempts before it reflects
    /// the change — `userDataCommitPollSchedule`'s whole reason for
    /// existing — pinning that `refreshItem()` actually keeps polling
    /// rather than giving up after the first miss.
    /// #528: a return from the background fetches once, even when nothing
    /// changed, rather than running the commit poll's seven attempts.
    func test_refreshItem_withASingleStepSchedule_fetchesOnce() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        var fetches = 0
        MockURLProtocol.requestHandler = { request in
            if request.url?.path == "/Users/user-1/Items/movie-1" { fetches += 1 }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
        }
        await viewModel.load()
        fetches = 0

        await viewModel.refreshItem(pollSchedule: [0])

        XCTAssertEqual(fetches, 1)
    }

    func test_refreshItem_serverConfirmsOnALaterAttempt_stillPicksUpTheChange() async {
        let staleTicks: Int64 = 10_000_000_000 // 1000s / ~16.7min
        let updatedTicks: Int64 = 90_000_000_000 // 9000s / 150min
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                id: "movie-1", name: "Saving Private Ryan", type: .movie,
                userData: UserItemDataDto(playbackPositionTicks: staleTicks, playedPercentage: 10, played: false)
            ))
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.item?.dto.userData?.playbackPositionTicks, staleTicks, "sanity check")

        var attempt = 0
        MockURLProtocol.requestHandler = { request in
            guard request.url?.path == "/Users/user-1/Items/movie-1" else {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
            attempt += 1
            // First two attempts still return the pre-scrub position, as if
            // the server hasn't committed the write yet — only the third
            // reflects the real, scrubbed-to position.
            let ticks = attempt < 3 ? staleTicks : updatedTicks
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                id: "movie-1", name: "Saving Private Ryan", type: .movie,
                userData: UserItemDataDto(playbackPositionTicks: ticks, playedPercentage: 10, played: false)
            ))
        }

        await viewModel.refreshItem()

        XCTAssertEqual(attempt, 3, "should have kept polling past the first two stale responses")
        XCTAssertEqual(viewModel.item?.dto.userData?.playbackPositionTicks, updatedTicks)
    }

    /// Regression test for the actual live bug, found after the two tests
    /// above shipped and the reported symptom persisted unchanged: those
    /// tests only exercised `refreshItem()` on its own —
    /// in real usage it always runs immediately after
    /// `applyOptimisticPlaybackPosition(_:)`, from the same close-and-return
    /// flow, and *that* combination had a real bug neither test caught.
    /// `refreshItem()`'s poll captured its "did this change?" baseline from
    /// `item` *after* the optimistic update had already set it to the
    /// correct new position — so the poll's first attempt, which almost
    /// always still gets the server's old, not-yet-committed value back,
    /// looked like "a change" against that baseline and got adopted
    /// immediately, silently undoing the optimistic fix. This pins the fix:
    /// a stale first/second attempt must be ignored, and only a fetch that's
    /// actually caught up (within `optimisticPositionTolerance`) gets adopted.
    func test_refreshItemAfterOptimisticUpdate_ignoresStaleFetchesUntilServerCatchesUp() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                id: "movie-1", name: "Saving Private Ryan", type: .movie, runTimeTicks: 10_000 * 10_000_000,
                userData: UserItemDataDto(playbackPositionTicks: 1_000 * 10_000_000, playedPercentage: 10, played: false)
            ))
        }
        await viewModel.load()

        // What `PlayerView.close()` does immediately on exit, before
        // `refreshItem()` even starts.
        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "movie-1", positionSeconds: 9000, durationSeconds: 10_000))
        XCTAssertEqual(viewModel.item?.resumePositionSeconds, 9000, "sanity check")

        var attempt = 0
        MockURLProtocol.requestHandler = { request in
            guard request.url?.path == "/Users/user-1/Items/movie-1" else {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
            attempt += 1
            // First two attempts are the server's old, not-yet-committed
            // position (the case that used to get wrongly adopted); only
            // the third has actually caught up.
            let ticks: Int64 = attempt < 3 ? 1_000 * 10_000_000 : 9000 * 10_000_000
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                id: "movie-1", name: "Saving Private Ryan", type: .movie, runTimeTicks: 10_000 * 10_000_000,
                userData: UserItemDataDto(playbackPositionTicks: ticks, playedPercentage: 10, played: false)
            ))
        }

        await viewModel.refreshItem()

        XCTAssertEqual(attempt, 3, "should have ignored the first two stale fetches rather than adopting the first one")
        XCTAssertEqual(viewModel.item?.resumePositionSeconds, 9000)
    }

    /// Same setup, but the server never catches up within the whole poll
    /// window — the known-correct optimistic value should stay on screen
    /// rather than the loop falling back to whatever stale data it last saw.
    func test_refreshItemAfterOptimisticUpdate_serverNeverCatchesUp_keepsOptimisticValue() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                id: "movie-1", name: "Saving Private Ryan", type: .movie, runTimeTicks: 10_000 * 10_000_000,
                userData: UserItemDataDto(playbackPositionTicks: 1_000 * 10_000_000, playedPercentage: 10, played: false)
            ))
        }
        await viewModel.load()
        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "movie-1", positionSeconds: 9000, durationSeconds: 10_000))

        MockURLProtocol.requestHandler = { request in
            guard request.url?.path == "/Users/user-1/Items/movie-1" else {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                id: "movie-1", name: "Saving Private Ryan", type: .movie, runTimeTicks: 10_000 * 10_000_000,
                userData: UserItemDataDto(playbackPositionTicks: 1_000 * 10_000_000, playedPercentage: 10, played: false)
            ))
        }

        await viewModel.refreshItem()

        XCTAssertEqual(viewModel.item?.resumePositionSeconds, 9000, "should keep the known-correct optimistic value rather than regress to stale server data")
    }

    /// `SeasonEpisodeList` folds `episodeListRefreshToken` into its own
    /// episode-list fetch so a just-finished episode's row (progress bar/
    /// watched state) doesn't sit stale after returning from the player —
    /// see that property's doc comment. Pinning that it actually
    /// changes on every `refreshItem()` call is what that wiring depends on.
    func test_refreshItem_changesEpisodeListRefreshToken() async {
        let viewModel = await loadedSeriesViewModel(nextUpItems: [], episodesItems: [])
        let tokenBefore = viewModel.episodeListRefreshToken
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "series-1", name: "The Wire", type: .series))
        }

        await viewModel.refreshItem()

        XCTAssertNotEqual(viewModel.episodeListRefreshToken, tokenBefore)
    }

    // MARK: applyOptimisticPlaybackPosition(_:)

    /// The direct fix for the same live bug report above: rather than rely
    /// on any poll to catch up, `PlayerView` reports its own final position
    /// back immediately, and this applies it synchronously — no network
    /// round trip, nothing to race.
    func test_applyOptimisticPlaybackPosition_matchingItem_updatesResumePositionImmediately() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                id: "movie-1", name: "Saving Private Ryan", type: .movie, runTimeTicks: 100 * 10_000_000,
                userData: UserItemDataDto(playbackPositionTicks: 10 * 10_000_000, playedPercentage: 10, played: false)
            ))
        }
        await viewModel.load()

        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "movie-1", positionSeconds: 90, durationSeconds: 100))

        XCTAssertEqual(viewModel.item?.resumePositionSeconds, 90)
    }

    /// Show content's Play/Resume button targets `showPlaybackEpisode`, not
    /// `item` (the Show itself) — see `PlayResumeButtonRow.targetEpisode`'s
    /// doc comment — so that's what a playback session for one of its
    /// episodes needs to patch instead.
    func test_applyOptimisticPlaybackPosition_matchingShowPlaybackEpisode_updatesIt() async {
        let episodeDto = BaseItemDto(
            id: "ep-4", name: "Old Cases", type: .episode, runTimeTicks: 100 * 10_000_000,
            userData: UserItemDataDto(playbackPositionTicks: 10 * 10_000_000, playedPercentage: 10, played: false)
        )
        let viewModel = await loadedSeriesViewModel(nextUpItems: [episodeDto], episodesItems: [])
        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-4", "sanity check")

        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "ep-4", positionSeconds: 90, durationSeconds: 100))

        XCTAssertEqual(viewModel.showPlaybackEpisode?.resumePositionSeconds, 90)
        XCTAssertNil(viewModel.item?.resumePositionSeconds, "item is the Series itself here, not the episode — shouldn't be touched")
    }

    /// A playlist's main Play/Resume button targets `playlistResumeTarget`
    /// (one of `orderedPlaylistItems`), not `item` (the Playlist itself,
    /// which has no `MediaSources`/resume position of its own) — see
    /// `PlaylistDetailView`'s doc comment — so that's the array a
    /// just-closed playback session needs to patch.
    func test_applyOptimisticPlaybackPosition_matchingOrderedPlaylistItem_updatesIt() async {
        let playlistDto = BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video")
        let movieDto = BaseItemDto(
            id: "movie-1", name: "Toy Story", type: .movie, runTimeTicks: 100 * 10_000_000,
            userData: UserItemDataDto(playbackPositionTicks: 10 * 10_000_000, playedPercentage: 10, played: false)
        )
        let viewModel = makeViewModel(itemID: "playlist-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/playlist-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: playlistDto)
            case "/Items/playlist-1/Similar", "/Users/user-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Playlists/playlist-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [movieDto], totalRecordCount: 1))
            case "/Playlists/playlist-1/Users/user-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: false))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()

        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "movie-1", positionSeconds: 90, durationSeconds: 100))

        XCTAssertEqual(viewModel.orderedPlaylistItems.first?.resumePositionSeconds, 90)
    }

    func test_applyOptimisticPlaybackPosition_nonMatchingItemID_isANoOp() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                id: "movie-1", name: "Saving Private Ryan", type: .movie,
                userData: UserItemDataDto(playbackPositionTicks: 10 * 10_000_000)
            ))
        }
        await viewModel.load()

        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "some-other-item", positionSeconds: 90, durationSeconds: 100))

        XCTAssertEqual(viewModel.item?.resumePositionSeconds, 10)
    }

    // MARK: showPlaybackEpisode

    private func loadedSeriesViewModel(nextUpItems: [BaseItemDto], episodesItems: [BaseItemDto]) async -> AssetDetailViewModel {
        let itemDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let seasonDto = BaseItemDto(id: "season-1", name: "Season 1", type: .season)
        let viewModel = makeViewModel(itemID: "series-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [seasonDto], totalRecordCount: 1))
            case "/Items/series-1/Similar", "/Users/user-1/Items":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            case "/Shows/NextUp":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: nextUpItems, totalRecordCount: nextUpItems.count))
            case "/Shows/series-1/Episodes":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: episodesItems, totalRecordCount: episodesItems.count))
            default:
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()
        return viewModel
    }

    /// More Actions offers the episode Play starts for deletion, gated on its
    /// `CanDelete`, which Jellyfin leaves out unless `Fields` names it. Both
    /// lookups ask: NextUp, and the first-episode fallback.
    func test_load_showPlaybackEpisode_asksForCanDelete() async {
        for usesNextUp in [true, false] {
            let itemDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
            let seasonDto = BaseItemDto(id: "season-1", name: "Season 1", type: .season)
            let viewModel = makeViewModel(itemID: "series-1")
            MockURLProtocol.requestHandler = { request in
                // No closure here: one would inherit the test's main-actor
                // isolation and trap on URLSession's queue.
                var episodeDto = BaseItemDto(id: "episode-1", name: "Pilot", type: .episode)
                if request.url?.query?.contains("CanDelete") == true { episodeDto.canDelete = true }
                switch request.url?.path {
                case "/Users/user-1/Items/series-1":
                    return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
                case "/Shows/series-1/Seasons":
                    return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [seasonDto], totalRecordCount: 1))
                case "/Shows/NextUp" where usesNextUp, "/Shows/series-1/Episodes" where !usesNextUp:
                    return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [episodeDto], totalRecordCount: 1))
                default:
                    return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
                }
            }
            await viewModel.load()
            XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "episode-1", "NextUp: \(usesNextUp)")
            XCTAssertEqual(viewModel.showPlaybackEpisode?.canDelete, true, "NextUp: \(usesNextUp)")
        }
    }

    /// The Apple TV's player is presented full screen, which takes the page
    /// beneath out of the window and cancels its `.task`. A page pushed under
    /// the player (Home's hero, Benjamin, 2026-10-04) lost its load that way:
    /// the show's episode lookups failed quietly and Play never appeared.
    func test_loadIfNeeded_finishesWhenTheCallerIsCancelled() async {
        let itemDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let seasonDto = BaseItemDto(id: "season-1", name: "Season 1", type: .season)
        let nextUpDto = BaseItemDto(id: "episode-1", name: "Pilot", type: .episode)
        let viewModel = makeViewModel(itemID: "series-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [seasonDto], totalRecordCount: 1))
            case "/Shows/NextUp":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [nextUpDto], totalRecordCount: 1))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        let caller = Task { await viewModel.loadIfNeeded() }
        caller.cancel()
        await caller.value
        // A caller arriving later joins the load still in flight.
        await viewModel.loadIfNeeded()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "episode-1")
    }

    /// Episode-content counterpart to `loadedSeriesViewModel` above — `item`
    /// is the episode itself (`itemID`'s own `.episode` DTO), not the Show.
    private func loadedEpisodeViewModel(itemID: String = "ep-5", seasonId: String = "season-1") async -> AssetDetailViewModel {
        let episodeDto = BaseItemDto(id: itemID, name: "Ep 5", type: .episode, seriesId: "series-1", seasonId: seasonId)
        let seriesDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let viewModel = makeViewModel(itemID: itemID)
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/\(itemID)":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: episodeDto)
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: seriesDto)
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()
        return viewModel
    }

    func test_load_movie_showPlaybackEpisodeStaysNil() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            if request.url?.path == "/Users/user-1/Items/movie-1" {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie))
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }

        await viewModel.load()

        XCTAssertNil(viewModel.showPlaybackEpisode)
    }

    func test_load_seriesDirect_showPlaybackEpisode_prefersNextUpOverFirstEpisode() async {
        let nextUpEpisode = BaseItemDto(id: "ep-5", name: "Ep 5", type: .episode)
        let viewModel = await loadedSeriesViewModel(nextUpItems: [nextUpEpisode], episodesItems: [])

        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-5")
    }

    func test_load_seriesDirect_showPlaybackEpisode_fallsBackToFirstEpisodeOfFirstSeasonWhenNoNextUp() async {
        let firstEpisode = BaseItemDto(id: "ep-1", name: "Ep 1", type: .episode)
        let viewModel = await loadedSeriesViewModel(nextUpItems: [], episodesItems: [firstEpisode])

        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-1")
    }

    /// An empty first season must not hide the episodes after it: with no
    /// NextUp, the target is the first episode of the first season that has any.
    func test_load_seriesDirect_showPlaybackEpisode_skipsAnEmptyFirstSeason() async {
        let itemDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let seasons = [
            BaseItemDto(id: "season-1", name: "Season 1", type: .season),
            BaseItemDto(id: "season-2", name: "Season 2", type: .season),
        ]
        let secondSeasonEpisode = BaseItemDto(id: "ep-2-1", name: "Ep 1", type: .episode, seriesId: "series-1", seasonId: "season-2")
        let viewModel = makeViewModel(itemID: "series-1")
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: itemDto)
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: seasons, totalRecordCount: 2))
            case "/Shows/series-1/Episodes":
                // A plain substring check, not a `first(where:)` over query
                // items — see the Season-tap test below for why a closure
                // can't run in here.
                let episodes = (request.url?.query ?? "").contains("seasonId=season-2") ? [secondSeasonEpisode] : []
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: episodes, totalRecordCount: episodes.count))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-2-1")
        XCTAssertFalse(viewModel.isShowWithoutPlayableEpisode)
        // The episode list opens where Play points, not on the empty season.
        XCTAssertEqual(viewModel.initialSeasonID, "season-2")
    }

    /// A Series whose seasons exist but hold no episodes — seen live on a show
    /// the server had listed ahead of any episode arriving.
    func test_load_seriesWithNoEpisodes_isShowWithoutPlayableEpisode() async {
        let viewModel = await loadedSeriesViewModel(nextUpItems: [], episodesItems: [])

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertNil(viewModel.showPlaybackEpisode)
        XCTAssertTrue(viewModel.isShowWithoutPlayableEpisode)
        // Nothing to point at, so the first season once loading is done.
        XCTAssertEqual(viewModel.initialSeasonID, "season-1")
    }

    /// NextUp's pick further into a show opens the list on its season too.
    func test_load_seriesDirect_initialSeasonID_followsNextUpsSeason() async {
        let nextUpEpisode = BaseItemDto(id: "ep-5", name: "Ep 5", type: .episode, seriesId: "series-1", seasonId: "season-3")
        let viewModel = await loadedSeriesViewModel(nextUpItems: [nextUpEpisode], episodesItems: [])

        XCTAssertEqual(viewModel.initialSeasonID, "season-3")
    }

    func test_load_seriesWithEpisodes_isNotShowWithoutPlayableEpisode() async {
        let firstEpisode = BaseItemDto(id: "ep-1", name: "Ep 1", type: .episode)
        let viewModel = await loadedSeriesViewModel(nextUpItems: [], episodesItems: [firstEpisode])

        XCTAssertFalse(viewModel.isShowWithoutPlayableEpisode)
    }

    /// Episode content plays `item` itself, so a `nil` `showPlaybackEpisode`
    /// there says nothing about playability.
    func test_load_episode_isNotShowWithoutPlayableEpisode() async {
        let viewModel = await loadedEpisodeViewModel()

        XCTAssertNil(viewModel.showPlaybackEpisode)
        XCTAssertFalse(viewModel.isShowWithoutPlayableEpisode)
    }

    /// The crux of the "clearer Play/Resume CTA" feature: NextUp returning
    /// an in-progress episode (Jellyfin's own resume-in-place semantics —
    /// see `showPlaybackEpisode`'s doc comment) has to carry that episode's
    /// *own* `userData` through into `showPlaybackEpisode`, not just its id
    /// — `PlayResumeButtonRow` reads `effectiveItem.canResume` straight
    /// off it to decide "Resume SXX:EYY" vs. "Play SXX:EYY".
    func test_load_seriesDirect_showPlaybackEpisode_carriesThroughItsOwnWatchedState() async {
        let inProgressEpisode = BaseItemDto(
            id: "ep-5", name: "Ep 5", type: .episode,
            userData: UserItemDataDto(playbackPositionTicks: 1_000_000, playedPercentage: 40, played: false)
        )
        let viewModel = await loadedSeriesViewModel(nextUpItems: [inProgressEpisode], episodesItems: [])

        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-5")
        XCTAssertTrue(viewModel.showPlaybackEpisode?.canResume ?? false)
    }

    /// A Season tapped directly always targets *that season's own* first
    /// episode — confirmed behavior (not NextUp/"most recently watched
    /// across the whole show"): a Season tap reads as "start this season",
    /// not "continue the show overall". The `/Shows/NextUp` handler below
    /// would resolve to a *different* episode (`ep-5`) if it were ever
    /// consulted — asserting `ep-9` (from the season-scoped Episodes call)
    /// instead proves NextUp genuinely isn't part of this path, not just
    /// that the query happened to agree.
    ///
    /// Assertions run *after* `load()` returns, not inside the
    /// `requestHandler` closure itself — `MockURLProtocol` invokes it off
    /// the main actor, and running *any* closure literal there (not just an
    /// XCTest assertion — a plain `{ $0.name == "seasonId" }` predicate
    /// passed to `.first(where:)` triggers the identical trap) crashes
    /// with `swift_task_checkIsolatedSwift`, confirmed via a real crash
    /// log. Capturing only the plain `URL`/`Bool` values inside the
    /// handler and doing every closure-based computation (parsing the
    /// query string, then the assertions) back on the test method's own
    /// (`@MainActor`) context after `await` resumes is what avoids it —
    /// same reasoning as `requestCount` in
    /// `test_loadIfNeeded_doesNotRefetchOnceItemIsPopulated` above, just
    /// extended to cover *any* closure, not only assertion macros.
    func test_load_season_showPlaybackEpisode_targetsFirstEpisodeOfThatSeasonSpecifically() async {
        let seasonDto = BaseItemDto(id: "season-2", name: "Season 2", type: .season, seriesId: "series-1")
        let seriesDto = BaseItemDto(id: "series-1", name: "The Wire", type: .series)
        let season2FirstEpisode = BaseItemDto(id: "ep-9", name: "Ep 9", type: .episode)
        let unrelatedNextUpEpisode = BaseItemDto(id: "ep-5", name: "Ep 5", type: .episode)
        let viewModel = makeViewModel(itemID: "season-2")
        var capturedEpisodesRequestURL: URL?
        var nextUpWasConsulted = false
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/season-2":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: seasonDto)
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: seriesDto)
            case "/Shows/series-1/Episodes":
                // The season-scoped lookup, not the show-wide one All Watched
                // (#437) makes.
                if request.url?.query?.contains("seasonId") == true { capturedEpisodesRequestURL = request.url }
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [season2FirstEpisode], totalRecordCount: 1))
            case "/Shows/NextUp":
                nextUpWasConsulted = true
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [unrelatedNextUpEpisode], totalRecordCount: 1))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.load()

        let seasonIdParam = capturedEpisodesRequestURL.flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems
        }?.first(where: { $0.name == "seasonId" })?.value
        XCTAssertEqual(seasonIdParam, "season-2", "should query episodes for the tapped season specifically")
        XCTAssertFalse(nextUpWasConsulted, "Season-linked load() shouldn't consult NextUp at all")
        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-9")
    }

    /// `refreshItem()` also re-resolves `showPlaybackEpisode` for Show
    /// content, not just `item` itself — the previously-resolved episode
    /// may have just been fully watched, changing what NextUp should now
    /// point at.
    func test_refreshItem_seriesDirect_reResolvesShowPlaybackEpisode() async {
        let firstNextUp = BaseItemDto(id: "ep-5", name: "Ep 5", type: .episode)
        let viewModel = await loadedSeriesViewModel(nextUpItems: [firstNextUp], episodesItems: [])
        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-5", "sanity check")

        let secondNextUp = BaseItemDto(id: "ep-6", name: "Ep 6", type: .episode)
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "series-1", name: "The Wire", type: .series,
                    userData: UserItemDataDto(playbackPositionTicks: nil, playedPercentage: 20, played: false)
                ))
            case "/Shows/NextUp":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [secondNextUp], totalRecordCount: 1))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.refreshItem()

        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-6")
    }

    // MARK: advanceToNextEpisodeIfCompleted() (refreshItem()'s next-episode advance)

    /// The user-facing feature this all exists for: once the server
    /// confirms a just-played episode is fully watched, and
    /// Jellyfin's own NextUp resolves to a *different* episode, the detail
    /// page should advance to show it — instead of sitting on the
    /// just-finished episode until the user manually picks the next one.
    /// Covers the Episode-content entry point (deep link, Home's Continue
    /// Watching, `selectEpisode`); `test_refreshItem_seriesDirect_confirmedPlayed_advancesPageToNextEpisode`
    /// below covers the Series-direct entry point.
    ///
    /// Also exercises the season-boundary case: `ep-6` (the resolved next
    /// episode) is in a *different* season than `ep-5` (the one just
    /// finished) — `preselectedSeasonID` should follow it, which is what
    /// `ShowDetailView`'s own `.onChange(of: viewModel.item?.id)` then uses
    /// to keep its season picker in sync.
    func test_refreshItem_episodeContent_confirmedPlayed_advancesToNextEpisode() async {
        let viewModel = await loadedEpisodeViewModel()
        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "ep-5", positionSeconds: 1400, durationSeconds: 1400))

        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/ep-5":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "ep-5", name: "Ep 5", type: .episode, seriesId: "series-1", seasonId: "season-1",
                    userData: UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 100, played: true)
                ))
            case "/Shows/NextUp":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(
                    items: [BaseItemDto(id: "ep-6", name: "Ep 6", type: .episode, seriesId: "series-1", seasonId: "season-2")],
                    totalRecordCount: 1
                ))
            case "/Users/user-1/Items/ep-6":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "ep-6", name: "Ep 6", type: .episode, seriesId: "series-1", seasonId: "season-2"
                ))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.refreshItem()

        XCTAssertEqual(viewModel.item?.id, "ep-6", "should advance to the resolved next episode")
        XCTAssertEqual(viewModel.preselectedSeasonID, "season-2", "should track the new episode's own season, crossing the boundary from season-1")
    }

    /// Same confirmation as the Episode-content test above, but starting
    /// from a Series-direct page — see `advanceToNextEpisodeIfCompleted`'s
    /// own doc comment for why this is the *same* mechanism, not a special
    /// case: `isEpisodeContent` is purely `item?.kind == .episode`, so once
    /// `item` swaps to the resolved next episode, the page becomes Episode
    /// content with no further branching needed.
    ///
    /// The Series' own DTO (`series-1`, what the *other* concurrent poll in
    /// `refreshItem()` fetches) deliberately never changes here, to confirm
    /// this advance doesn't depend on that poll detecting anything — see
    /// `refreshShowPlaybackEpisodeIfNeeded`'s doc comment for why it
    /// essentially never would in real usage either.
    func test_refreshItem_seriesDirect_confirmedPlayed_advancesPageToNextEpisode() async {
        let firstNextUp = BaseItemDto(id: "ep-5", name: "Ep 5", type: .episode)
        let viewModel = await loadedSeriesViewModel(nextUpItems: [firstNextUp], episodesItems: [])
        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-5", "sanity check")
        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "ep-5", positionSeconds: 1400, durationSeconds: 1400))

        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(id: "series-1", name: "The Wire", type: .series))
            case "/Users/user-1/Items/ep-5":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "ep-5", name: "Ep 5", type: .episode, seriesId: "series-1", seasonId: "season-1",
                    userData: UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 100, played: true)
                ))
            case "/Shows/NextUp":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(
                    items: [BaseItemDto(id: "ep-6", name: "Ep 6", type: .episode, seriesId: "series-1", seasonId: "season-1")], totalRecordCount: 1
                ))
            case "/Users/user-1/Items/ep-6":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "ep-6", name: "Ep 6", type: .episode, seriesId: "series-1", seasonId: "season-1"
                ))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.refreshItem()

        XCTAssertEqual(viewModel.item?.id, "ep-6", "the Series-direct page should advance to the next episode, becoming Episode content")
        XCTAssertEqual(viewModel.item?.kind, .episode)
    }

    /// NextUp having nothing left (the show is finished) is indistinguishable
    /// from "nothing to advance to yet" — should leave the just-finished
    /// episode on screen rather than erroring or clearing `item`.
    func test_refreshItem_episodeContent_confirmedPlayed_nextUpEmpty_staysOnFinishedEpisode() async {
        let viewModel = await loadedEpisodeViewModel()
        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "ep-5", positionSeconds: 1400, durationSeconds: 1400))

        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/ep-5":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "ep-5", name: "Ep 5", type: .episode, seriesId: "series-1", seasonId: "season-1",
                    userData: UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 100, played: true)
                ))
            case "/Shows/NextUp":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.refreshItem()

        XCTAssertEqual(viewModel.item?.id, "ep-5", "series finished — nothing to advance to, should stay put")
    }

    /// The server never actually confirming `played` within the poll
    /// window (still mid-watch, or a slow write) should never advance —
    /// NextUp shouldn't even be consulted on a guess. Runs the full poll
    /// schedule (~13s, same accepted cost as
    /// `test_refreshItemAfterOptimisticUpdate_serverNeverCatchesUp_keepsOptimisticValue`
    /// above).
    func test_refreshItem_episodeContent_neverConfirmedPlayed_doesNotAdvance() async {
        let viewModel = await loadedEpisodeViewModel()
        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "ep-5", positionSeconds: 1400, durationSeconds: 1400))

        var nextUpWasConsulted = false
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/ep-5":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "ep-5", name: "Ep 5", type: .episode, seriesId: "series-1", seasonId: "season-1",
                    userData: UserItemDataDto(playbackPositionTicks: 1_000_000_000, playedPercentage: 99, played: false)
                ))
            case "/Shows/NextUp":
                nextUpWasConsulted = true
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }

        await viewModel.refreshItem()

        XCTAssertFalse(nextUpWasConsulted, "shouldn't even consult NextUp until played is actually confirmed")
        XCTAssertEqual(viewModel.item?.id, "ep-5")
    }

    // MARK: preferredMediaSourceID(forPlayableItem:) / setPreferredMediaSourceID(_:forPlayableItem:)
    // Thin wrappers around `MediaVersionPreferenceStore` (see its own tests
    // for the persistence/scoping behavior itself) — these just confirm the
    // wrapper actually plumbs this instance's `userID` through correctly.

    func test_preferredMediaSourceID_nilBeforeAnyChoiceIsRecorded() {
        let viewModel = makeViewModel(itemID: "movie-1")
        XCTAssertNil(viewModel.preferredMediaSourceID(forPlayableItem: "movie-1"))
    }

    func test_setPreferredMediaSourceID_isReadBackByPreferredMediaSourceID() {
        let viewModel = makeViewModel(itemID: "movie-1")
        viewModel.setPreferredMediaSourceID("src-1080p", forPlayableItem: "movie-1")
        XCTAssertEqual(viewModel.preferredMediaSourceID(forPlayableItem: "movie-1"), "src-1080p")
    }

    /// A Show's own Play button resolves to a specific *episode* (see
    /// `showPlaybackEpisode`), distinct from the Series' own `itemID` this
    /// view model was constructed with — the preference has to key off
    /// that resolved episode id, not the Series.
    func test_preferredMediaSourceID_keyedByThePlayableItemNotTheViewModelsOwnItemID() {
        let viewModel = makeViewModel(itemID: "series-1")
        viewModel.setPreferredMediaSourceID("src-1080p", forPlayableItem: "ep-5")

        XCTAssertEqual(viewModel.preferredMediaSourceID(forPlayableItem: "ep-5"), "src-1080p")
        XCTAssertNil(viewModel.preferredMediaSourceID(forPlayableItem: "series-1"))
    }

    // MARK: playbackDecision(for:isResume:) (#289)

    /// Two sources labelled by filename ("Original", "Director's Cut"), so the
    /// expected versions don't depend on stream metadata.
    private func twoNamedSources() -> [MediaSourceInfo] {
        [
            MediaSourceInfo(id: "movie-1-original", name: "Arrival", container: "mkv"),
            MediaSourceInfo(id: "movie-1-cut", name: "Arrival - Director's Cut", container: "mkv")
        ]
    }

    private var twoNamedVersions: [MediaVersion] {
        [MediaVersion(id: "movie-1-original", label: "Original"), MediaVersion(id: "movie-1-cut", label: "Director's Cut")]
    }

    /// A row's item comes from a listing without `MediaSources`, so its
    /// versions are unknown until the item is fetched: the decision fetches
    /// it rather than playing the server's default without asking.
    func test_playbackDecision_listItemWithoutSources_fetchesFullItem() async {
        var full = BaseItemDto(id: "movie-1", name: "Arrival", type: .movie)
        full.mediaSources = twoNamedSources()
        MockURLProtocol.requestHandler = { request in
            guard request.url?.path == "/Users/user-1/Items/movie-1" else {
                XCTFail("unexpected request to \(request.url?.path ?? "?")")
                return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: full)
        }
        let listed = MediaItem(dto: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie), images: ImageURLBuilder(baseURL: baseURL, accessToken: "tok"))
        let viewModel = makeViewModel(itemID: "collection-1")

        let decision = await viewModel.playbackDecision(for: listed, isResume: false)

        XCTAssertEqual(decision, .ask(versions: twoNamedVersions, lastPlayedID: nil))
        let query = MockURLProtocol.lastRequest?.url?.query ?? ""
        XCTAssertTrue(query.contains("MediaSources"), "the fetch must ask for the item's sources")
    }

    /// The fetch failing doesn't block playback: the server picks, as it did
    /// before versions were asked about.
    func test_playbackDecision_fetchFails_playsServerDefault() async {
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
        }
        let listed = MediaItem(dto: BaseItemDto(id: "movie-1", name: "Arrival", type: .movie), images: ImageURLBuilder(baseURL: baseURL, accessToken: "tok"))
        let viewModel = makeViewModel(itemID: "collection-1")

        let decision = await viewModel.playbackDecision(for: listed, isResume: false)

        XCTAssertEqual(decision, .play(mediaSourceID: nil))
    }

    /// A resume continues the remembered version without asking, decided
    /// from the sources the item already carries (no request).
    func test_playbackDecision_resume_usesStoredPreference() async {
        MockURLProtocol.requestHandler = { request in
            XCTFail("unexpected request to \(request.url?.path ?? "?")")
            return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
        }
        var dto = BaseItemDto(id: "movie-1", name: "Arrival", type: .movie)
        dto.mediaSources = twoNamedSources()
        let item = MediaItem(dto: dto, images: ImageURLBuilder(baseURL: baseURL, accessToken: "tok"))
        let viewModel = makeViewModel(itemID: "movie-1", preloadedItem: item)
        viewModel.setPreferredMediaSourceID("movie-1-cut", forPlayableItem: "movie-1")

        let decision = await viewModel.playbackDecision(for: item, isResume: true)

        XCTAssertEqual(decision, .play(mediaSourceID: "movie-1-cut"))
    }

    /// Restart on a part-watched title decides as Resume does: the title's
    /// resume point, not the button, is what counts (Benjamin, 2026-11-13),
    /// so the remembered version plays without asking.
    func test_playbackDecision_restartWithResumePoint_playsTheRememberedPick() async {
        MockURLProtocol.requestHandler = { request in
            XCTFail("unexpected request to \(request.url?.path ?? "?")")
            return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
        }
        var dto = BaseItemDto(
            id: "movie-1", name: "Arrival", type: .movie,
            userData: UserItemDataDto(playbackPositionTicks: 600 * 10_000_000, playedPercentage: 20, played: false)
        )
        dto.mediaSources = twoNamedSources()
        let item = MediaItem(dto: dto, images: ImageURLBuilder(baseURL: baseURL, accessToken: "tok"))
        let viewModel = makeViewModel(itemID: "movie-1", preloadedItem: item)
        viewModel.setPreferredMediaSourceID("movie-1-cut", forPlayableItem: "movie-1")

        XCTAssertTrue(item.canResume)
        let decision = await viewModel.playbackDecision(for: item, isResume: item.canResume)

        XCTAssertEqual(decision, .play(mediaSourceID: "movie-1-cut"))
    }

    /// Auto-advance with nothing the player could hand over (its own fetch
    /// hadn't landed): the page decides afresh, continuing the label just
    /// played.
    func test_continuationDecision_fetchesSources_andMatchesThePreviousLabel() async {
        var full = BaseItemDto(id: "ep-2", name: "Two", type: .episode)
        full.mediaSources = [
            MediaSourceInfo(id: "ep-2-4k", container: "mkv", mediaStreams: [MediaStream(index: 0, type: "Video", width: 3840, height: 2160, videoRangeType: "HDR10")]),
            MediaSourceInfo(id: "ep-2-1080p", container: "mkv", mediaStreams: [MediaStream(index: 0, type: "Video", width: 1920, height: 1080)])
        ]
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: full)
        }
        let viewModel = makeViewModel(itemID: "series-1")

        let decision = await viewModel.continuationDecision(forItemID: "ep-2", previousVersionLabel: "1080p")

        XCTAssertEqual(decision, .play(mediaSourceID: "ep-2-1080p"))
    }

    /// The continuation's fetch failing plays the server's default rather
    /// than stalling the advance.
    func test_continuationDecision_fetchFails_playsServerDefault() async {
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
        }
        let viewModel = makeViewModel(itemID: "series-1")

        let decision = await viewModel.continuationDecision(forItemID: "ep-2", previousVersionLabel: "1080p")

        XCTAssertEqual(decision, .play(mediaSourceID: nil))
    }

    // MARK: delete()

    /// Serves whatever `load()` asks for while establishing a show/episode
    /// page, so each deletion test can set up real view-model state through
    /// the real load path rather than a test-only mutator that could drift
    /// from it. `episodeCount` is what the series reports *after* the
    /// deletion, which is what decides `popToRoot` vs the rest.
    private func stubShowEndpoints(
        seriesEpisodeCount: Int?,
        seriesStatus: Int = 200,
        seasons: [BaseItemDto] = [BaseItemDto(id: "season-1", name: "Season 1", type: .season)]
    ) {
        MockURLProtocol.requestHandler = { request in
            let path = request.url?.path
            if request.httpMethod == "DELETE" {
                return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
            }
            switch path {
            case "/Users/user-1/Items/series-1":
                guard seriesStatus == 200 else {
                    return MockURLProtocol.jsonResponse(for: request, status: seriesStatus, body: Data())
                }
                var series = BaseItemDto(id: "series-1", name: "Severance", type: .series)
                series.recursiveItemCount = seriesEpisodeCount
                return try MockURLProtocol.encodedJSONResponse(for: request, value: series)
            case "/Users/user-1/Items/ep-1":
                var episode = BaseItemDto(id: "ep-1", name: "Good News About Hell", type: .episode)
                episode.seriesId = "series-1"
                episode.seasonId = "season-1"
                return try MockURLProtocol.encodedJSONResponse(for: request, value: episode)
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: seasons, totalRecordCount: seasons.count))
            default:
                // Similar / collections / NextUp / episodes — all optional
                // supplementary fetches `load()` makes with `try?`.
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
    }

    /// Deleting a movie takes its own page with it — there's nothing left on
    /// screen to refresh, so the page pops.
    func test_delete_movie_popsOneLevelAndBroadcasts() async throws {
        DeletedItemBroadcaster.shared.reset()
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.url?.path, "/Items/movie-1")
            return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
        }

        let outcome = try await viewModel.delete(mediaItem(BaseItemDto(id: "movie-1", name: "Arrival", type: .movie)))

        XCTAssertEqual(outcome, .popOneLevel)
        XCTAssertEqual(DeletedItemBroadcaster.shared.lastDeletedItemID, "movie-1")
    }

    /// An episode picked *in place* from a show page (so `itemID` is still
    /// the show's) leaves that show page perfectly valid — stay on it, with
    /// the hero swapped back to the series and the episode list re-fetched.
    func test_delete_episodeSelectedInPlace_staysAndRepairsThePage() async throws {
        stubShowEndpoints(seriesEpisodeCount: 8)
        let viewModel = makeViewModel(itemID: "series-1")
        await viewModel.load()
        // The in-place selection this test is about — the page's `itemID`
        // stays "series-1" while `item` becomes the episode.
        await viewModel.selectEpisode("ep-1")
        XCTAssertEqual(viewModel.item?.id, "ep-1", "precondition")
        let tokenBefore = viewModel.episodeListRefreshToken

        let outcome = try await viewModel.delete(mediaItem(episodeDto()))

        XCTAssertEqual(outcome, .stayAndRefresh)
        XCTAssertEqual(viewModel.item?.id, "series-1", "hero should revert to the show")
        XCTAssertNotEqual(viewModel.episodeListRefreshToken, tokenBefore, "episode list must re-fetch")
    }

    /// The same episode reached by its own push (`itemID` *is* the episode)
    /// has nothing left to show, so it pops — but only one level, because
    /// the show underneath still has episodes.
    func test_delete_episodeOnItsOwnPushedPage_popsOneLevel() async throws {
        stubShowEndpoints(seriesEpisodeCount: 8)
        let viewModel = makeViewModel(itemID: "ep-1")
        await viewModel.load()
        XCTAssertEqual(viewModel.item?.id, "ep-1", "precondition")

        let outcome = try await viewModel.delete(mediaItem(episodeDto()))
        XCTAssertEqual(outcome, .popOneLevel)
    }

    /// Deleting the show's *last* episode means the show page underneath is
    /// empty too, so popping onto it would land the user on a dead screen —
    /// unwind the whole stack instead.
    func test_delete_lastEpisodeOfShow_popsToRoot() async throws {
        stubShowEndpoints(seriesEpisodeCount: 0)
        let viewModel = makeViewModel(itemID: "ep-1")
        await viewModel.load()

        let outcome = try await viewModel.delete(mediaItem(episodeDto()))
        XCTAssertEqual(outcome, .popToRoot)
    }

    /// The series itself 404ing after the delete carries the same meaning as
    /// a zero count — Jellyfin drops a series once its last episode goes, so
    /// there is nothing underneath to return to.
    func test_delete_whenSeriesItselfIsGone_popsToRoot() async throws {
        stubShowEndpoints(seriesEpisodeCount: 8)
        let viewModel = makeViewModel(itemID: "ep-1")
        await viewModel.load()
        // Only now does the series start 404ing — i.e. the delete removed it.
        stubShowEndpoints(seriesEpisodeCount: nil, seriesStatus: 404)

        let outcome = try await viewModel.delete(mediaItem(episodeDto()))
        XCTAssertEqual(outcome, .popToRoot)
    }

    /// Deleting one season of a multi-season show keeps the user on the show
    /// page and moves the season picker off the season that no longer exists.
    func test_delete_season_staysAndReselectsARemainingSeason() async throws {
        stubShowEndpoints(seriesEpisodeCount: 9)
        let viewModel = makeViewModel(itemID: "season-1")
        // A Season route loads the *series* into `item` and preselects the
        // season — see `AssetDetailViewModel.load()`.
        MockURLProtocol.requestHandler = { request in
            let path = request.url?.path
            if path == "/Users/user-1/Items/season-1" {
                var season = BaseItemDto(id: "season-1", name: "Season 1", type: .season)
                season.seriesId = "series-1"
                return try MockURLProtocol.encodedJSONResponse(for: request, value: season)
            }
            if path == "/Users/user-1/Items/series-1" {
                var series = BaseItemDto(id: "series-1", name: "Severance", type: .series)
                series.recursiveItemCount = 9
                return try MockURLProtocol.encodedJSONResponse(for: request, value: series)
            }
            if path == "/Shows/series-1/Seasons" {
                let seasons = [
                    BaseItemDto(id: "season-1", name: "Season 1", type: .season),
                    BaseItemDto(id: "season-2", name: "Season 2", type: .season)
                ]
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: seasons, totalRecordCount: 2))
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.preselectedSeasonID, "season-1", "precondition")

        // Season 1 is gone from the seasons list from here on.
        stubShowEndpoints(
            seriesEpisodeCount: 9,
            seasons: [BaseItemDto(id: "season-2", name: "Season 2", type: .season)]
        )
        let outcome = try await viewModel.delete(mediaItem(BaseItemDto(id: "season-1", name: "Season 1", type: .season)))

        XCTAssertEqual(outcome, .stayAndRefresh)
        XCTAssertEqual(viewModel.preselectedSeasonID, "season-2", "picker must move off the deleted season")
    }

    /// An episode page offers its season too, and deleting the season takes
    /// the episode on show with it. Picked in place, the page is still the
    /// show's, so it stays, with the hero back on the show rather than on an
    /// episode that no longer exists.
    func test_delete_seasonOfEpisodeSelectedInPlace_staysAndRevertsToTheShow() async throws {
        stubShowEndpoints(
            seriesEpisodeCount: 8,
            seasons: [
                BaseItemDto(id: "season-1", name: "Season 1", type: .season),
                BaseItemDto(id: "season-2", name: "Season 2", type: .season)
            ]
        )
        let viewModel = makeViewModel(itemID: "series-1")
        await viewModel.load()
        await viewModel.selectEpisode("ep-1")
        XCTAssertEqual(viewModel.item?.id, "ep-1", "precondition")

        stubShowEndpoints(
            seriesEpisodeCount: 8,
            seasons: [BaseItemDto(id: "season-2", name: "Season 2", type: .season)]
        )
        let outcome = try await viewModel.delete(mediaItem(BaseItemDto(id: "season-1", name: "Season 1", type: .season)))

        XCTAssertEqual(outcome, .stayAndRefresh)
        XCTAssertEqual(viewModel.item?.id, "series-1", "hero should revert to the show")
        XCTAssertEqual(viewModel.preselectedSeasonID, "season-2", "picker must move off the deleted season")
    }

    /// The same, on the episode's own pushed page: the page's subject went
    /// with its season, and the show beneath still has episodes, so pop one.
    func test_delete_seasonOfEpisodeOnItsOwnPushedPage_popsOneLevel() async throws {
        stubShowEndpoints(seriesEpisodeCount: 8)
        let viewModel = makeViewModel(itemID: "ep-1")
        await viewModel.load()
        XCTAssertEqual(viewModel.item?.id, "ep-1", "precondition")

        let outcome = try await viewModel.delete(mediaItem(BaseItemDto(id: "season-1", name: "Season 1", type: .season)))
        XCTAssertEqual(outcome, .popOneLevel)
    }

    /// Deleting the season Play would start from moves Play on to what's left,
    /// rather than leaving it on an episode that went with the season.
    func test_delete_seasonHoldingThePlayTarget_reresolvesPlay() async throws {
        func handler(nextUp: [BaseItemDto], seasons: [BaseItemDto]) -> (URLRequest) throws -> (HTTPURLResponse, Data) {
            { request in
                if request.httpMethod == "DELETE" {
                    return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
                }
                switch (request.url?.path, request.queryDictionary["seasonId"]) {
                case ("/Users/user-1/Items/series-1", _):
                    var series = BaseItemDto(id: "series-1", name: "Severance", type: .series)
                    series.recursiveItemCount = 3
                    return try MockURLProtocol.encodedJSONResponse(for: request, value: series)
                case ("/Shows/NextUp", _):
                    return try MockURLProtocol.encodedJSONResponse(
                        for: request, value: BaseItemDtoQueryResult(items: nextUp, totalRecordCount: nextUp.count))
                case ("/Shows/series-1/Seasons", _):
                    return try MockURLProtocol.encodedJSONResponse(
                        for: request, value: BaseItemDtoQueryResult(items: seasons, totalRecordCount: seasons.count))
                case ("/Shows/series-1/Episodes", "season-2"):
                    var episode = BaseItemDto(id: "ep-2-1", name: "Second Season Opener", type: .episode)
                    episode.seriesId = "series-1"
                    episode.seasonId = "season-2"
                    return try MockURLProtocol.encodedJSONResponse(
                        for: request, value: BaseItemDtoQueryResult(items: [episode], totalRecordCount: 1))
                default:
                    return try MockURLProtocol.encodedJSONResponse(
                        for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
                }
            }
        }
        let bothSeasons = [
            BaseItemDto(id: "season-1", name: "Season 1", type: .season),
            BaseItemDto(id: "season-2", name: "Season 2", type: .season)
        ]
        MockURLProtocol.requestHandler = handler(nextUp: [episodeDto()], seasons: bothSeasons)
        let viewModel = makeViewModel(itemID: "series-1")
        await viewModel.load()
        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-1", "precondition")

        MockURLProtocol.requestHandler = handler(nextUp: [], seasons: [bothSeasons[1]])
        let outcome = try await viewModel.delete(mediaItem(BaseItemDto(id: "season-1", name: "Season 1", type: .season)))

        XCTAssertEqual(outcome, .stayAndRefresh)
        XCTAssertEqual(viewModel.showPlaybackEpisode?.id, "ep-2-1", "Play must move off the deleted season")
    }

    // MARK: Folderless seasons

    /// A show whose seasons have no folder on disk: Jellyfin lists them as
    /// `Virtual` with `CanDelete: false` whoever asks, and keeps listing an
    /// emptied one until a library scan, so `seasons` here never changes.
    /// Season 1 holds three deletable episodes and one missing (`Virtual`) one.
    private func stubFolderlessShow(
        deletes: DeletedPathRecorder,
        failingEpisodeID: String? = nil,
        episodeCanDelete: Bool = true
    ) {
        func season(_ number: Int) -> BaseItemDto {
            var season = BaseItemDto(id: "season-\(number)", name: "Season \(number)", type: .season)
            season.locationType = "Virtual"
            season.canDelete = false
            return season
        }
        func episode(_ id: String, virtual: Bool = false) -> BaseItemDto {
            var episode = BaseItemDto(id: id, name: id, type: .episode)
            episode.seriesId = "series-1"
            episode.seasonId = "season-1"
            episode.locationType = virtual ? "Virtual" : "FileSystem"
            episode.canDelete = virtual ? false : episodeCanDelete
            return episode
        }
        let seasons = [season(1), season(2)]
        let seasonOne = [episode("ep-1"), episode("ep-2"), episode("ep-3"), episode("ep-missing", virtual: true)]
        MockURLProtocol.requestHandler = { request in
            let path = request.url?.path ?? ""
            if request.httpMethod == "DELETE" {
                deletes.record(path)
                let status = path == "/Items/\(failingEpisodeID ?? "")" ? 500 : 204
                return MockURLProtocol.jsonResponse(for: request, status: status, body: Data())
            }
            switch (path, request.queryDictionary["seasonId"]) {
            case ("/Users/user-1/Items/series-1", _):
                var series = BaseItemDto(id: "series-1", name: "Severance", type: .series)
                series.recursiveItemCount = 5
                return try MockURLProtocol.encodedJSONResponse(for: request, value: series)
            case ("/Users/user-1/Items/ep-1", _):
                return try MockURLProtocol.encodedJSONResponse(for: request, value: seasonOne[0])
            case ("/Shows/series-1/Seasons", _):
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: seasons, totalRecordCount: seasons.count))
            case ("/Shows/series-1/Episodes", "season-1"):
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: seasonOne, totalRecordCount: seasonOne.count))
            default:
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
    }

    private func loadedFolderlessShow(
        deletes: DeletedPathRecorder, failingEpisodeID: String? = nil, itemID: String = "series-1"
    ) async -> AssetDetailViewModel {
        stubFolderlessShow(deletes: deletes, failingEpisodeID: failingEpisodeID)
        let viewModel = makeViewModel(itemID: itemID)
        await viewModel.load()
        await viewModel.loadSeasonDeletability(seasonID: "season-1")
        return viewModel
    }

    /// The server never lets a folderless season go as a unit, so the menu
    /// offers it on its episodes' say-so, and only once they've been asked.
    func test_canDeleteSeason_folderless_followsItsEpisodes() async throws {
        stubFolderlessShow(deletes: DeletedPathRecorder())
        let viewModel = makeViewModel(itemID: "series-1")
        await viewModel.load()
        let seasonOne = try XCTUnwrap(viewModel.seasons.first)
        XCTAssertFalse(viewModel.canDelete(season: seasonOne), "nothing known before the episodes are fetched")

        await viewModel.loadSeasonDeletability(seasonID: "season-1")
        XCTAssertTrue(
            viewModel.canDelete(season: seasonOne),
            "every episode with a file is deletable; the missing one doesn't count"
        )
        XCTAssertEqual(viewModel.folderlessSeasonEpisodes["season-1"]?.map(\.id), ["ep-1", "ep-2", "ep-3"])
    }

    /// One episode the user can't delete means the season can't go either.
    func test_canDeleteSeason_folderless_falseWhenAnEpisodeIsNotDeletable() async throws {
        stubFolderlessShow(deletes: DeletedPathRecorder(), episodeCanDelete: false)
        let viewModel = makeViewModel(itemID: "series-1")
        await viewModel.load()
        await viewModel.loadSeasonDeletability(seasonID: "season-1")
        XCTAssertFalse(viewModel.canDelete(season: try XCTUnwrap(viewModel.seasons.first)))
    }

    /// Each episode is deleted on its own, never the season (which Jellyfin
    /// refuses), and the emptied season leaves the page although the server
    /// still lists it.
    func test_delete_folderlessSeason_deletesEachEpisodeAndDropsTheSeason() async throws {
        DeletedItemBroadcaster.shared.reset()
        let deletes = DeletedPathRecorder()
        let viewModel = await loadedFolderlessShow(deletes: deletes)

        let outcome = try await viewModel.delete(try XCTUnwrap(viewModel.seasons.first))

        XCTAssertEqual(deletes.paths, ["/Items/ep-1", "/Items/ep-2", "/Items/ep-3"])
        XCTAssertEqual(outcome, .stayAndRefresh)
        XCTAssertEqual(viewModel.seasons.map(\.id), ["season-2"])
        XCTAssertEqual(DeletedItemBroadcaster.shared.lastDeletedItemID, "season-1")
    }

    /// A failure partway stops there, says how far it got, and leaves the
    /// season listed, since some of it is still on the server.
    func test_delete_folderlessSeason_stopsAtTheFirstFailureAndSaysHowFarItGot() async throws {
        let deletes = DeletedPathRecorder()
        let viewModel = await loadedFolderlessShow(deletes: deletes, failingEpisodeID: "ep-2")

        do {
            try await viewModel.delete(try XCTUnwrap(viewModel.seasons.first))
            XCTFail("expected a partial failure")
        } catch let error as AssetDetailViewModel.PartialDeletionError {
            XCTAssertEqual(error.deletedCount, 1)
            XCTAssertEqual(error.totalCount, 3)
            XCTAssertEqual(error.removedIDs, ["ep-1"])
            XCTAssertEqual(error.outcome, .stayAndRefresh)
        }
        XCTAssertEqual(deletes.paths, ["/Items/ep-1", "/Items/ep-2"], "nothing after the failure is attempted")
        XCTAssertEqual(viewModel.seasons.map(\.id), ["season-1", "season-2"])
        XCTAssertEqual(
            viewModel.folderlessSeasonEpisodes["season-1"]?.map(\.id), ["ep-2", "ep-3"],
            "a retry must not ask for the deleted episode again"
        )
    }

    /// #491: a pushed episode page whose episode went before the failure
    /// pops once the message is read, rather than turning into the show's.
    func test_delete_folderlessSeason_partialFailure_fromAPushedEpisodeItTook_popsOneLevel() async throws {
        let viewModel = await loadedFolderlessShow(
            deletes: DeletedPathRecorder(), failingEpisodeID: "ep-2", itemID: "ep-1"
        )
        XCTAssertEqual(viewModel.item?.id, "ep-1", "precondition")
        let season = try XCTUnwrap(viewModel.seasons.first { $0.id == "season-1" })
        do {
            try await viewModel.delete(season)
            XCTFail("expected a partial failure")
        } catch let error as AssetDetailViewModel.PartialDeletionError {
            XCTAssertEqual(error.outcome, .popOneLevel)
        }
    }

    // MARK: All Watched (#437)

    /// A show of two seasons. s1e1 and s1e2 watched, s1e3 part-watched, s2e1
    /// watched, s2e2 not, s2e3 watched but missing (`Virtual`, no file).
    /// Deletions and watched writes stick, as on the server.
    private final class WatchedShowStub: @unchecked Sendable {
        let lock = NSLock()
        var played: Set<String> = ["s1e1", "s1e2", "s2e1", "s2e3"]
        var deleted: [String] = []
        var notDeletable: Set<String> = []
        var failing: String?
        /// Jellyfin can take minutes to commit a watched write: off, the
        /// write answers 204 and reads keep the old value.
        var commitsWatched = true
        /// The series lookup after a deletion answers 500 (a timeout or a
        /// server error), not 404.
        var seriesLookupFails = false
        /// While set, episode lists are read as if only these had been
        /// deleted: the answer to a request sent before a deletion, held
        /// until after it (#491).
        var deletedAsSent: [String]?
        let virtual: Set<String> = ["s2e3"]
        let all = ["s1e1", "s1e2", "s1e3", "s2e1", "s2e2", "s2e3"]

        func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

        func episode(_ id: String) -> BaseItemDto {
            var episode = BaseItemDto(id: id, name: id, type: .episode)
            episode.seriesId = "series-1"
            episode.seasonId = id.hasPrefix("s1") ? "season-1" : "season-2"
            episode.locationType = virtual.contains(id) ? "Virtual" : "FileSystem"
            episode.canDelete = !virtual.contains(id) && !notDeletable.contains(id)
            episode.userData = UserItemDataDto(
                playbackPositionTicks: id == "s1e3" ? 6_000_000_000 : 0,
                playedPercentage: id == "s1e3" ? 25 : 0,
                played: played.contains(id),
                isFavorite: false
            )
            return episode
        }

        func handle(_ request: URLRequest) throws -> (HTTPURLResponse, Data) {
            let path = request.url?.path ?? ""
            if path.hasPrefix("/Users/user-1/PlayedItems/") {
                let id = String(path.dropFirst("/Users/user-1/PlayedItems/".count))
                locked {
                    guard commitsWatched else { return }
                    if request.httpMethod == "POST" { played.insert(id) } else { played.remove(id) }
                }
                return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
            }
            if request.httpMethod == "DELETE", path.hasPrefix("/Items/") {
                let id = String(path.dropFirst("/Items/".count))
                if id == locked({ failing }) { return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data()) }
                locked { deleted.append(id) }
                return MockURLProtocol.jsonResponse(for: request, status: 204, body: Data())
            }
            let remaining = locked {
                let gone = path.hasSuffix("/Episodes") ? deletedAsSent ?? deleted : deleted
                return all.filter { !gone.contains($0) }.map(episode)
            }
            switch (path, request.queryDictionary["seasonId"]) {
            case ("/Users/user-1/Items/series-1", _):
                if locked({ seriesLookupFails && !deleted.isEmpty }) {
                    return MockURLProtocol.jsonResponse(for: request, status: 500, body: Data())
                }
                let withFiles = remaining.filter { $0.locationType != "Virtual" }
                guard !withFiles.isEmpty else { return MockURLProtocol.jsonResponse(for: request, status: 404, body: Data()) }
                var series = BaseItemDto(id: "series-1", name: "House of Games", type: .series)
                series.recursiveItemCount = withFiles.count
                series.canDelete = true
                return try MockURLProtocol.encodedJSONResponse(for: request, value: series)
            case let (itemPath, _) where itemPath.hasPrefix("/Users/user-1/Items/"):
                let id = String(itemPath.dropFirst("/Users/user-1/Items/".count))
                guard let match = remaining.first(where: { $0.id == id }) else {
                    return MockURLProtocol.jsonResponse(for: request, status: 404, body: Data())
                }
                return try MockURLProtocol.encodedJSONResponse(for: request, value: match)
            case ("/Shows/series-1/Seasons", _):
                let seasons = [1, 2].map { BaseItemDto(id: "season-\($0)", name: "Season \($0)", type: .season) }
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: seasons, totalRecordCount: 2))
            case ("/Shows/series-1/Episodes", let seasonID):
                let items = remaining.filter { seasonID == nil || $0.seasonId == seasonID }
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: items, totalRecordCount: items.count))
            default:
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
    }

    private func loadedWatchedShow(_ stub: WatchedShowStub, itemID: String = "series-1") async -> AssetDetailViewModel {
        MockURLProtocol.requestHandler = { try stub.handle($0) }
        let viewModel = makeViewModel(itemID: itemID)
        await viewModel.load()
        return viewModel
    }

    func test_loadWatchedEpisodes_countsPlayedEpisodesWithFiles() async throws {
        let viewModel = await loadedWatchedShow(WatchedShowStub())
        let deletion = try XCTUnwrap(viewModel.watchedEpisodes)
        XCTAssertEqual(deletion.watched.map(\.id), ["s1e1", "s1e2", "s2e1"], "not the part-watched or the missing one")
        XCTAssertEqual(deletion.totalCount, 5)
        XCTAssertEqual(deletion.show.id, "series-1")
    }

    func test_loadWatchedEpisodes_nilWhenAWatchedEpisodeIsNotDeletable() async {
        let stub = WatchedShowStub()
        stub.notDeletable = ["s1e2"]
        let viewModel = await loadedWatchedShow(stub)
        XCTAssertNil(viewModel.watchedEpisodes)
    }

    func test_loadWatchedEpisodes_nilWhenNothingIsWatched() async {
        let stub = WatchedShowStub()
        stub.played = []
        let viewModel = await loadedWatchedShow(stub)
        XCTAssertNil(viewModel.watchedEpisodes)
    }

    /// Review Focus 1: marked watched, then straight to Delete.
    func test_toggleWatched_reloadsWatchedEpisodes() async throws {
        let viewModel = await loadedWatchedShow(WatchedShowStub())
        await viewModel.toggleWatched(itemID: "s2e2", currentlyWatched: false)
        XCTAssertEqual(viewModel.watchedEpisodes?.watched.count, 4)
    }

    /// The server can take minutes to commit a watched write, so the count
    /// follows the write itself, not only the server's reading of it (final
    /// review, I1).
    func test_toggleWatched_countsTheEpisodeBeforeTheServerCommitsIt() async throws {
        let stub = WatchedShowStub()
        let viewModel = await loadedWatchedShow(stub)
        stub.locked { stub.commitsWatched = false }
        await viewModel.toggleWatched(itemID: "s2e2", currentlyWatched: false)
        XCTAssertEqual(viewModel.watchedEpisodes?.watched.map(\.id), ["s1e1", "s1e2", "s2e1", "s2e2"])
    }

    /// Marking a whole season watched counts every episode with a file in it.
    func test_toggleWatched_season_countsItsEpisodesBeforeTheServerCommits() async throws {
        let stub = WatchedShowStub()
        let viewModel = await loadedWatchedShow(stub)
        stub.locked { stub.commitsWatched = false }
        await viewModel.toggleWatched(itemID: "season-2", currentlyWatched: false)
        XCTAssertEqual(
            viewModel.watchedEpisodes?.watched.map(\.id), ["s1e1", "s1e2", "s2e1", "s2e2"],
            "Season 2's missing episode stays out"
        )
    }

    /// A lookup that fails for another reason (a timeout, a 5xx) isn't the
    /// show being gone: screens beneath keep it, and the page stays (final
    /// review, I2).
    func test_deleteWatched_seriesLookupFailing_doesNotAnnounceTheShowGone() async throws {
        DeletedItemBroadcaster.shared.reset()
        let stub = WatchedShowStub()
        stub.seriesLookupFails = true
        let viewModel = await loadedWatchedShow(stub)
        let outcome = try await viewModel.delete(.watchedEpisodes(try XCTUnwrap(viewModel.watchedEpisodes)))
        XCTAssertEqual(outcome, .stayAndRefresh)
        XCTAssertEqual(DeletedItemBroadcaster.shared.lastDeletedItemID, "s2e1")
    }

    /// Review Focus 3 and 4: neither the missing nor the part-watched
    /// episode is touched.
    func test_deleteWatched_deletesOnlyTheSnapshot() async throws {
        let stub = WatchedShowStub()
        let viewModel = await loadedWatchedShow(stub)
        let outcome = try await viewModel.delete(.watchedEpisodes(try XCTUnwrap(viewModel.watchedEpisodes)))
        XCTAssertEqual(stub.locked { stub.deleted }, ["s1e1", "s1e2", "s2e1"])
        XCTAssertEqual(outcome, .stayAndRefresh)
        XCTAssertNil(viewModel.watchedEpisodes, "nothing watched is left")
    }

    func test_deleteWatched_dropsAnEmptiedSeason() async throws {
        let stub = WatchedShowStub()
        stub.played.insert("s1e3")
        let viewModel = await loadedWatchedShow(stub)
        _ = try await viewModel.delete(.watchedEpisodes(try XCTUnwrap(viewModel.watchedEpisodes)))
        XCTAssertEqual(viewModel.seasons.map(\.id), ["season-2"], "Season 1 lost every episode, though the server still lists it")
    }

    func test_deleteWatched_stopsAtTheFirstFailure() async throws {
        let stub = WatchedShowStub()
        stub.failing = "s1e2"
        let viewModel = await loadedWatchedShow(stub)
        do {
            try await viewModel.delete(.watchedEpisodes(try XCTUnwrap(viewModel.watchedEpisodes)))
            XCTFail("expected a partial failure")
        } catch let error as AssetDetailViewModel.PartialDeletionError {
            XCTAssertEqual(error.deletedCount, 1)
            XCTAssertEqual(error.totalCount, 3)
            XCTAssertEqual(error.removedIDs, ["s1e1"], "what iOS removes downloads of")
            XCTAssertEqual(error.outcome, .stayAndRefresh)
        }
        XCTAssertEqual(stub.locked { stub.deleted }, ["s1e1"], "nothing after the failure is attempted")
        XCTAssertEqual(viewModel.watchedEpisodes?.watched.map(\.id), ["s1e2", "s2e1"])
    }

    /// #491: a season emptied before the failure leaves the page, as after a
    /// full run.
    func test_deleteWatched_partialFailure_dropsAnEmptiedSeason() async throws {
        let stub = WatchedShowStub()
        stub.played.insert("s1e3")
        stub.failing = "s2e1"
        let viewModel = await loadedWatchedShow(stub)
        do {
            try await viewModel.delete(.watchedEpisodes(try XCTUnwrap(viewModel.watchedEpisodes)))
            XCTFail("expected a partial failure")
        } catch let error as AssetDetailViewModel.PartialDeletionError {
            XCTAssertEqual(error.removedIDs, ["s1e1", "s1e2", "s1e3"])
            XCTAssertEqual(error.outcome, .stayAndRefresh)
        }
        XCTAssertEqual(viewModel.seasons.map(\.id), ["season-2"])
    }

    /// #491: an episode's own page, its episode deleted before the failure.
    func test_deleteWatched_partialFailure_fromAPushedEpisodeItTook_popsOneLevel() async throws {
        let stub = WatchedShowStub()
        stub.failing = "s2e1"
        let viewModel = await loadedWatchedShow(stub, itemID: "s1e1")
        XCTAssertEqual(viewModel.item?.id, "s1e1", "precondition")
        do {
            try await viewModel.delete(.watchedEpisodes(try XCTUnwrap(viewModel.watchedEpisodes)))
            XCTFail("expected a partial failure")
        } catch let error as AssetDetailViewModel.PartialDeletionError {
            XCTAssertEqual(error.outcome, .popOneLevel)
        }
    }

    /// #491: a read sent before a deletion and answered after the repair's
    /// mustn't put the deleted episodes back in the menu.
    func test_loadWatchedEpisodes_aStaleAnswerDoesNotOverwriteANewerOne() async throws {
        let stub = WatchedShowStub()
        let viewModel = await loadedWatchedShow(stub)
        let deletion = try XCTUnwrap(viewModel.watchedEpisodes)

        let held = expectation(description: "the early read is held")
        nonisolated(unsafe) var holding = true
        MockURLProtocol.holdsRequest = { request in
            guard holding, request.url?.path == "/Shows/series-1/Episodes" else { return false }
            holding = false
            held.fulfill()
            return true
        }
        let early = Task { await viewModel.loadWatchedEpisodes() }
        await fulfillment(of: [held], timeout: 5)

        try await viewModel.delete(.watchedEpisodes(deletion))
        XCTAssertNil(viewModel.watchedEpisodes, "precondition: the repair's read found nothing watched")

        stub.locked { stub.deletedAsSent = [] }
        MockURLProtocol.releaseHeldRequests()
        await early.value
        XCTAssertNil(viewModel.watchedEpisodes, "the early read's answer is dropped")
    }

    /// Review Focus 2: every episode watched empties the show, which Jellyfin
    /// then drops.
    func test_deleteWatched_everyEpisode_popsOffTheEmptiedShow() async throws {
        let stub = WatchedShowStub()
        stub.played = Set(stub.all)
        let onShow = await loadedWatchedShow(stub)
        XCTAssertEqual(onShow.watchedEpisodes?.remainingCount, 0)
        let showOutcome = try await onShow.delete(.watchedEpisodes(try XCTUnwrap(onShow.watchedEpisodes)))
        XCTAssertEqual(showOutcome, .popOneLevel, "the show's own page pops onto what listed it")

        let again = WatchedShowStub()
        again.played = Set(again.all)
        let onEpisode = await loadedWatchedShow(again, itemID: "s2e2")
        let episodeOutcome = try await onEpisode.delete(.watchedEpisodes(try XCTUnwrap(onEpisode.watchedEpisodes)))
        XCTAssertEqual(episodeOutcome, .popToRoot, "the show beneath is gone too")
    }

    /// Review Focus 5: an episode's own page, its episode among those deleted.
    func test_deleteWatched_fromAPushedEpisodeAmongThem_popsOneLevel() async throws {
        let viewModel = await loadedWatchedShow(WatchedShowStub(), itemID: "s1e1")
        XCTAssertEqual(viewModel.item?.id, "s1e1", "precondition")
        let outcome = try await viewModel.delete(.watchedEpisodes(try XCTUnwrap(viewModel.watchedEpisodes)))
        XCTAssertEqual(outcome, .popOneLevel)
    }

    func test_deleteWatched_announcesOnce() async throws {
        DeletedItemBroadcaster.shared.reset()
        let viewModel = await loadedWatchedShow(WatchedShowStub())
        _ = try await viewModel.delete(.watchedEpisodes(try XCTUnwrap(viewModel.watchedEpisodes)))
        XCTAssertEqual(DeletedItemBroadcaster.shared.lastDeletedItemID, "s2e1")
    }

    /// Failing on the very first episode is an ordinary failed delete, with
    /// the server's own error rather than a "0 of 3" one.
    func test_delete_folderlessSeason_failingOnTheFirstEpisode_throwsThePlainError() async throws {
        let deletes = DeletedPathRecorder()
        let viewModel = await loadedFolderlessShow(deletes: deletes, failingEpisodeID: "ep-1")

        do {
            try await viewModel.delete(try XCTUnwrap(viewModel.seasons.first))
            XCTFail("expected a failure")
        } catch {
            XCTAssertFalse(error is AssetDetailViewModel.PartialDeletionError, "was \(error)")
        }
        XCTAssertEqual(deletes.paths, ["/Items/ep-1"])
    }

    /// A refused deletion has to propagate rather than being swallowed — the
    /// button surfaces it, and nothing may be treated as deleted.
    func test_delete_whenServerRefuses_throwsAndBroadcastsNothing() async {
        DeletedItemBroadcaster.shared.reset()
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            MockURLProtocol.jsonResponse(for: request, status: 403, body: Data())
        }

        do {
            _ = try await viewModel.delete(mediaItem(BaseItemDto(id: "movie-1", name: "Arrival", type: .movie)))
            XCTFail("Expected the refusal to propagate")
        } catch {
            // expected
        }
        XCTAssertNil(DeletedItemBroadcaster.shared.lastDeletedItemID)
        XCTAssertTrue(viewModel.deletingItemIDs.isEmpty, "in-flight marker must clear even on failure")
    }

    private func episodeDto() -> BaseItemDto {
        var episode = BaseItemDto(id: "ep-1", name: "Good News About Hell", type: .episode)
        episode.seriesId = "series-1"
        episode.seasonId = "season-1"
        return episode
    }

    private func mediaItem(_ dto: BaseItemDto) -> MediaItem {
        MediaItem(dto: dto, images: ImageURLBuilder(baseURL: baseURL, accessToken: "tok"))
    }

    // MARK: - Trailers (#34)

    /// A show whose series has a YouTube link, season 1 a file and season 2
    /// nothing; `trailers` answers `/LocalTrailers` for any item.
    private func loadedTrailerShow(itemID: String = "series-1", trailers: [BaseItemDto] = []) async -> AssetDetailViewModel {
        var series = BaseItemDto(id: "series-1", name: "The Last of Us", type: .series)
        series.remoteTrailers = [MediaUrl(url: "https://www.youtube.com/watch?v=Kv6apbWxb5M", name: "Trailer")]
        var season1 = BaseItemDto(id: "s1", name: "Season 1", type: .season, seriesName: "The Last of Us", indexNumber: 1)
        season1.localTrailerCount = 1
        let season2 = BaseItemDto(id: "s2", name: "Season 2", type: .season, seriesName: "The Last of Us", indexNumber: 2)
        let episode = BaseItemDto(id: "ep-1", name: "Pilot", type: .episode, seriesId: "series-1", seasonId: "s2")
        let viewModel = makeViewModel(itemID: itemID)
        MockURLProtocol.requestHandler = { request in
            let path = request.url?.path ?? ""
            switch path {
            case "/Users/user-1/Items/series-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: series)
            case "/Users/user-1/Items/ep-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: episode)
            case "/Shows/series-1/Seasons":
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: [season1, season2], totalRecordCount: 2))
            case _ where path.hasSuffix("/LocalTrailers"):
                return try MockURLProtocol.encodedJSONResponse(for: request, value: trailers)
            default:
                return try MockURLProtocol.encodedJSONResponse(
                    for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.load()
        return viewModel
    }

    /// iOS's rail and the Apple TV's menu list every level's own trailer,
    /// broadest first: the show's, then the season's (Benjamin, 2026-12-04),
    /// each a file or a link as that item has.
    func test_trailerChoices_listsTheShowThenTheSeason() async {
        let viewModel = await loadedTrailerShow()
        let series = viewModel.seriesItem!
        let season1 = viewModel.seasons.first { $0.id == "s1" }!
        XCTAssertEqual(
            viewModel.trailerChoices(selectedSeasonID: "s1"),
            [.youTube(videoID: "Kv6apbWxb5M", owner: series), .serverFile(owner: season1)])
        XCTAssertEqual(viewModel.trailerChoices(selectedSeasonID: "s2").map(\.owner.id), ["series-1"])
    }

    /// An episode page with no trailer of its own, in a season without one,
    /// lists the show's.
    func test_trailerChoices_onAnEpisodePageWithoutOwn() async {
        let viewModel = await loadedTrailerShow(itemID: "ep-1")
        XCTAssertEqual(viewModel.item?.kind, .episode)
        XCTAssertEqual(viewModel.trailerChoices(selectedSeasonID: nil).map(\.owner.id), ["series-1"])
    }

    /// An episode's own trailer comes last, after its season's and the show's.
    func test_trailerChoices_onAnEpisodeEndsWithItsOwn() async {
        let viewModel = await loadedTrailerShow()
        var own = BaseItemDto(id: "ep-3", name: "Third", type: .episode, seriesId: "series-1", seasonId: "s1")
        own.localTrailerCount = 1
        XCTAssertEqual(
            viewModel.trailerChoices(selectedSeasonID: nil, on: mediaItem(own)).map(\.owner.id), ["series-1", "s1", "ep-3"]
        )
    }

    func test_trailerChoices_movieUsesItself() async {
        var movie = BaseItemDto(id: "movie-1", name: "A Grand Day Out", type: .movie)
        movie.localTrailerCount = 1
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            if request.url?.path == "/Users/user-1/Items/movie-1" {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: movie)
            }
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.trailerChoices(selectedSeasonID: nil), [.serverFile(owner: viewModel.item!)])
    }

    func test_trailerFileRequest_carriesTheTitle() async throws {
        let viewModel = await loadedTrailerShow(trailers: [BaseItemDto(id: "trailer-1", name: "Trailer", type: .unknown)])
        let season3 = mediaItem(BaseItemDto(id: "s3", name: "Season 3", type: .season, seriesName: "The Last of Us", indexNumber: 3))
        let request = try await viewModel.trailerFileRequest(for: season3)
        XCTAssertEqual(request?.itemID, "trailer-1")
        XCTAssertEqual(request?.startFromBeginning, true)
        XCTAssertEqual(request?.trailerTitle, "Trailer - The Last of Us S3")
    }

    /// Review Focus 2: the count says one, the file has gone.
    func test_trailerFileRequest_staleCountGivesNoRequest() async throws {
        let viewModel = await loadedTrailerShow(trailers: [])
        let request = try await viewModel.trailerFileRequest(for: viewModel.seasons[0])
        XCTAssertNil(request)
    }

    /// Review Focus 1: closing the trailer's player hands back its own outcome.
    func test_trailersOutcome_leavesTheTitlesProgressAlone() async {
        let viewModel = makeViewModel(itemID: "movie-1")
        MockURLProtocol.requestHandler = { request in
            try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                id: "movie-1", name: "A Grand Day Out", type: .movie, runTimeTicks: 100 * 10_000_000,
                userData: UserItemDataDto(playbackPositionTicks: 10 * 10_000_000, playedPercentage: 10, played: false)
            ))
        }
        await viewModel.load()
        let before = viewModel.item?.dto.userData
        viewModel.applyOptimisticPlaybackPosition(PlaybackSessionOutcome(itemID: "trailer-1", positionSeconds: 40, durationSeconds: 40))
        XCTAssertEqual(viewModel.item?.dto.userData, before)
    }

    /// Final review (#34): Jellyfin marks a short trailer played after a few
    /// seconds, and taken as "the episode just played" that moved a show's
    /// page to Next Up. A trailer's outcome is not the page's.
    func test_trailersOutcome_neverAdvancesAShowPage() async {
        let viewModel = await loadedEpisodeViewModel()
        viewModel.applyOptimisticPlaybackPosition(
            PlaybackSessionOutcome(itemID: "trailer-1", positionSeconds: 20, durationSeconds: 90, isTrailer: true))
        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/Users/user-1/Items/trailer-1":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "trailer-1", name: "Trailer", type: .unknown,
                    userData: UserItemDataDto(playbackPositionTicks: 0, playedPercentage: 100, played: true)))
            case "/Shows/NextUp":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(
                    items: [BaseItemDto(id: "ep-6", name: "Ep 6", type: .episode, seriesId: "series-1", seasonId: "season-2")],
                    totalRecordCount: 1))
            case "/Users/user-1/Items/ep-6":
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDto(
                    id: "ep-6", name: "Ep 6", type: .episode, seriesId: "series-1", seasonId: "season-2"))
            default:
                return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: [], totalRecordCount: 0))
            }
        }
        await viewModel.refreshItem()
        XCTAssertEqual(viewModel.item?.id, "ep-5", "the page stays on its episode")
    }

    func test_playbackRequest_trailerTitleIsPartOfItsIdentity() {
        XCTAssertNotEqual(
            PlaybackRequest(itemID: "t", startFromBeginning: true).id,
            PlaybackRequest(itemID: "t", startFromBeginning: true, trailerTitle: "Trailer - X").id)
    }

    // MARK: - What a play link plays (#406)

    /// Loads `item` with every other request answered empty, except those in
    /// `answers`, keyed by path (and `ParentId` for `/Users/user-1/Items`).
    private func loadedForLink(_ item: BaseItemDto, answers: [String: [BaseItemDto]] = [:]) async -> AssetDetailViewModel {
        let viewModel = makeViewModel(itemID: item.id)
        MockURLProtocol.requestHandler = { request in
            let path = request.url?.path ?? ""
            if path == "/Users/user-1/Items/\(item.id)" {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: item)
            }
            if path == "/Playlists/\(item.id)/Users/user-1" {
                return try MockURLProtocol.encodedJSONResponse(for: request, value: PlaylistUserPermissions(userId: "user-1", canEdit: false))
            }
            let key = path == "/Users/user-1/Items" ? "\(path)?ParentId=\(request.queryDictionary["ParentId"] ?? "")" : path
            let items = answers[key] ?? []
            return try MockURLProtocol.encodedJSONResponse(for: request, value: BaseItemDtoQueryResult(items: items, totalRecordCount: items.count))
        }
        await viewModel.load()
        XCTAssertEqual(viewModel.loadState, .loaded)
        return viewModel
    }

    func test_linkPlaybackTarget_videoPlaysItself() async {
        let movie = await loadedForLink(BaseItemDto(id: "movie-1", name: "Arrival", type: .movie, mediaType: "Video"))
        XCTAssertEqual(movie.linkPlaybackTarget?.id, "movie-1")
        let episode = await loadedForLink(BaseItemDto(id: "ep-1", name: "Pilot", type: .episode, mediaType: "Video"))
        XCTAssertEqual(episode.linkPlaybackTarget?.id, "ep-1")
    }

    func test_linkPlaybackTarget_nothingForAFolderOrAudio() async {
        let folder = await loadedForLink(BaseItemDto(id: "folder-1", name: "Movies", type: .collectionFolder))
        XCTAssertNil(folder.linkPlaybackTarget)
        let album = await loadedForLink(BaseItemDto(id: "album-1", name: "Blue", type: .musicAlbum, mediaType: "Audio"))
        XCTAssertNil(album.linkPlaybackTarget)
    }

    /// A show plays what its page's Play would: Next Up.
    func test_linkPlaybackTarget_showPlaysItsPlayEpisode() async {
        let next = BaseItemDto(id: "ep-4", name: "Four", type: .episode, mediaType: "Video")
        let show = await loadedForLink(
            BaseItemDto(id: "series-1", name: "The Wire", type: .series),
            answers: ["/Shows/NextUp": [next]]
        )
        XCTAssertEqual(show.linkPlaybackTarget?.id, "ep-4")
    }

    /// A playlist plays its Play target (the first member not yet played);
    /// its page queues the rest.
    func test_linkPlaybackTarget_playlistPlaysItsPlayTarget() async {
        let watched = BaseItemDto(id: "movie-1", name: "Toy Story", type: .movie, userData: UserItemDataDto(played: true))
        let unwatched = BaseItemDto(id: "movie-2", name: "Cars", type: .movie, userData: UserItemDataDto(played: false))
        let playlist = await loadedForLink(
            BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video"),
            answers: ["/Playlists/playlist-1/Items": [watched, unwatched]]
        )
        XCTAssertEqual(playlist.linkPlaybackTarget?.id, "movie-2")
    }

    /// A collection plays its first title alone (Benjamin, 2026-11-11).
    func test_linkPlaybackTarget_collectionPlaysItsFirstTitle() async {
        let first = BaseItemDto(id: "movie-1", name: "Part One", type: .movie, mediaType: "Video")
        let second = BaseItemDto(id: "movie-2", name: "Part Two", type: .movie, mediaType: "Video")
        let collection = await loadedForLink(
            BaseItemDto(id: "collection-1", name: "The Trilogy", type: .boxSet),
            answers: ["/Users/user-1/Items?ParentId=collection-1": [first, second]]
        )
        XCTAssertEqual(collection.linkPlaybackTarget?.id, "movie-1")
        let empty = await loadedForLink(BaseItemDto(id: "collection-2", name: "Nothing Yet", type: .boxSet))
        XCTAssertNil(empty.linkPlaybackTarget)
    }

    // MARK: - The session a play link starts (#406)

    private func playlistForLink() async -> AssetDetailViewModel {
        let first = BaseItemDto(id: "movie-1", name: "Toy Story", type: .movie, userData: UserItemDataDto(played: false), mediaType: "Video")
        let second = BaseItemDto(id: "movie-2", name: "Cars", type: .movie, userData: UserItemDataDto(played: false), mediaType: "Video")
        return await loadedForLink(
            BaseItemDto(id: "playlist-1", name: "Movie Night", type: .playlist, mediaType: "Video"),
            answers: ["/Playlists/playlist-1/Items": [first, second]]
        )
    }

    /// No overrides: the request is exactly what Play would make, with the
    /// version remembered for the title.
    func test_linkPlaybackRequest_plainLink_isWhatPlayWouldStart() async {
        MediaVersionPreferenceStore(defaults: defaults).setPreferredMediaSourceID("v-remembered", forItem: "movie-1", userID: "user-1")
        let movie = await loadedForLink(BaseItemDto(id: "movie-1", name: "Arrival", type: .movie, mediaType: "Video"))
        XCTAssertEqual(
            movie.linkPlaybackRequest(overrides: .init()),
            PlaybackRequest(itemID: "movie-1", mediaSourceID: "v-remembered")
        )
    }

    /// The link's version beats the remembered one, and its overrides ride along.
    func test_linkPlaybackRequest_carriesTheLinksVersionAndOverrides() async {
        MediaVersionPreferenceStore(defaults: defaults).setPreferredMediaSourceID("v-remembered", forItem: "movie-1", userID: "user-1")
        let movie = await loadedForLink(BaseItemDto(id: "movie-1", name: "Arrival", type: .movie, mediaType: "Video"))
        let overrides = PlaybackLinkOverrides(start: .time(90), mediaSourceID: "v-linked", audioStreamIndex: 2, showsStats: true)
        let request = movie.linkPlaybackRequest(overrides: overrides)
        XCTAssertEqual(request?.mediaSourceID, "v-linked")
        XCTAssertEqual(request?.linkOverrides, overrides)
    }

    /// `?playlist=` plays that member from the playlist's page, which queues
    /// the rest after it.
    func test_linkPlaybackRequest_playsTheNamedMember() async {
        let playlist = await playlistForLink()
        let request = playlist.linkPlaybackRequest(memberID: "movie-2", overrides: .init())
        XCTAssertEqual(request?.itemID, "movie-2")
        XCTAssertNil(request?.linkOverrides)
        XCTAssertEqual(playlist.orderedPlaylistItems.map(\.id), ["movie-1", "movie-2"])
    }

    /// A title that isn't in the playlist plays alone, and the link says so.
    func test_linkPlaybackRequest_aNonMemberPlaysAlone_withANotice() async {
        let playlist = await playlistForLink()
        let request = playlist.linkPlaybackRequest(memberID: "movie-9", overrides: .init(notices: ["Couldn't read the start time."]))
        XCTAssertEqual(request?.itemID, "movie-9")
        XCTAssertEqual(request?.linkOverrides?.notices, [
            "Couldn't read the start time.", "That title isn't in this playlist, so it plays alone.",
        ])
    }

    func test_linkPlaybackRequest_nothingToPlay_isNil() async {
        let folder = await loadedForLink(BaseItemDto(id: "folder-1", name: "Movies", type: .collectionFolder))
        XCTAssertNil(folder.linkPlaybackRequest(overrides: .init(start: .time(5))))
    }

    // MARK: - A play link's version question (#289)

    private func twoVersionMovieForLink(userData: UserItemDataDto? = nil) async -> AssetDetailViewModel {
        var dto = BaseItemDto(id: "movie-1", name: "Arrival", type: .movie, userData: userData, mediaType: "Video")
        dto.mediaSources = twoNamedSources()
        return await loadedForLink(dto)
    }

    /// The Top Shelf's Play follows the page's rule: a title with no resume
    /// point asks, the remembered pick marked, and the request leaves the
    /// version to that answer. `fromTopShelf` alone gives the session nothing
    /// to apply.
    func test_linkPlayback_fromTopShelf_freshStart_asks() async {
        MediaVersionPreferenceStore(defaults: defaults).setPreferredMediaSourceID("movie-1-cut", forItem: "movie-1", userID: "user-1")
        let movie = await twoVersionMovieForLink()
        let overrides = PlaybackLinkOverrides(fromTopShelf: true)

        let request = movie.linkPlaybackRequest(overrides: overrides)
        let decision = await movie.linkVersionDecision(overrides: overrides)

        XCTAssertEqual(request?.itemID, "movie-1")
        XCTAssertNil(request?.mediaSourceID, "the question's answer fills it in")
        XCTAssertNil(request?.linkOverrides)
        XCTAssertEqual(decision, .ask(versions: twoNamedVersions, lastPlayedID: "movie-1-cut"))
    }

    /// From the Top Shelf, a title with a resume point plays its remembered
    /// version, as Resume on its page does.
    func test_linkPlayback_fromTopShelf_resume_playsTheRememberedPick() async {
        MediaVersionPreferenceStore(defaults: defaults).setPreferredMediaSourceID("movie-1-cut", forItem: "movie-1", userID: "user-1")
        let movie = await twoVersionMovieForLink(userData: UserItemDataDto(playbackPositionTicks: 600_000_000, played: false))

        let decision = await movie.linkVersionDecision(overrides: PlaybackLinkOverrides(fromTopShelf: true))

        XCTAssertEqual(decision, .play(mediaSourceID: "movie-1-cut"))
    }

    /// iOS has no Top Shelf and reads a shelf link as a plain one
    /// (`ignoringTopShelf`, in `DeepLinkPlaybackCue`): the remembered
    /// version plays, never the server's default, and nothing asks.
    func test_linkPlayback_fromTopShelf_ignoredOnIOS_playsTheRememberedPick() async {
        MediaVersionPreferenceStore(defaults: defaults).setPreferredMediaSourceID("movie-1-cut", forItem: "movie-1", userID: "user-1")
        let movie = await twoVersionMovieForLink()
        let overrides = PlaybackLinkOverrides(fromTopShelf: true).ignoringTopShelf

        XCTAssertFalse(overrides.fromTopShelf)
        XCTAssertEqual(movie.linkPlaybackRequest(overrides: overrides), PlaybackRequest(itemID: "movie-1", mediaSourceID: "movie-1-cut"))
        let decision = await movie.linkVersionDecision(overrides: overrides)
        XCTAssertNil(decision)
    }

    /// A plain play link never asks (D3): the remembered pick, else the
    /// server's default. So does a Top Shelf link naming a `source`.
    func test_linkPlayback_plainLink_neverAsks() async {
        MediaVersionPreferenceStore(defaults: defaults).setPreferredMediaSourceID("movie-1-cut", forItem: "movie-1", userID: "user-1")
        let movie = await twoVersionMovieForLink()

        let plain = await movie.linkVersionDecision(overrides: .init())
        let named = await movie.linkVersionDecision(overrides: PlaybackLinkOverrides(mediaSourceID: "movie-1-original", fromTopShelf: true))

        XCTAssertNil(plain)
        XCTAssertNil(named)
        XCTAssertEqual(movie.linkPlaybackRequest(overrides: .init())?.mediaSourceID, "movie-1-cut")
    }
}

/// `DELETE` paths in the order they were sent. `MockURLProtocol.requestHandler`
/// runs off the main actor, so a plain captured `var` isn't safe.
private final class DeletedPathRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    func record(_ path: String) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(path)
    }

    var paths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}
