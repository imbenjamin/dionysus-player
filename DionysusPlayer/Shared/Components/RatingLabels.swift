import SwiftUI

/// The audience score: a star and its value out of 10. One VoiceOver stop
/// ("Audience rating: 7.9 out of 10"), not the star's symbol name then a
/// bare number. A plain `HStack` rather than `Label`, whose icon/title gap
/// read as two items. Takes its colour and font from the row it sits in.
struct AudienceScoreLabel: View {
    let score: AudienceScore

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill")
            Text(verbatim: score.text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.accessibilityLabel)
        .accessibilityIdentifier(A11yID.Rating.audience)
    }
}

/// The critics score (#79): the icon Profile → Appearance → Critic Rating
/// Icon picks, then the percentage. Mono, like the star: the icon takes the
/// row's colour, and its shape alone tells fresh from rotten.
struct CriticScoreLabel: View {
    let score: CriticScore
    @AppStorage(criticRatingIconStorageKey) private var style = criticRatingIconDefault

    var body: some View {
        let symbol = score.symbol(style)
        HStack(spacing: 3) {
            Image(criticSymbol: symbol)
            Text(verbatim: score.text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.accessibilityLabel(style))
        .accessibilityIdentifier(A11yID.Rating.critic(symbol.rawValue))
    }
}

extension Image {
    /// The tomatoes are the app's own symbols; the thumbs are the system's.
    init(criticSymbol symbol: CriticRatingSymbol) {
        if symbol.isSystemSymbol {
            self.init(systemName: symbol.imageName)
        } else {
            self.init(symbol.imageName)
        }
    }
}
