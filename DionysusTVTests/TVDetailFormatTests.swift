import XCTest
@testable import Dionysus

final class TVDetailFormatTests: XCTestCase {
    private let images = ImageURLBuilder(baseURL: URL(string: "http://h")!, accessToken: nil)

    private func item(_ dto: BaseItemDto) -> MediaItem { MediaItem(dto: dto, images: images) }

    func test_timeLeft_roundsUpToWholeMinutes() {
        // 95 minutes long, 48 minutes in: 47 left.
        XCTAssertEqual(TVDetailFormat.timeLeft(runTimeTicks: 95 * 600_000_000, resumeSeconds: 48 * 60), "47 min left")
        // 30 seconds left still reads as a minute, never "0 min left".
        XCTAssertEqual(TVDetailFormat.timeLeft(runTimeTicks: 600_000_000, resumeSeconds: 30), "1 min left")
    }

    func test_timeLeft_isNilWithoutAResumePoint_orARuntime() {
        XCTAssertNil(TVDetailFormat.timeLeft(runTimeTicks: 600_000_000, resumeSeconds: nil))
        XCTAssertNil(TVDetailFormat.timeLeft(runTimeTicks: 600_000_000, resumeSeconds: 0))
        XCTAssertNil(TVDetailFormat.timeLeft(runTimeTicks: nil, resumeSeconds: 30))
        XCTAssertNil(TVDetailFormat.timeLeft(runTimeTicks: 0, resumeSeconds: 30))
    }

    /// A position past the end (a stale resume point on a re-encoded file)
    /// must not read as a negative time.
    func test_timeLeft_isNilWhenThePositionIsPastTheEnd() {
        XCTAssertNil(TVDetailFormat.timeLeft(runTimeTicks: 600_000_000, resumeSeconds: 120))
    }

    func test_playTitle_forAMovie() {
        let fresh = item(BaseItemDto(id: "m", name: "Arrival", type: .movie))
        XCTAssertEqual(TVDetailFormat.playTitle(target: fresh, isShow: false), "Play")
        var dto = BaseItemDto(id: "m", name: "Arrival", type: .movie)
        dto.runTimeTicks = 95 * 600_000_000
        var userData = UserItemDataDto()
        userData.playbackPositionTicks = 48 * 600_000_000
        dto.userData = userData
        XCTAssertEqual(TVDetailFormat.playTitle(target: item(dto), isShow: false), "Resume")
    }

    /// A rewatch stopped partway keeps `Played` with a new position, and
    /// offers Resume and Restart (Benjamin, 2026-10-14).
    func test_playTitle_playedWithPosition_saysResume() {
        var dto = BaseItemDto(id: "m", name: "Arrival", type: .movie)
        dto.runTimeTicks = 95 * 600_000_000
        dto.userData = UserItemDataDto(playbackPositionTicks: 48 * 600_000_000, played: true)
        XCTAssertEqual(TVDetailFormat.playTitle(target: item(dto), isShow: false), "Resume")
        XCTAssertTrue(TVDetailActions.focusIDs(playTarget: item(dto)).contains(TVDetailFocus.restart))
    }

    /// Trailer (#34) sits after Play and Restart, before Watched; first
    /// when there's nothing to play.
    func test_focusIDs_placeTheTrailer() {
        var dto = BaseItemDto(id: "m", name: "Arrival", type: .movie)
        dto.runTimeTicks = 95 * 600_000_000
        dto.userData = UserItemDataDto(playbackPositionTicks: 48 * 600_000_000, played: false)
        XCTAssertEqual(
            TVDetailActions.focusIDs(playTarget: item(dto), hasMore: true, hasTrailer: true),
            [TVDetailFocus.play, TVDetailFocus.restart, TVDetailFocus.trailer, TVDetailFocus.watched, TVDetailFocus.favorite, TVDetailFocus.more]
        )
        XCTAssertEqual(
            TVDetailActions.focusIDs(playTarget: nil, hasTrailer: true),
            [TVDetailFocus.trailer, TVDetailFocus.watched, TVDetailFocus.favorite]
        )
        XCTAssertFalse(TVDetailActions.focusIDs(playTarget: item(dto)).contains(TVDetailFocus.trailer))
    }

    /// A show page's trailers follow the episode Play starts, as Watched and
    /// More Actions do, read from the season's list, which carries its
    /// trailer fields; with nothing to play, the page's own item.
    func test_trailerSubject_isTheEpisodePlayStarts() {
        let show = item(BaseItemDto(id: "show", name: "House of the Dragon", type: .series))
        let resolved = item(BaseItemDto(id: "e4", name: "Tumbleton", type: .episode))
        var listed = BaseItemDto(id: "e4", name: "Tumbleton", type: .episode)
        listed.remoteTrailers = [MediaUrl(url: "https://www.youtube.com/watch?v=yvHIhb5sLCQ", name: "Trailer")]
        let fromList = item(listed)
        XCTAssertEqual(
            TVShowDetailView.trailerSubject(playTarget: resolved, loadedEpisodes: [fromList], page: show).dto.remoteTrailers?.count, 1,
            "The list's copy, with its trailer")
        XCTAssertEqual(TVShowDetailView.trailerSubject(playTarget: resolved, loadedEpisodes: [], page: show).id, "e4")
        XCTAssertEqual(TVShowDetailView.trailerSubject(playTarget: nil, loadedEpisodes: [fromList], page: show).id, "show")
    }

    func test_playTitle_playedWithoutPosition_saysPlay() {
        var dto = BaseItemDto(id: "m", name: "Arrival", type: .movie)
        dto.userData = UserItemDataDto(playbackPositionTicks: 0, played: true)
        XCTAssertEqual(TVDetailFormat.playTitle(target: item(dto), isShow: false), "Play")
        XCTAssertFalse(TVDetailActions.focusIDs(playTarget: item(dto)).contains(TVDetailFocus.restart))
    }

    func test_playTitle_forAShow_namesTheEpisode() {
        var dto = BaseItemDto(id: "e", name: "Alone in the Night", type: .episode)
        dto.parentIndexNumber = 1
        dto.indexNumber = 3
        XCTAssertEqual(TVDetailFormat.playTitle(target: item(dto), isShow: true), "Play S1:E3")
    }

    /// Review Focus 4: a show with seasons and no episodes has nothing to
    /// play, so there is no title and the page draws no Play button.
    func test_showWithoutEpisodes_hasNoPlayTitle() {
        XCTAssertNil(TVDetailFormat.playTitle(target: nil, isShow: true))
    }

    func test_metadata_skipsWhatTheItemLacks() {
        var dto = BaseItemDto(id: "m", name: "Arrival", type: .movie)
        dto.officialRating = "PG-13"
        dto.genres = ["Sci-Fi", "Drama", "Mystery"]
        // No year and no runtime: neither leaves a gap or a stray separator.
        XCTAssertEqual(TVDetailFormat.metadata(for: item(dto)).map(\.text), ["PG-13", "Sci-Fi, Drama"])
    }

    /// VoiceOver read "1h 48m" as "1 H 48 meters" (Benjamin, on device, M5).
    func test_metadata_speaksTheRuntimeInWords() {
        var dto = BaseItemDto(id: "m", name: "Arrival", type: .movie)
        dto.runTimeTicks = Int64(108 * 60) * 10_000_000
        let runtime = TVDetailFormat.metadata(for: item(dto)).first
        XCTAssertEqual(runtime?.text, "1h 48m")
        XCTAssertEqual(runtime?.spoken, "1 hour, 48 minutes")
    }
}
