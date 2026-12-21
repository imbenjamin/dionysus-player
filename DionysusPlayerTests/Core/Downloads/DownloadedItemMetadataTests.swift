import XCTest
@testable import Dionysus

/// `DownloadedItemMetadata`'s Codable shape (#79): metadata written before
/// `criticRating` still decodes. The store's own upgrade, which SwiftData
/// runs on a composite attribute rather than through `Codable`, is
/// `DownloadStoreMigrationTests`'.
final class DownloadedItemMetadataTests: XCTestCase {
    func test_downloadedMetadata_decodesWithoutCriticRating() throws {
        let saved = Data("""
        {"overview":"An overview","taglines":["A tagline"],"genres":["Drama"],"studios":["Vantage Film"],
         "productionYear":2017,"communityRating":7.5,"officialRating":"PG","people":[{"name":"Ann","role":"Lead"}]}
        """.utf8)
        let metadata = try JSONDecoder().decode(DownloadedItemMetadata.self, from: saved)
        XCTAssertNil(metadata.criticRating)
        XCTAssertEqual(metadata.overview, "An overview")
        XCTAssertEqual(metadata.taglines, ["A tagline"])
        XCTAssertEqual(metadata.genres, ["Drama"])
        XCTAssertEqual(metadata.studios, ["Vantage Film"])
        XCTAssertEqual(metadata.productionYear, 2017)
        XCTAssertEqual(metadata.communityRating, 7.5)
        XCTAssertEqual(metadata.officialRating, "PG")
        XCTAssertEqual(metadata.people.first?.name, "Ann")
    }

    func test_downloadedMetadata_roundTripsCriticRating() throws {
        let metadata = DownloadedItemMetadata(
            overview: nil, taglines: [], genres: [], studios: [], productionYear: nil, premiereDate: nil,
            communityRating: 7.5, criticRating: 94, officialRating: nil, people: []
        )
        let decoded = try JSONDecoder().decode(DownloadedItemMetadata.self, from: JSONEncoder().encode(metadata))
        XCTAssertEqual(decoded.criticRating, 94)
        XCTAssertEqual(decoded, metadata)
    }
}
