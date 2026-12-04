import XCTest
@testable import Dionysus

/// One item's trailer (#34): a file before a link, YouTube links only. Which
/// levels a page lists is `AssetDetailViewModel.trailerChoices`.
final class TrailerChoiceTests: XCTestCase {
    private let images = ImageURLBuilder(baseURL: URL(string: "https://jellyfin.example.com")!, accessToken: "tok")
    private let goodLink = "https://www.youtube.com/watch?v=Kv6apbWxb5M"

    private func item(
        _ id: String, _ type: BaseItemKind, name: String = "Title",
        files: Int? = nil, links: [String]? = nil, index: Int? = nil, seriesName: String? = nil
    ) -> MediaItem {
        var dto = BaseItemDto(id: id, name: name, type: type)
        dto.localTrailerCount = files
        dto.remoteTrailers = links.map { $0.map { MediaUrl(url: $0, name: "Trailer") } }
        dto.indexNumber = index
        dto.seriesName = seriesName
        return MediaItem(dto: dto, images: images)
    }

    func test_fileBeatsLinkOnTheSameItem() {
        let movie = item("m", .movie, files: 1, links: [goodLink])
        XCTAssertEqual(TrailerChoice.resolve(movie), .serverFile(owner: movie))
    }

    func test_firstValidYouTubeLinkWins() {
        let movie = item("m", .movie, links: [
            "https://vimeo.com/1", "not a url", goodLink, "https://www.youtube.com/watch?v=jX1m45CwvJ8"
        ])
        XCTAssertEqual(TrailerChoice.resolve(movie), .youTube(videoID: "Kv6apbWxb5M", owner: movie))
    }

    func test_noUsableTrailerIsNil() {
        XCTAssertNil(TrailerChoice.resolve(item("m", .movie)))
        XCTAssertNil(TrailerChoice.resolve(item("m", .movie, files: 0, links: [])))
        XCTAssertNil(TrailerChoice.resolve(item("m", .movie, links: ["https://vimeo.com/1"])))
    }

    /// A YouTube trailer's own name from the server, for its card; none for
    /// a file, or a link with an empty or missing name.
    func test_linkName() {
        var dto = BaseItemDto(id: "sh", name: "House of the Dragon", type: .series)
        dto.remoteTrailers = [MediaUrl(url: "https://vimeo.com/1", name: "Teaser"), MediaUrl(url: goodLink, name: "Official Trailer")]
        XCTAssertEqual(TrailerChoice.resolve(MediaItem(dto: dto, images: images))?.linkName, "Official Trailer")
        dto.remoteTrailers = [MediaUrl(url: goodLink, name: "")]
        XCTAssertNil(TrailerChoice.resolve(MediaItem(dto: dto, images: images))?.linkName)
        XCTAssertNil(TrailerChoice.resolve(item("m", .movie, files: 1))?.linkName)
    }

    func test_videoIDForms() {
        XCTAssertEqual(TrailerChoice.youTubeVideoID(from: "https://youtube.com/watch?v=Kv6apbWxb5M&t=10"), "Kv6apbWxb5M")
        XCTAssertEqual(TrailerChoice.youTubeVideoID(from: "https://m.youtube.com/watch?v=Kv6apbWxb5M"), "Kv6apbWxb5M")
        XCTAssertEqual(TrailerChoice.youTubeVideoID(from: "https://www.youtube.com/watch?v=Kv6apbWxb5M"), "Kv6apbWxb5M")
        XCTAssertEqual(TrailerChoice.youTubeVideoID(from: "https://youtu.be/Kv6apbWxb5M"), "Kv6apbWxb5M")
        XCTAssertNil(TrailerChoice.youTubeVideoID(from: "https://www.youtube.com/watch?v=short"))
        XCTAssertNil(TrailerChoice.youTubeVideoID(from: "https://www.youtube.com/channel/x"))
        XCTAssertNil(TrailerChoice.youTubeVideoID(from: "https://evil.example/watch?v=Kv6apbWxb5M"))
    }

    func test_playerTitles() {
        XCTAssertEqual(TrailerChoice.playerTitle(for: item("m", .movie, name: "A Grand Day Out")), "Trailer - A Grand Day Out")
        XCTAssertEqual(TrailerChoice.playerTitle(for: item("sh", .series, name: "The Last of Us")), "Trailer - The Last of Us")
        XCTAssertEqual(
            TrailerChoice.playerTitle(for: item("s", .season, name: "Season 3", index: 3, seriesName: "The Last of Us")),
            "Trailer - The Last of Us S3")
        XCTAssertEqual(
            TrailerChoice.playerTitle(for: item("s", .season, name: "Specials", index: 0, seriesName: "The Last of Us")),
            "Trailer - The Last of Us S0")
        XCTAssertEqual(TrailerChoice.playerTitle(for: item("s", .season, name: "Specials")), "Trailer - Specials")
        XCTAssertEqual(TrailerChoice.playerTitle(for: item("e", .episode, name: "Long, Long Time")), "Trailer - Long, Long Time")
    }

    func test_urls() {
        XCTAssertEqual(TrailerChoice.youTubeWebURL(videoID: "Kv6apbWxb5M").absoluteString, "https://www.youtube.com/watch?v=Kv6apbWxb5M")
        XCTAssertEqual(TrailerChoice.youTubeAppURL(videoID: "Kv6apbWxb5M").absoluteString, "youtube://www.youtube.com/watch?v=Kv6apbWxb5M")
        // hqdefault: the one size every video has (maxresdefault isn't).
        XCTAssertEqual(TrailerChoice.youTubeThumbnailURL(videoID: "Kv6apbWxb5M").absoluteString, "https://i.ytimg.com/vi/Kv6apbWxb5M/hqdefault.jpg")
    }
}
