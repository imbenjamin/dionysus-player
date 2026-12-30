import XCTest
@testable import Dionysus

/// The panel's Episodes tab (#33): season tabs numbered before the episodes,
/// tabs that follow focus, and a pick that plays another episode.
final class TVPlayerEpisodesPanelTests: XCTestCase, TVPlayerInputModelHarness {
    var state = TVPlayerInputState()
    var context = TVPlayerEpisodesPanelTests.standardContext
    var now: TimeInterval = 1000

    /// Two seasons, Season 2 on show, its second episode playing.
    private static let twoSeasons = TVPlayerContext.EpisodeList(
        seasonCount: 2, selectedSeasonIndex: 1, ids: ["s2e1", "s2e2", "s2e3"], currentIndex: 1, failed: false
    )

    override func setUp() {
        super.setUp()
        context.episodes = Self.twoSeasons
    }

    /// Opens the panel and moves along the tabs to Episodes.
    private func openEpisodes() {
        send(.down)
        while state.panel?.tab != .episodes {
            let before = state.panel?.tab
            press(.right)
            if state.panel?.tab == before { return XCTFail("no Episodes tab") }
        }
    }

    func test_tabs_episodesSitsBetweenSubtitlesAndNight() {
        XCTAssertEqual(TVPlayerInputModel.availableTabs(context), [.info, .chapters, .audio, .subtitles, .episodes, .night])
    }

    func test_tabs_noEpisodesWithoutAList() {
        context.episodes = nil
        XCTAssertFalse(TVPlayerInputModel.availableTabs(context).contains(.episodes))
    }

    func test_down_landsOnThePlayingEpisode_afterTheSeasonTabs() {
        openEpisodes()
        send(.down)
        XCTAssertEqual(state.panel?.focus, .content(3), "2 season tabs, then the second episode")
    }

    func test_down_landsOnTheFirstEpisode_whenThePlayingOneIsInAnotherSeason() {
        context.episodes?.currentIndex = nil
        openEpisodes()
        send(.down)
        XCTAssertEqual(state.panel?.focus, .content(2))
    }

    func test_up_fromAnEpisode_goesToTheSeasonOnShow_thenTheTabs() {
        openEpisodes()
        send(.down)
        send(.up)
        XCTAssertEqual(state.panel?.focus, .content(1), "Season 2's tab")
        send(.up)
        XCTAssertEqual(state.panel?.focus, .tabs)
    }

    func test_up_fromAnEpisode_goesToTheTabs_withASingleSeason() {
        context.episodes = .init(seasonCount: 0, selectedSeasonIndex: 0, ids: ["e1", "e2"], currentIndex: 0, failed: false)
        openEpisodes()
        send(.down)
        XCTAssertEqual(state.panel?.focus, .content(0))
        send(.up)
        XCTAssertEqual(state.panel?.focus, .tabs)
    }

    func test_seasonTabs_followFocus() {
        openEpisodes()
        send(.down)
        send(.up)
        XCTAssertEqual(press(.left), [.selectEpisodeSeason(0)])
        XCTAssertEqual(state.panel?.focus, .content(0))
        XCTAssertEqual(press(.left), [], "no tab before the first")
        XCTAssertEqual(state.panel?.focus, .content(0))
    }

    func test_down_fromASeasonTab_landsOnItsEpisodes() {
        openEpisodes()
        send(.down)
        send(.up)
        press(.left)
        context.episodes = .init(seasonCount: 2, selectedSeasonIndex: 0, ids: ["s1e1"], currentIndex: nil, failed: false)
        send(.down)
        XCTAssertEqual(state.panel?.focus, .content(2))
    }

    func test_arrows_moveAlongTheEpisodes_withoutLeavingThem() {
        openEpisodes()
        send(.down)
        press(.right)
        XCTAssertEqual(state.panel?.focus, .content(4))
        press(.right)
        XCTAssertEqual(state.panel?.focus, .content(4), "the last episode")
        press(.left)
        press(.left)
        press(.left)
        XCTAssertEqual(state.panel?.focus, .content(2), "never onto a season tab")
    }

    func test_select_anotherEpisode_playsItAndClosesThePanel() {
        openEpisodes()
        send(.down)
        press(.right)
        XCTAssertEqual(send(.select), [.playEpisode(id: "s2e3")])
        XCTAssertNil(state.panel)
    }

    func test_select_thePlayingEpisode_doesNothing() {
        openEpisodes()
        send(.down)
        XCTAssertEqual(send(.select), [])
        XCTAssertNotNil(state.panel)
    }

    /// Under VoiceOver focus doesn't choose the season, a press does
    /// (`TVPlayerControl.panelRow`); with the model's focus it is already
    /// the season on show.
    func test_select_aSeasonTab_choosesIt() {
        openEpisodes()
        send(.down)
        send(.up)
        XCTAssertEqual(send(.select), [.selectEpisodeSeason(1)])
        XCTAssertNotNil(state.panel)
    }

    func test_failedList_offersRetry_andStaysOpen() {
        context.episodes = .init(seasonCount: 0, selectedSeasonIndex: 0, ids: [], currentIndex: nil, failed: true)
        openEpisodes()
        send(.down)
        XCTAssertEqual(state.panel?.focus, .content(0))
        XCTAssertEqual(send(.select), [.retryEpisodes])
        XCTAssertNotNil(state.panel)
    }

    @MainActor
    func test_episodeList_snapshot() {
        let images = ImageURLBuilder(baseURL: URL(string: "https://example.com")!)
        func episode(_ id: String) -> MediaItem { MediaItem(dto: BaseItemDto(id: id, name: id, type: .episode), images: images) }
        let list = PlayerEpisodeListViewModel(
            sections: [
                .init(id: "s1", title: "Season 1", episodes: [episode("a")]),
                .init(id: "s2", title: "Season 2", episodes: [episode("b"), episode("c")]),
            ],
            currentEpisodeID: "c", localThumbnailURLs: [:]
        )
        XCTAssertEqual(
            TVPlayerContext.EpisodeList(list),
            .init(seasonCount: 2, selectedSeasonIndex: 1, ids: ["b", "c"], currentIndex: 1, failed: false)
        )
        let single = PlayerEpisodeListViewModel(
            sections: [.init(id: "s1", title: "Season 1", episodes: [episode("a")])], currentEpisodeID: "a", localThumbnailURLs: [:]
        )
        XCTAssertEqual(TVPlayerContext.EpisodeList(single)?.seasonCount, 0, "one season shows no tabs")
        XCTAssertNil(TVPlayerContext.EpisodeList(nil))
    }
}
