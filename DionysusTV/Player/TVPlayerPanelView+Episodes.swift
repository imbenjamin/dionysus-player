import SwiftUI

/// The panel's Episodes tab (#33): season tabs, when the show has more than
/// one, above a rail of the season on show's episodes. Rows are numbered as
/// the reducer numbers them (`TVPlayerInputModel.episodesUp` and friends):
/// the season tabs first, then the episodes. Tiles are Chapters' 320×180, so
/// both rows fit the panel's 330pt; the overview is on the Info tab.
extension TVPlayerPanelView {
    @ViewBuilder
    var episodesContent: some View {
        if let list = viewModel.episodeList {
            let seasonCount = list.sections.count > 1 ? list.sections.count : 0
            VStack(alignment: .leading, spacing: 20) {
                if seasonCount > 0 { episodeSeasonTabs(list) }
                switch list.state {
                case .loaded:
                    episodeRail(list, firstRow: seasonCount)
                case .failed:
                    episodesFailed(row: seasonCount)
                case .idle, .loading:
                    episodesLoading
                }
            }
            // Leaving the tab or the panel: it opens on the playing episode's
            // season next time, as the reducer's Down expects.
            .onDisappear { list.selectCurrentSeason() }
        }
    }

    private func episodeSeasonTabs(_ list: PlayerEpisodeListViewModel) -> some View {
        HStack(spacing: 12) {
            ForEach(Array(list.sections.enumerated()), id: \.element.id) { index, section in
                let isSelected = index == list.selectedSeasonIndex
                control(.panelRow(index), modelFocused: isFocused(index)) { focused in
                    Text(section.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(focused ? Color.black : Color.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(focused ? Color.white : Color.white.opacity(isSelected ? 0.2 : 0)))
                }
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier(A11yID.TV.Player.panelRow(TVPanelTab.episodes.id, index))
            }
        }
    }

    private func episodeRail(_ list: PlayerEpisodeListViewModel, firstRow: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(Array(list.selectedEpisodes.enumerated()), id: \.element.id) { offset, episode in
                        let row = firstRow + offset
                        control(.panelRow(row), modelFocused: isFocused(row)) { focused in
                            episodeTile(episode, isCurrent: episode.id == list.currentEpisodeID, focused: focused)
                        }
                        .accessibilityIdentifier(A11yID.TV.Player.panelRow(TVPanelTab.episodes.id, row))
                        .id(row)
                    }
                }
            }
            .scrollClipDisabled()
            .onChange(of: panel.focus, initial: true) { _, focus in
                if case .content(let index) = focus, index >= firstRow { withAnimation { proxy.scrollTo(index, anchor: .center) } }
            }
            // A season chosen by focus starts at its first episode.
            .onChange(of: list.selectedSeasonIndex) { _, _ in proxy.scrollTo(firstRow, anchor: .leading) }
        }
    }

    private func episodeTile(_ episode: MediaItem, isCurrent: Bool, focused: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AsyncRemoteImage(
                url: episode.imageURL(type: "Primary", maxWidth: 640),
                placeholderSystemImage: BaseItemKind.episode.placeholderSystemImage
            )
            .frame(width: 320, height: 180)
            .overlay { TVTileBadges(badges: WatchBadges(item: episode)) }
            .overlay { if isCurrent { Color.black.opacity(0.25) } }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white, lineWidth: focused ? 4 : 0))
            .scaleEffect(focused ? 1.06 : 1)
            .animation(.easeOut(duration: 0.15), value: focused)
            Text(episode.numberedEpisodeName).font(.subheadline.weight(.semibold)).lineLimit(1)
            HStack(spacing: 12) {
                if isCurrent {
                    Text("Playing")
                        .font(.caption2.bold())
                        .foregroundStyle(Color(red: 0.08, green: 0.03, blue: 0.06))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Color.dionysusRoseGold, in: Capsule())
                }
                if let duration = episode.durationText {
                    Text(duration).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 320, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(episode.numberedEpisodeNameAccessibilityText)
        .accessibilityValue(
            isCurrent ? String(localized: "Playing")
                : episode.isPlayed ? String(localized: "Watched") : (episode.durationAccessibilityText ?? "")
        )
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }

    private func episodesFailed(row: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Couldn't Load Episodes").font(.headline)
            control(.panelRow(row), modelFocused: isFocused(row)) { focused in
                Label("Retry", systemImage: "arrow.clockwise")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(focused ? Color.black : Color.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(focused ? Color.white : Color.white.opacity(0.18)))
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(A11yID.TV.Player.panelRow(TVPanelTab.episodes.id, row))
        }
    }

    private var episodesLoading: some View {
        HStack(spacing: 40) {
            ForEach(0..<4, id: \.self) { _ in
                AsyncRemoteImage(url: nil, placeholderSystemImage: BaseItemKind.episode.placeholderSystemImage)
                    .frame(width: 320, height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
            }
        }
        .accessibilityHidden(true)
    }
}
