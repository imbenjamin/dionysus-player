import Foundation

/// One item's trailer on a detail page (#34), and how it is shown.
///
/// On one item a server file beats a link, and only YouTube links count,
/// since YouTube is opened only through YouTube. Which levels a page lists
/// (show, season, episode) is `AssetDetailViewModel.trailerChoices`.
enum TrailerChoice: Equatable {
    case serverFile(owner: MediaItem)
    case youTube(videoID: String, owner: MediaItem)

    /// YouTube's own still for a video (#34). `hqdefault` exists for every
    /// video (480x360, letterboxed, so a 16:9 frame crops the bars);
    /// `maxresdefault` is missing for some. Fetched from Google's image host
    /// as the page shows, which PRIVACY.md says.
    static func youTubeThumbnailURL(videoID: String) -> URL {
        URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")!
    }

    var owner: MediaItem {
        switch self {
        case .serverFile(let owner), .youTube(_, let owner): owner
        }
    }

    /// `item`'s own trailer: a file, else its first YouTube link, else none.
    static func resolve(_ item: MediaItem) -> TrailerChoice? {
        if (item.dto.localTrailerCount ?? 0) > 0 { return .serverFile(owner: item) }
        if let id = item.dto.remoteTrailers?.lazy.compactMap({ $0.url.flatMap(youTubeVideoID) }).first {
            return .youTube(videoID: id, owner: item)
        }
        return nil
    }

    /// A YouTube trailer's own name from the server ("Official Trailer"); nil
    /// for a file, or a link named nothing.
    var linkName: String? {
        guard case .youTube(let videoID, let owner) = self else { return nil }
        let name = owner.dto.remoteTrailers?.first { $0.url.flatMap(Self.youTubeVideoID) == videoID }?.name
        return name?.isEmpty == false ? name : nil
    }

    /// `youtube.com/watch?v=` (www., m. or bare) or `youtu.be/<id>`; an id is
    /// exactly 11 of `[A-Za-z0-9_-]`.
    static func youTubeVideoID(from url: String) -> String? {
        guard let components = URLComponents(string: url), let host = components.host?.lowercased() else { return nil }
        let id: String?
        switch host {
        case "youtube.com", "www.youtube.com", "m.youtube.com":
            id = components.path == "/watch" ? components.queryItems?.first { $0.name == "v" }?.value : nil
        case "youtu.be":
            id = components.path.split(separator: "/").first.map(String.init)
        default:
            id = nil
        }
        guard let id, id.count == 11,
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
        return id
    }

    /// "Trailer - {title}"; a season is "{show} S{number}", or its own name
    /// when it has no number.
    static func playerTitle(for owner: MediaItem) -> String {
        var title = owner.name
        if owner.kind == .season, let number = owner.dto.indexNumber, let show = owner.dto.seriesName {
            title = "\(show) S\(number)"
        }
        return String(localized: "Trailer - \(title)")
    }

    /// The form iOS opens: the YouTube app if installed, else Safari.
    static func youTubeWebURL(videoID: String) -> URL {
        URL(string: "https://www.youtube.com/watch?v=\(videoID)")!
    }

    /// The form the Apple TV opens: tvOS has no universal links.
    static func youTubeAppURL(videoID: String) -> URL {
        URL(string: "youtube://www.youtube.com/watch?v=\(videoID)")!
    }
}
