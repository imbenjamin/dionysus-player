import SwiftUI

/// The player's episode list (#33): season tabs, then the season's episodes,
/// opened from `PlayerControlsOverlay.episodesButton`. Built like
/// `ChapterPickerOverlay`, for the reasons it gives (no system presentation
/// over video, a synchronous height estimate rather than a measurement), and
/// sized from its constants so the two panels read as one component.
///
/// A row is the detail page's episode row cut down to what a jump needs:
/// thumbnail with its watched and progress marks, "S1:E4 Title", runtime,
/// and the overview where the panel is tall enough. The playing episode is
/// marked, selected and can't be picked.
struct EpisodeListOverlay: View {
    let list: PlayerEpisodeListViewModel
    var onSelect: (MediaItem) -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var isLandscape: Bool { verticalSizeClass == .compact }
    /// The chapter picker's caps, plus room for the season tabs.
    private var maxHeight: CGFloat { (isLandscape ? 180 : 320) + (hasSeasonTabs ? seasonTabsHeight : 0) }

    private static let thumbnailWidth: CGFloat = 80
    /// Two text lines beside an 80×45 thumbnail; with the overview (portrait
    /// only, where the panel is tall enough), two more.
    @ScaledMetric(relativeTo: .subheadline) private var compactRowHeight: CGFloat = 65
    @ScaledMetric(relativeTo: .subheadline) private var rowHeightWithOverview: CGFloat = 100
    @ScaledMetric(relativeTo: .subheadline) private var seasonTabsHeight: CGFloat = 52
    /// "Couldn't Load Episodes" over a 44pt Retry, with the padding round them.
    @ScaledMetric(relativeTo: .subheadline) private var failedHeight: CGFloat = 110

    private var hasSeasonTabs: Bool { list.sections.count > 1 }
    private var showsOverview: Bool { !isLandscape }

    private var estimatedHeight: CGFloat {
        if list.state == .failed { return failedHeight + (hasSeasonTabs ? seasonTabsHeight : 0) }
        let rows = CGFloat(max(list.selectedEpisodes.count, 1))
        let rowHeight = showsOverview ? rowHeightWithOverview : compactRowHeight
        return rowHeight * rows + (hasSeasonTabs ? seasonTabsHeight : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            if hasSeasonTabs { seasonTabs }
            switch list.state {
            case .loaded:
                episodeRows
            case .failed:
                failed
            case .idle, .loading:
                loading
            }
        }
        .frame(idealWidth: ChapterPickerOverlay.idealWidth, maxWidth: ChapterPickerOverlay.maxWidth)
        .frame(height: min(estimatedHeight, maxHeight), alignment: .top)
        .clipped()
        .foregroundStyle(.white)
        .background(Color(white: 0.1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(A11yID.Player.episodeList)
        .onDisappear { list.selectCurrentSeason() }
    }

    // MARK: Season tabs

    private var seasonTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(list.sections.enumerated()), id: \.element.id) { index, section in
                        let isSelected = index == list.selectedSeasonIndex
                        Button {
                            withAnimation(ChapterPickerOverlay.animation) { list.selectSeason(at: index) }
                        } label: {
                            Text(section.title)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .foregroundStyle(isSelected ? Color.black : .white)
                                .background(isSelected ? Color.white : Color.white.opacity(0.15), in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier(A11yID.Player.episodeSeasonTab(index))
                        .id(index)
                    }
                }
                .padding(.horizontal, 12)
            }
            .onAppear { proxy.scrollTo(list.selectedSeasonIndex, anchor: .center) }
        }
        .frame(height: seasonTabsHeight)
        .overlay(alignment: .bottom) { divider }
    }

    // MARK: Episodes

    private var episodeRows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(list.selectedEpisodes.enumerated()), id: \.element.id) { index, episode in
                        if index > 0 { divider }
                        row(for: episode)
                            .id(episode.id)
                    }
                }
            }
            // Opens on the playing episode; a season tab chosen since starts
            // at its top.
            .onAppear { proxy.scrollTo(list.currentEpisodeID, anchor: .center) }
            .onChange(of: list.selectedSeasonIndex) { _, _ in
                if let first = list.selectedEpisodes.first { proxy.scrollTo(first.id, anchor: .top) }
            }
        }
    }

    private func row(for episode: MediaItem) -> some View {
        let isCurrent = episode.id == list.currentEpisodeID
        return Button {
            // Not `.disabled`, which greys the row out: the playing one stays
            // readable and selected, and a tap on it does nothing.
            guard !isCurrent else { return }
            onSelect(episode)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                thumbnail(for: episode)
                    .frame(width: Self.thumbnailWidth, height: Self.thumbnailWidth * 9 / 16)
                    .watchStatusOverlay(for: episode)
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                VStack(alignment: .leading, spacing: 2) {
                    Text(episode.numberedEpisodeName)
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    Text(isCurrent ? String(localized: "Playing") : (episode.durationText ?? ""))
                        .font(.footnote)
                        .foregroundStyle(isCurrent ? Color.dionysusRoseGold : .white.opacity(0.6))
                    if showsOverview, let overview = episode.overview {
                        Text(overview)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(isCurrent ? Color.white.opacity(0.12) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(episode.numberedEpisodeNameAccessibilityText)
        .accessibilityValue(accessibilityValue(for: episode, isCurrent: isCurrent))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(A11yID.Player.episodeRow(episode.id))
    }

    private func accessibilityValue(for episode: MediaItem, isCurrent: Bool) -> String {
        if isCurrent { return String(localized: "Playing") }
        if episode.isPlayed { return String(localized: "Watched") }
        return episode.durationAccessibilityText ?? ""
    }

    /// A download's own artwork offline (`localThumbnailURLs`), else the
    /// server's, as `ChapterPickerOverlay.thumbnail(for:)` splits them.
    @ViewBuilder
    private func thumbnail(for episode: MediaItem) -> some View {
        if let url = list.localThumbnailURLs[episode.id] {
            LocalFileImage(
                url: url,
                targetSize: CGSize(width: Self.thumbnailWidth, height: Self.thumbnailWidth * 9 / 16),
                placeholderSystemImage: BaseItemKind.episode.placeholderSystemImage,
                glyphSize: 16
            )
        } else {
            AsyncRemoteImage(
                url: list.isFromDownloads ? nil : episode.imageURL(type: "Primary", maxWidth: 200),
                placeholderSystemImage: BaseItemKind.episode.placeholderSystemImage, glyphSize: 16
            )
        }
    }

    // MARK: States

    /// One placeholder row: the panel is a row tall until the list loads.
    private var loading: some View {
        HStack(spacing: 12) {
            AsyncRemoteImage(url: nil, placeholderSystemImage: BaseItemKind.episode.placeholderSystemImage, glyphSize: 16)
                .frame(width: Self.thumbnailWidth, height: Self.thumbnailWidth * 9 / 16)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .accessibilityHidden(true)
    }

    private var failed: some View {
        VStack(spacing: 8) {
            Text("Couldn't Load Episodes")
                .font(.subheadline)
            Button("Retry") {
                Task { await list.load() }
            }
            .font(.subheadline.bold())
            .frame(minHeight: 44)
            .accessibilityIdentifier(A11yID.Player.episodesRetry)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var divider: some View {
        Divider().overlay(Color.white.opacity(0.15))
    }
}
