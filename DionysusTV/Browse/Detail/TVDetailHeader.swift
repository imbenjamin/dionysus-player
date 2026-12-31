import SwiftUI

/// The item's backdrop behind the whole page, the rail included, under the
/// prototype's two scrims: dark from the left for the text, and dark from
/// the bottom for the rails.
struct TVDetailBackdrop: View {
    let item: MediaItem
    /// Blurred and dimmed once focus is in the rails below the header
    /// (Benjamin, 2026-10-02), so their titles and captions read against it.
    var isBlurred = false
    private static let ground = Color(red: 11 / 255, green: 2 / 255, blue: 8 / 255)

    var body: some View {
        ZStack {
            Self.ground
            // No placeholder (Benjamin, 2026-10-02): until the backdrop is
            // there, and if it never arrives, the page is just its ground.
            TVHeldImage(item.backdropImageURL, url: { $0 }) { url in
                AsyncRemoteImage(url: url, retryPatience: .extended, showsPlaceholder: false)
            }
                .blur(radius: isBlurred ? 40 : 0)
                .overlay { Self.ground.opacity(isBlurred ? 0.55 : 0) }
            LinearGradient(colors: [Self.ground.opacity(0.92), Self.ground.opacity(0)], startPoint: .leading, endPoint: UnitPoint(x: 0.7, y: 0.5))
            LinearGradient(
                stops: [.init(color: Self.ground, location: 0), .init(color: Self.ground.opacity(0.75), location: 0.3), .init(color: Self.ground.opacity(0), location: 0.6)],
                startPoint: .bottom, endPoint: .top
            )
        }
        .animation(.easeInOut(duration: 0.3), value: isBlurred)
        .accessibilityHidden(true)
    }
}

/// Logo (title text until it loads, or when there is none), the metadata
/// line and the format badges: the overview and the actions are focusable,
/// so the page lays those out itself.
struct TVDetailHeader: View {
    let item: MediaItem
    var showsBadges = true
    /// Whose logo shows, when not the item's own: on a show's page, the
    /// episode's or season's the page is on.
    var logoSource: MediaItem?
    /// Whose format badges show, when not the item's own: a show has no
    /// media source, so its page shows those of the episode Play starts.
    var badgeSource: MediaItem?
    var titleIdentifier = A11yID.TV.Detail.title
    /// While the full item is still loading its badge row's space is held,
    /// so the rows above don't jump when the media source arrives: a tile
    /// hands the page a lighter copy of the item without one.
    var isLoading = false

    private var separator: some View {
        Text(verbatim: "·").foregroundStyle(.tertiary).accessibilityHidden(true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            logo
                .frame(width: 640, height: 210, alignment: .bottomLeading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.name)
                // No header trait: VoiceOver on tvOS reads what sits beside the
                // focused button, but skips a header, so the title was never
                // read (measured, M5).
                .accessibilityIdentifier(titleIdentifier)
            let facts = TVDetailFormat.metadata(for: item)
            HStack(spacing: 16) {
                ForEach(Array(facts.enumerated()), id: \.offset) { index, part in
                    if index > 0 { separator }
                    Text(verbatim: part.text).accessibilityLabel(Text(verbatim: part.spoken))
                }
                // A dot only after something, so a title with no facts
                // doesn't open its line with one.
                if let audience = item.audienceScore {
                    if !facts.isEmpty { separator }
                    AudienceScoreLabel(score: audience)
                        .foregroundStyle(Color.dionysusRoseGoldLight)
                }
                if let critic = item.criticScore {
                    if !facts.isEmpty || item.audienceScore != nil { separator }
                    CriticScoreLabel(score: critic)
                        .foregroundStyle(Color.dionysusRoseGoldLight)
                }
            }
            .font(.callout.weight(.semibold))
            let badges = (badgeSource ?? item).metadataBadges
            if showsBadges, isLoading || !badges.isEmpty {
                HStack(spacing: 12) {
                    // Holds the row's height while it's empty.
                    Text(verbatim: " ").font(.caption2.weight(.bold)).padding(.vertical, 5).accessibilityHidden(true)
                    ForEach(badges, id: \.self) { badge in
                        Text(verbatim: badge)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.5), lineWidth: 2))
                    }
                }
                // One element in full words, as iOS's row: each badge alone
                // was a stop of its own, read "DD plus", "CC" (M5).
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: MediaItem.spokenBadges(badges)))
                .accessibilityIdentifier(A11yID.TV.Detail.badges)
                // While loading the row is only holding its space. A combined
                // element, so `false` here hides nothing inside it.
                .accessibilityHidden(badges.isEmpty)
            }
        }
    }

    @ViewBuilder
    private var logo: some View {
        // The title is held with the logo, so a hero turning between two
        // titles with no logo fades its text as well.
        TVHeldImage(TVLogoFace(url: (logoSource ?? item).logoImageURL, title: item.name), url: \.url, fadeID: { $0.fadeID }) { face in
            let title = Text(verbatim: face.title).font(.system(size: 76, weight: .bold)).lineLimit(2).minimumScaleFactor(0.5)
            if let url = face.url {
                LogoImageView(url: url, fallback: title, retryPatience: .extended)
            } else {
                title
            }
        }
    }
}

/// What the logo's space shows: the logo, or the title until it loads or
/// when there is none.
struct TVLogoFace: Hashable {
    let url: URL?
    let title: String

    /// The face whatever access token its URL carries, so a new token
    /// doesn't fade a logo into itself.
    var fadeID: AnyHashable {
        AnyHashable(TVLogoFace(url: url.map(RemoteImageLoader.imageIdentity(of:)), title: title))
    }
}
