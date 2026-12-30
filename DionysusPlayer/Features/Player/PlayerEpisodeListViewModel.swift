import Foundation
import Observation

/// The player's episode list (#33): the show's episodes by season, so the
/// viewer can jump to another without leaving the player. iOS draws it as
/// `EpisodeListOverlay`, the Apple TV as the panel's Episodes tab.
///
/// Streaming, the whole show is one request, grouped here into season tabs
/// opening on the playing episode's season. Playing a download (iOS), it is
/// the show's other downloads instead, never the server's (the `#if
/// DOWNLOADS` extension). Only `PlayerViewModel` makes one, and only for a
/// session `offers(item:trailerTitle:playbackQueue:)` allows.
@MainActor
@Observable
final class PlayerEpisodeListViewModel {
    enum LoadState: Equatable { case idle, loading, loaded, failed }

    /// One season tab: `id` is the season's id, `title` its name.
    struct Section: Equatable, Identifiable {
        let id: String
        let title: String
        let episodes: [MediaItem]
    }

    private(set) var state: LoadState
    private(set) var sections: [Section]
    /// The tab on show; set on load to the playing episode's season.
    private(set) var selectedSeasonIndex = 0
    let currentEpisodeID: String
    /// A download's own artwork by episode id (`LocalFileImage`); empty
    /// while streaming.
    private(set) var localThumbnailURLs: [String: URL] = [:]

    private let source: Source
    /// Built from downloads: artwork comes only from `localThumbnailURLs`,
    /// never the server, even when no download has any.
    var isFromDownloads: Bool { if case .downloads = source { true } else { false } }

    private enum Source {
        case server(client: JellyfinAPIClient, userID: String, seriesID: String, images: ImageURLBuilder)
        case downloads
    }

    init(client: JellyfinAPIClient, userID: String, seriesID: String, currentEpisodeID: String, images: ImageURLBuilder) {
        source = .server(client: client, userID: userID, seriesID: seriesID, images: images)
        self.currentEpisodeID = currentEpisodeID
        state = .idle
        sections = []
    }

    /// An already-built list, for the downloads.
    init(sections: [Section], currentEpisodeID: String, localThumbnailURLs: [String: URL]) {
        source = .downloads
        self.currentEpisodeID = currentEpisodeID
        state = .loaded
        self.sections = sections
        self.localThumbnailURLs = localThumbnailURLs
        selectCurrentSeason()
    }

    /// Every episode, in list order.
    var episodes: [MediaItem] { sections.flatMap(\.episodes) }
    var currentIndex: Int? { episodes.firstIndex { $0.id == currentEpisodeID } }
    var hasOtherEpisodes: Bool { episodes.contains { $0.id != currentEpisodeID } }

    var selectedEpisodes: [MediaItem] {
        sections.indices.contains(selectedSeasonIndex) ? sections[selectedSeasonIndex].episodes : []
    }

    /// `nil` when the playing episode is in another season.
    var currentIndexInSelectedSeason: Int? { selectedEpisodes.firstIndex { $0.id == currentEpisodeID } }

    func selectSeason(at index: Int) {
        guard !sections.isEmpty else { return }
        selectedSeasonIndex = min(max(index, 0), sections.count - 1)
    }

    /// Fetches the show once; after a failure, again. Does nothing while a
    /// fetch is running or once it has succeeded.
    func load() async {
        guard case .server(let client, let userID, let seriesID, let images) = source,
              state == .idle || state == .failed else { return }
        state = .loading
        do {
            let items = try await client.episodes(seriesID: seriesID, userID: userID).items
            sections = Self.sections(from: items.map { MediaItem(dto: $0, images: images) })
            selectCurrentSeason()
            state = .loaded
        } catch {
            state = .failed
        }
    }

    /// Back to the playing episode's season: the list opens there each
    /// time, whatever season was browsed before it closed.
    func selectCurrentSeason() {
        selectedSeasonIndex = sections.firstIndex { $0.episodes.contains { $0.id == currentEpisodeID } } ?? 0
    }

    /// Season tabs in the server's order, missing episodes (`Virtual`, no
    /// file to play) left out.
    nonisolated static func sections(from items: [MediaItem]) -> [Section] {
        var order: [String] = []
        var titles: [String: String] = [:]
        var grouped: [String: [MediaItem]] = [:]
        for item in items where item.dto.locationType != "Virtual" {
            let id = item.dto.seasonId ?? ""
            if grouped[id] == nil {
                order.append(id)
                titles[id] = item.dto.seasonName ?? ""
            }
            grouped[id, default: []].append(item)
        }
        return order.map { Section(id: $0, title: titles[$0] ?? "", episodes: grouped[$0] ?? []) }
    }

    /// An episode of a show, played on its own: not a trailer, and not a
    /// playlist session, which a pick would leave with nothing queued next.
    nonisolated static func offers(item: MediaItem, trailerTitle: String?, playbackQueue: [MediaItem]) -> Bool {
        item.kind == .episode && item.dto.seriesId != nil && trailerTitle == nil && playbackQueue.isEmpty
    }
}

#if DOWNLOADS
extension PlayerEpisodeListViewModel {
    /// The show's downloads, `current` among them, as season tabs.
    convenience init(offline current: DownloadedItem, among items: [DownloadedItem]) {
        let downloads = Self.downloadedEpisodes(of: current, among: items)
        let images = ImageURLBuilder(baseURL: URL(string: "https://offline.invalid")!)
        var order: [Int] = []
        var grouped: [Int: [MediaItem]] = [:]
        var thumbnails: [String: URL] = [:]
        for download in downloads {
            let season = download.seasonNumber ?? 0
            if grouped[season] == nil { order.append(season) }
            grouped[season, default: []].append(MediaItem(dto: Self.offlineDTO(for: download), images: images))
            if let path = download.artworkRelativePath(preferLandscape: true) {
                thumbnails[download.itemID] = DownloadFileStore.url(forRelativePath: path)
            }
        }
        let sections = order.map { season in
            Section(
                id: grouped[season]?.first?.dto.seasonId ?? "season-\(season)",
                title: String(localized: "Season \(season)"),
                episodes: grouped[season] ?? []
            )
        }
        self.init(sections: sections, currentEpisodeID: current.itemID, localThumbnailURLs: thumbnails)
    }

    /// `DownloadedNextEpisode`'s candidates (this show, this user, finished,
    /// not being deleted), `current` included, by season then episode.
    nonisolated static func downloadedEpisodes(of current: DownloadedItem, among items: [DownloadedItem]) -> [DownloadedItem] {
        guard let seriesID = current.seriesID else { return [] }
        return items
            .filter {
                $0.kind == .episode && $0.seriesID == seriesID && $0.userID == current.userID
                    && $0.status == .completed && !$0.markedForDeletion
            }
            .sorted {
                ($0.seasonNumber ?? .max, $0.episodeNumber ?? .max) < ($1.seasonNumber ?? .max, $1.episodeNumber ?? .max)
            }
    }

    /// The download as a listing row: numbering, runtime and its own
    /// watched and resume state.
    private nonisolated static func offlineDTO(for download: DownloadedItem) -> BaseItemDto {
        var dto = BaseItemDto(
            id: download.itemID, name: download.title, type: .episode, runTimeTicks: download.runtimeTicks,
            seriesId: download.seriesID, seriesName: download.seriesTitle,
            indexNumber: download.episodeNumber, parentIndexNumber: download.seasonNumber
        )
        dto.seasonId = download.seasonID
        dto.userData = UserItemDataDto(
            playbackPositionTicks: download.resumePositionTicks, playedPercentage: download.playedPercentage,
            played: download.isPlayed, isFavorite: nil
        )
        return dto
    }
}
#endif
