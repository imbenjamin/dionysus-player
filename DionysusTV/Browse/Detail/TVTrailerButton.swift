import SwiftUI

/// The detail page's Trailer button on the Apple TV (#34), drawn as Restart
/// is. A trailer file plays in the app's player; a YouTube trailer opens in
/// the YouTube app after saying so, or, without it, asks the person to get
/// it from the App Store. Every question is a `TVConfirmation` cover, as
/// tvOS dialogs can't take identifiers or place focus.
///
/// **Several trailers make it a system `Menu`** (Benjamin, 2026-12-04), as
/// More Actions' Delete names each target: the show's, the season's, then an
/// episode's, each row named as Delete's are (`AssetActionTargets.rowLabel`).
/// One trailer stays a plain button.
struct TVTrailerButton: View {
    /// Broadest first (`AssetDetailViewModel.trailerChoices`); never empty.
    let choices: [TrailerChoice]
    let viewModel: AssetDetailViewModel
    let focus: FocusState<String?>.Binding
    let play: (PlaybackRequest) -> Void

    @Environment(\.tvPageClaimingFocus) private var holdRail
    @Environment(\.tvPageClaimedFocus) private var releaseRail
    @State private var cover: Cover?
    @State private var isFetching = false

    private enum Cover: Identifiable {
        case watchOnYouTube(videoID: String), getYouTube, fileFailed
        var id: String {
            switch self {
            case .watchOnYouTube(let videoID): "youTube.\(videoID)"
            case .getYouTube: "getYouTube"
            case .fileFailed: "fileFailed"
            }
        }
    }

    var body: some View {
        trigger
            .disabled(isFetching)
            .focused(focus, equals: TVDetailFocus.trailer)
            .accessibilityLabel(String(localized: "Trailer"))
            .accessibilityIdentifier(A11yID.TV.Detail.trailer)
            .fullScreenCover(item: $cover, onDismiss: returnFocus) { cover in
                switch cover {
                case .watchOnYouTube(let videoID):
                    TVConfirmation(
                        title: Text("Watch Trailer"),
                        message: Text("This trailer opens in YouTube."),
                        action: Text("Open YouTube"),
                        actionIdentifier: A11yID.TV.Detail.trailerOpenYouTube,
                        isDestructive: false
                    ) { TrailerLauncher.open(TrailerChoice.youTubeAppURL(videoID: videoID)) }
                case .getYouTube:
                    TVConfirmation(
                        title: Text("Get YouTube"),
                        message: Text("To watch this trailer, install the YouTube app from the App Store."),
                        action: TrailerLauncher.canOpenAppStore() ? Text("Open App Store") : nil,
                        actionIdentifier: A11yID.TV.Detail.trailerOpenAppStore,
                        isDestructive: false
                    ) { TrailerLauncher.open(TrailerLauncher.youTubeAppStoreURL) }
                case .fileFailed:
                    TVConfirmation(
                        title: Text("Couldn't Play Trailer"),
                        message: Text("The trailer couldn't be loaded from the server."),
                        action: nil,
                        actionIdentifier: "",
                        isDestructive: false
                    ) {}
                }
            }
            .onChange(of: cover == nil) { _, closed in
                if closed { holdRail() }
            }
    }

    @ViewBuilder
    private var trigger: some View {
        if choices.count == 1, let only = choices.first {
            Button { press(only) } label: { Image(systemName: "film") }
        } else {
            Menu {
                ForEach(choices, id: \.owner.id) { choice in
                    Button { press(choice) } label: {
                        if case .youTube = choice {
                            Label(AssetActionTargets.rowLabel(for: choice.owner), systemImage: "arrow.up.forward.app")
                        } else {
                            Label(AssetActionTargets.rowLabel(for: choice.owner), systemImage: "film")
                        }
                    }
                    .accessibilityIdentifier(A11yID.TV.Detail.trailerRow(choice.owner.id))
                }
            } label: {
                Image(systemName: "film")
            }
        }
    }

    private func press(_ choice: TrailerChoice) {
        switch choice {
        case .youTube(let videoID, _):
            cover = TrailerLauncher.canOpenYouTubeApp() ? .watchOnYouTube(videoID: videoID) : .getYouTube
        case .serverFile(let owner):
            isFetching = true
            Task {
                defer { isFetching = false }
                if let request = try? await viewModel.trailerFileRequest(for: owner) {
                    play(request)
                } else {
                    cover = .fileFailed
                }
            }
        }
    }

    /// Menu or an answer closes the cover onto Trailer, as More Actions does.
    private func returnFocus() {
        Task { @MainActor in
            for _ in 0..<20 {
                focus.wrappedValue = TVDetailFocus.trailer
                try? await Task.sleep(for: .milliseconds(50))
                if focus.wrappedValue == TVDetailFocus.trailer { break }
            }
            releaseRail()
        }
    }
}
