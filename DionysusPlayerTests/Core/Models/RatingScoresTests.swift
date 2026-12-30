import XCTest
@testable import Dionysus

/// The critics and audience scores (#79): the range guards, the 60% rule,
/// the icon each setting draws and what VoiceOver reads.
final class RatingScoresTests: XCTestCase {
    private let images = ImageURLBuilder(baseURL: URL(string: "https://jellyfin.example.com")!, accessToken: "tok")

    func test_criticScore_hiddenOutsideRange() {
        XCTAssertNil(CriticScore(nil))
        XCTAssertNil(CriticScore(-1))
        XCTAssertNil(CriticScore(100.1))
        XCTAssertNil(CriticScore(101))
        XCTAssertEqual(CriticScore(0)?.percent, 0)
        XCTAssertEqual(CriticScore(100)?.percent, 100)
    }

    func test_criticScore_threshold() {
        XCTAssertEqual(CriticScore.favourableThreshold, 60)
        XCTAssertEqual(CriticScore(59)?.isFavourable, false)
        XCTAssertEqual(CriticScore(60)?.isFavourable, true)
        // The rule reads the number shown, so the icon never disagrees with it.
        XCTAssertEqual(CriticScore(59.5)?.percent, 60)
        XCTAssertEqual(CriticScore(59.5)?.isFavourable, true)
        XCTAssertEqual(CriticScore(59.4)?.percent, 59)
        XCTAssertEqual(CriticScore(59.4)?.isFavourable, false)
        XCTAssertEqual(CriticScore(0)?.isFavourable, false)
        XCTAssertEqual(CriticScore(100)?.isFavourable, true)
        XCTAssertEqual(CriticScore(94)?.text, "94%")
    }

    func test_criticScore_symbolPerStyle() {
        let fresh = CriticScore(94)!, rotten = CriticScore(42)!
        XCTAssertEqual(fresh.symbol(.tomato), .tomatoFresh)
        XCTAssertEqual(rotten.symbol(.tomato), .tomatoRotten)
        XCTAssertEqual(fresh.symbol(.generic), .favourable)
        XCTAssertEqual(rotten.symbol(.generic), .unfavourable)
        XCTAssertEqual(CriticRatingSymbol.tomatoFresh.imageName, "tomato.fresh")
        XCTAssertEqual(CriticRatingSymbol.tomatoRotten.imageName, "tomato.rotten")
        XCTAssertEqual(CriticRatingSymbol.favourable.imageName, "hand.thumbsup.fill")
        XCTAssertEqual(CriticRatingSymbol.unfavourable.imageName, "hand.thumbsdown.fill")
        XCTAssertFalse(CriticRatingSymbol.tomatoFresh.isSystemSymbol)
        XCTAssertTrue(CriticRatingSymbol.favourable.isSystemSymbol)
    }

    func test_criticScore_accessibilityLabels() {
        let fresh = CriticScore(94)!, rotten = CriticScore(42)!
        XCTAssertEqual(fresh.accessibilityLabel(.tomato), "Rotten Tomatoes critics score: 94 percent, Fresh")
        XCTAssertEqual(rotten.accessibilityLabel(.tomato), "Rotten Tomatoes critics score: 42 percent, Rotten")
        XCTAssertEqual(fresh.accessibilityLabel(.generic), "Critics score: 94 percent, favourable")
        XCTAssertEqual(rotten.accessibilityLabel(.generic), "Critics score: 42 percent, unfavourable")
    }

    func test_audienceScore_hiddenOutsideRange() {
        XCTAssertNil(AudienceScore(nil))
        XCTAssertNil(AudienceScore(-0.1))
        XCTAssertNil(AudienceScore(10.1))
        XCTAssertNil(AudienceScore(85))
        XCTAssertNotNil(AudienceScore(0))
        XCTAssertNotNil(AudienceScore(10))
    }

    func test_audienceScore_textAndLabel() {
        let score = AudienceScore(7.85)!
        XCTAssertEqual(score.text, String(format: "%.1f", 7.85))
        XCTAssertEqual(score.accessibilityLabel, "Audience rating: \(score.text) out of 10")
        XCTAssertEqual(AudienceScore(7.5)?.text, "7.5")
    }

    func test_mediaItem_readsBothFields() {
        var dto = BaseItemDto(id: "m", name: "M", type: .movie)
        dto.criticRating = 94
        dto.communityRating = 7.5
        let item = MediaItem(dto: dto, images: images)
        XCTAssertEqual(item.criticScore?.percent, 94)
        XCTAssertEqual(item.audienceScore?.text, "7.5")

        dto.communityRating = 85
        XCTAssertNil(MediaItem(dto: dto, images: images).audienceScore)
    }

    func test_baseItemDto_decodesCriticRating() throws {
        let json = Data(#"{"Id":"m","Name":"M","Type":"Movie","CriticRating":94}"#.utf8)
        let dto = try JellyfinJSON.decoder.decode(BaseItemDto.self, from: json)
        XCTAssertEqual(dto.criticRating, 94)
    }

    func test_iconStyle_defaultIsTomato() {
        XCTAssertEqual(criticRatingIconDefault, .tomato)
        XCTAssertEqual(criticRatingIconStorageKey, "criticRatingIcon")
        let defaults = UserDefaults(suiteName: #function)!
        defer { defaults.removePersistentDomain(forName: #function) }
        defaults.set("generic", forKey: criticRatingIconStorageKey)
        XCTAssertEqual(defaults.string(forKey: criticRatingIconStorageKey).flatMap(CriticRatingIconStyle.init(rawValue:)), .generic)
    }
}
