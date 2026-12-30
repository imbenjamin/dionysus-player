import Foundation

/// The two scores a detail page shows (#79): the audience's out of 10
/// (`CommunityRating`) and the critics' percentage (`CriticRating`, the
/// Rotten Tomatoes Tomatometer when Jellyfin's bundled OMDb provider wrote
/// it). Both are hidden outside their scale: Jellyfin's NFO parser writes
/// any named rating, a percentage included, into `CommunityRating` without
/// checking its range.

/// Profile → Appearance → Critic Rating Icon. The server never says where a
/// critics score came from, so whether it's drawn as a tomato is the
/// user's call.
enum CriticRatingIconStyle: String, CaseIterable, Identifiable {
    case tomato
    case generic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tomato: String(localized: "Tomato")
        case .generic: String(localized: "Generic")
        }
    }
}

/// Read through `@AppStorage` by every label and both settings pages. An
/// `@AppStorage` default writes nothing until the picker changes, so each
/// site declares `criticRatingIconDefault`.
let criticRatingIconStorageKey = "criticRatingIcon"
let criticRatingIconDefault = CriticRatingIconStyle.tomato

/// The icon beside a critics score. The tomatoes are the app's own symbols
/// (`Assets.xcassets`), drawn from scratch; the generic pair are the
/// system's.
enum CriticRatingSymbol: String {
    case tomatoFresh, tomatoRotten, favourable, unfavourable

    var imageName: String {
        switch self {
        case .tomatoFresh: "tomato.fresh"
        case .tomatoRotten: "tomato.rotten"
        case .favourable: "hand.thumbsup.fill"
        case .unfavourable: "hand.thumbsdown.fill"
        }
    }

    var isSystemSymbol: Bool { self == .favourable || self == .unfavourable }
}

struct CriticScore: Equatable {
    /// Rotten Tomatoes' rule: fresh at 60% and above, rotten at 59% and below.
    static let favourableThreshold = 60

    /// Rounded half up. The threshold reads this, not the raw value, so the
    /// icon always agrees with the number shown beside it.
    let percent: Int

    init?(_ rating: Double?) {
        guard let rating, (0...100).contains(rating) else { return nil }
        percent = Int(rating.rounded(.toNearestOrAwayFromZero))
    }

    var isFavourable: Bool { percent >= Self.favourableThreshold }

    var text: String { "\(percent)%" }

    func symbol(_ style: CriticRatingIconStyle) -> CriticRatingSymbol {
        switch style {
        case .tomato: isFavourable ? .tomatoFresh : .tomatoRotten
        case .generic: isFavourable ? .favourable : .unfavourable
        }
    }

    func accessibilityLabel(_ style: CriticRatingIconStyle) -> String {
        switch (style, isFavourable) {
        case (.tomato, true): String(localized: "Rotten Tomatoes critics score: \(percent) percent, Fresh")
        case (.tomato, false): String(localized: "Rotten Tomatoes critics score: \(percent) percent, Rotten")
        case (.generic, true): String(localized: "Critics score: \(percent) percent, favourable")
        case (.generic, false): String(localized: "Critics score: \(percent) percent, unfavourable")
        }
    }
}

struct AudienceScore: Equatable {
    let value: Double

    init?(_ rating: Double?) {
        guard let rating, (0...10).contains(rating) else { return nil }
        value = rating
    }

    var text: String { String(format: "%.1f", value) }

    var accessibilityLabel: String { String(localized: "Audience rating: \(text) out of 10") }
}
