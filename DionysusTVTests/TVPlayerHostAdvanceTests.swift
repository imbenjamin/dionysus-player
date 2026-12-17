import XCTest
@testable import Dionysus

@MainActor
final class TVPlayerHostAdvanceTests: XCTestCase {
    /// Review Focus 4: a new item starts clean but keeps Stats.
    func test_reset_forANewItem_clearsThePanelScrubAndHiddenSkip_butKeepsStats() {
        var now: TimeInterval = 0
        let input = TVPlayerInput(clock: { now })
        var context = TVPlayerContext(
            playback: .playing, currentTime: 100, duration: 600, chapterStarts: [0, 300],
            statsButtonEnabled: true, skipSegment: .init(id: "intro", endSeconds: 120)
        )
        input.context = { context }
        input.send(.up)
        now += 0.1
        input.send(.arrowDown(.right))
        now += 0.1
        input.send(.arrowUp(.right))
        input.send(.select)
        XCTAssertTrue(input.state.isStatsOn)
        input.send(.down)
        input.send(.down)
        XCTAssertNotNil(input.state.panel)
        context.playback = .paused

        input.reset()

        XCTAssertNil(input.state.panel)
        XCTAssertNil(input.state.scrub)
        XCTAssertNil(input.state.hiddenSkipSegmentID)
        XCTAssertFalse(input.state.hasRequestedAdvance)
        XCTAssertEqual(input.state.chrome, .transport)
        XCTAssertTrue(input.state.isStatsOn)
    }

    // MARK: A pick from the Episodes tab (#33)

    private let client = JellyfinAPIClient(
        baseURL: URL(string: "https://jellyfin.example.com")!, accessToken: "tok", session: MockURLProtocol.makeSession()
    )

    private func episode(_ id: String) -> MediaItem {
        MediaItem(dto: BaseItemDto(id: id, name: id, type: .episode), images: ImageURLBuilder(baseURL: URL(string: "https://jellyfin.example.com")!))
    }

    private func makeHost(engine: FakePlaybackEngine = FakePlaybackEngine()) -> (TVPlayerHostController, [String]) {
        let host = TVPlayerHostController(
            viewModel: PlayerViewModel(client: client, userID: "user-1", itemID: "ep-1", engine: engine, nightMode: .isolated())
        )
        return (host, [])
    }

    func test_chosenEpisode_oneVersion_playsInPlaceOnTheSameEngine() async throws {
        let engine = FakePlaybackEngine()
        let (host, _) = makeHost(engine: engine)
        var built: [(String, String?, ObjectIdentifier)] = []
        host.makeViewModel = { itemID, mediaSourceID, engine in
            built.append((itemID, mediaSourceID, ObjectIdentifier(engine as AnyObject)))
            return PlayerViewModel(client: self.client, userID: "user-1", itemID: itemID, engine: engine, nightMode: .isolated())
        }
        var asked: [String] = []
        host.decideChosenVersion = { item in
            asked.append(item.id)
            return .play(mediaSourceID: "ep-3-src")
        }

        host.playChosenEpisode(episode("ep-3"))
        try await waitUntil { !built.isEmpty }

        XCTAssertEqual(asked, ["ep-3"])
        XCTAssertEqual(built.first?.0, "ep-3")
        XCTAssertEqual(built.first?.1, "ep-3-src")
        XCTAssertEqual(built.first?.2, ObjectIdentifier(engine), "the same engine, never a new one")
        host.close()
    }

    func test_chosenEpisode_thatAsks_pausesForTheQuestion_andPlaysNothing() async throws {
        let engine = FakePlaybackEngine()
        let (host, _) = makeHost(engine: engine)
        var built = 0
        host.makeViewModel = { itemID, _, engine in
            built += 1
            return PlayerViewModel(client: self.client, userID: "user-1", itemID: itemID, engine: engine, nightMode: .isolated())
        }
        let versions = [MediaVersion(id: "a", label: "4K"), MediaVersion(id: "b", label: "1080p")]
        host.decideChosenVersion = { _ in .ask(versions: versions, lastPlayedID: nil) }

        host.playChosenEpisode(episode("ep-3"))
        try await waitUntil { engine.pauseCallCount > 0 }

        XCTAssertEqual(built, 0, "nothing plays until a version is chosen")
        host.close()
    }

    func test_chosenEpisode_ignoredWhileAnotherIsBeingDecided() async throws {
        let (host, _) = makeHost()
        var asked = 0
        host.decideChosenVersion = { _ in
            asked += 1
            try? await Task.sleep(for: .milliseconds(200))
            return .play(mediaSourceID: nil)
        }
        host.makeViewModel = { itemID, _, engine in
            PlayerViewModel(client: self.client, userID: "user-1", itemID: itemID, engine: engine, nightMode: .isolated())
        }

        host.playChosenEpisode(episode("ep-3"))
        host.playChosenEpisode(episode("ep-4"))
        try await Task.sleep(for: .milliseconds(400))

        XCTAssertEqual(asked, 1)
        host.close()
    }
}
