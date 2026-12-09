import SwiftUI

/// The detail page's trailers (#34), below the tabs: one compact card, a 16:9
/// still beside the trailer's name, or on a show a rail of them, the show's
/// first, then the season's (Benjamin, 2026-12-04). Benjamin chose a card
/// over a button in the play row, which Resume, Restart and Download already
/// crowd.
///
/// A trailer file plays in the app's player; a YouTube trailer opens in
/// YouTube after saying so, since the app never plays YouTube itself (the
/// spec's "Decisions"). A YouTube trailer's still is YouTube's own
/// (`TrailerChoice.youTubeThumbnailURL`); a file's is its owner's art.
struct TrailerSection: View {
    let choices: [TrailerChoice]
    let viewModel: AssetDetailViewModel
    let play: (PlaybackRequest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(choices.count > 1 ? "Trailers" : "Trailer")
                .font(.title3.bold())
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            if choices.count == 1, let only = choices.first {
                TrailerCard(choice: only, inRail: false, viewModel: viewModel, play: play)
            } else {
                // Each card a little narrower than the column, so the next
                // one shows at the edge and says the row scrolls.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(choices, id: \.owner.id) { choice in
                            TrailerCard(choice: choice, inRail: true, viewModel: viewModel, play: play)
                                .containerRelativeFrame(.horizontal) { width, _ in width * 0.85 }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

/// One trailer's card in `TrailerSection`.
private struct TrailerCard: View {
    let choice: TrailerChoice
    /// One of several: the card leads with whose trailer it is.
    let inRail: Bool
    let viewModel: AssetDetailViewModel
    let play: (PlaybackRequest) -> Void

    @State private var isFetching = false
    @State private var confirmsYouTube = false
    @State private var fileFailed = false

    var body: some View {
        Button(action: press) {
            HStack(spacing: 14) {
                AsyncRemoteImage(url: imageURL, placeholderSystemImage: "film")
                    .frame(width: 160, height: 90)
                    .overlay {
                        Image(systemName: "play.fill")
                            .font(.body)
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: .circle)
                            .accessibilityHidden(true)
                    }
                    .clipShape(.artworkCard)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if inRail, let linkName = choice.linkName {
                        Text(verbatim: linkName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if case .youTube = choice {
                        Label {
                            Text(verbatim: "YouTube")
                        } icon: {
                            Image(systemName: "arrow.up.forward.app").accessibilityHidden(true)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isFetching)
        .accessibilityIdentifier(A11yID.AssetDetail.trailerButton(choice.owner.id))
        .labelTintedPopups { host in
            host.alert("Watch Trailer", isPresented: $confirmsYouTube) {
                Button("Open YouTube") {
                    if case .youTube(let videoID, _) = choice {
                        TrailerLauncher.open(TrailerChoice.youTubeWebURL(videoID: videoID))
                    }
                }
                .accessibilityIdentifier(A11yID.AssetDetail.trailerOpenYouTubeButton)
                Button("Cancel", role: .cancel) {}
                    .accessibilityIdentifier(A11yID.AssetDetail.trailerCancelButton)
            } message: {
                Text("This trailer opens in YouTube.")
            }
            .alert("Couldn't Play Trailer", isPresented: $fileFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The trailer couldn't be loaded from the server.")
            }
        }
    }

    /// Alone, the link's own name ("Official Trailer") when the server has
    /// one, else the title it belongs to. In a rail, whose it is (the show,
    /// "Season 1", "S3:E4 · Tumbleton"), as the Apple TV's menu names it,
    /// so two links both named "Trailer" can't read the same; the link's
    /// name follows on the next line.
    private var name: String {
        inRail ? AssetActionTargets.rowLabel(for: choice.owner) : (choice.linkName ?? choice.owner.name)
    }

    private var imageURL: URL? {
        switch choice {
        case .youTube(let videoID, _): TrailerChoice.youTubeThumbnailURL(videoID: videoID)
        case .serverFile(let owner): owner.thumbImageURL ?? owner.backdropImageURL
        }
    }

    private func press() {
        switch choice {
        case .youTube:
            confirmsYouTube = true
        case .serverFile(let owner):
            isFetching = true
            Task {
                defer { isFetching = false }
                if let request = try? await viewModel.trailerFileRequest(for: owner) {
                    play(request)
                } else {
                    fileFailed = true
                }
            }
        }
    }
}
