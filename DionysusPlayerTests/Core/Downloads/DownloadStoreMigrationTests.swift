import SwiftData
import XCTest
@testable import Dionysus

/// Downloads made before #79 must survive the upgrade. SwiftData stores
/// `DownloadedItemMetadata` as a composite attribute, so a field added to it
/// changes the store's schema. A store that fails to open is replaced by an
/// empty in-memory one, hiding every download (`DownloadStore.makeDefault()`,
/// DOWNLOADS.md). This writes a row with the model as it was before
/// `criticRating`, then reopens the same file with today's model, as an
/// upgrade does.
final class DownloadStoreMigrationTests: XCTestCase {
    /// `DownloadedItem` and its metadata as they were before #79: the stored
    /// properties only, verbatim, under the same entity name.
    enum BeforeCriticRating {
        struct DownloadedItemMetadata: Codable, Equatable {
            var overview: String?
            var taglines: [String]
            var genres: [String]
            var studios: [String]
            var productionYear: Int?
            var premiereDate: Date?
            var communityRating: Double?
            var officialRating: String?
            var people: [DownloadedPerson]
        }

        @Model
        final class DownloadedItem {
            @Attribute(.unique) var itemID: String
            var userID: String
            var mediaSourceID: String?
            var versionLabel: String?
            var kindRaw: String
            var title: String
            var seriesID: String?
            var seriesTitle: String?
            var seasonID: String?
            var seasonNumber: Int?
            var episodeNumber: Int?
            var episodeLabel: String?
            var runtimeTicks: Int64?
            var requestedResolutionRaw: String
            var requestedPresetRaw: String
            var videoCodec: String?
            var audioCodec: String?
            var width: Int?
            var height: Int?
            var bitrate: Int?
            var isHDR: Bool
            var selectedAudioTrackIndex: Int?
            var selectedAudioTrackTitle: String?
            var videoFilePath: String
            var subtitleFiles: [DownloadedSubtitleFile]
            var fontFiles: [DownloadedFontFile] = []
            var skippedSubtitleTracks: [String]
            var statusRaw: String
            var totalBytesExpected: Int64
            var bytesDownloaded: Int64
            var errorMessage: String?
            var pendingDownloadURLString: String?
            var createdAt: Date
            var resumePositionTicks: Int64
            var isPlayed: Bool
            var playedPercentage: Double
            var lastPlayedAt: Date?
            var pendingSync: Bool
            var lastSyncedAt: Date?
            var markedForDeletion: Bool
            var metadata: DownloadedItemMetadata
            var posterImagePath: String?
            var backdropImagePath: String?
            var logoImagePath: String?
            var thumbImagePath: String?
            var segments: [DownloadedSegment]
            var chapters: [DownloadedChapter] = []
            var trickplayInfo: TrickplayInfo?
            var episodeNumberEnd: Int?
            var hasNextEpisodeRecord: Bool?
            var nextEpisodeSeasonNumber: Int?
            var nextEpisodeNumber: Int?

            init(itemID: String, metadata: DownloadedItemMetadata) {
                self.itemID = itemID
                self.userID = "x"
                self.kindRaw = "x"
                self.title = "x"
                self.requestedResolutionRaw = "x"
                self.requestedPresetRaw = "x"
                self.isHDR = false
                self.videoFilePath = "x"
                self.subtitleFiles = []
                self.skippedSubtitleTracks = []
                self.statusRaw = "x"
                self.totalBytesExpected = 0
                self.bytesDownloaded = 0
                self.createdAt = Date(timeIntervalSince1970: 0)
                self.resumePositionTicks = 0
                self.isPlayed = false
                self.playedPercentage = 0
                self.pendingSync = false
                self.markedForDeletion = false
                self.metadata = metadata
                self.segments = []
            }
        }
    }

    func test_downloadsSavedBeforeCriticRating_openWithTodaysModel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("downloads.store")

        do {
            let schema = Schema([BeforeCriticRating.DownloadedItem.self])
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let context = ModelContext(container)
            let metadata = BeforeCriticRating.DownloadedItemMetadata(
                overview: "An overview", taglines: [], genres: ["Drama"], studios: [], productionYear: 2017,
                premiereDate: nil, communityRating: 7.5, officialRating: "PG", people: [DownloadedPerson(name: "Ann", role: nil)]
            )
            context.insert(BeforeCriticRating.DownloadedItem(itemID: "movie-01", metadata: metadata))
            try context.save()
        }

        let schema = Schema([DownloadedItem.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
        let items = try ModelContext(container).fetch(FetchDescriptor<DownloadedItem>())
        XCTAssertEqual(items.map(\.itemID), ["movie-01"])
        XCTAssertEqual(items.first?.metadata.communityRating, 7.5)
        XCTAssertEqual(items.first?.metadata.genres, ["Drama"])
        XCTAssertNil(items.first?.metadata.criticRating)
    }
}
