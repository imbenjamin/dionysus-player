import SwiftUI

/// A detail page inside the shell, with the rail beside it: chooses the page
/// for the item's kind and owns loading and failure. Its data is the shared
/// `AssetDetailViewModel`, which the shell keeps for as long as the page is
/// on the path.
struct TVDetailPage: View {
    let viewModel: AssetDetailViewModel
    let client: JellyfinAPIClient
    let userID: String
    @Binding var rememberedFocus: String?
    /// A `dionysus://item` link's season and section (#406), until applied.
    @Binding var linkedOptions: TVLinkedItemOptions?
    /// Pops this page: the way out of one whose item is gone from the server.
    let onBack: () -> Void
    @Environment(\.tvPageIsOnShow) private var isOnShow
    @State private var isBelowHeader = false
    /// Set by a show's page, whose imagery follows the episode or season it
    /// is on; `nil` on every other page, which draws its own item's.
    @State private var backdropItem: MediaItem?
    /// Nothing on a collection's or playlist's page takes a link's focus.
    @FocusState private var noFocus: String?

    /// A collection's or playlist's page has neither seasons nor the
    /// sections a link can name (#406).
    private static func sectionsNotHere(_ options: DeepLink.ItemOptions) -> (focus: String?, notices: [String]) {
        (nil, [options.season.map { DeepLink.ItemOptions.missingSeasonNotice($0, isShow: false) }, options.section?.tvMissingNotice]
            .compactMap { $0 })
    }

    var body: some View {
        TVPageScaffold(background: { background }) {
            content
        }
        .task { await viewModel.loadIfNeeded() }
        // Back on show: a page above may have changed what this one shows
        // (a watched state, a resume point).
        .onChange(of: isOnShow) { _, onShow in
            if onShow, viewModel.loadState == .loaded { Task { await viewModel.refreshItem() } }
        }
        // And on the app's return from the background (#528).
        .onChange(of: ForegroundRefreshBroadcaster.shared.token) {
            if isOnShow, viewModel.loadState == .loaded { Task { await viewModel.refreshItem(pollSchedule: [0]) } }
        }
    }

    @ViewBuilder
    private var background: some View {
        // An item with no backdrop has no background of its own: the shell's
        // glow shows, and the page puts its poster beside the title.
        if let item = backdropItem ?? viewModel.item, item.backdropImageURL != nil { TVDetailBackdrop(item: item, isBlurred: isBelowHeader) }
    }

    /// A failed or not-found load wins over a preloaded item: the tile's own
    /// copy is too thin to stand in for the page.
    @ViewBuilder
    private var content: some View {
        if case .failed(let message) = viewModel.loadState {
            TVPageMessage(
                title: String(localized: "Couldn't Load This Title"), message: message,
                actionTitle: "Try Again", actionIdentifier: A11yID.TV.Detail.retry
            ) { Task { await viewModel.load() } }
        } else if viewModel.loadState == .notFound {
            // No Try Again: asking again gets the same 404. The page needs a
            // button all the same, or focus would have nowhere to go.
            TVPageMessage(
                title: String(localized: "This Title Can't Be Found"),
                message: String(localized: "It may have been removed from the server."),
                actionTitle: "Go Back", actionIdentifier: A11yID.TV.Detail.back, action: onBack
            )
        } else if let item = viewModel.item {
            switch item.kind {
            case .series, .season, .episode:
                TVShowDetailView(viewModel: viewModel, loadedItem: item, client: client, userID: userID, rememberedFocus: $rememberedFocus, isBelowHeader: $isBelowHeader, backdropItem: $backdropItem, linkedOptions: $linkedOptions)
            case .boxSet:
                TVBoxSetDetailView(viewModel: viewModel, item: item, rememberedFocus: $rememberedFocus, isBelowHeader: $isBelowHeader)
                    .tvAppliesItemLink($linkedOptions, viewModel: viewModel, focus: $noFocus, apply: Self.sectionsNotHere)
            case .playlist:
                TVPlaylistDetailView(viewModel: viewModel, item: item, client: client, userID: userID, rememberedFocus: $rememberedFocus, isBelowHeader: $isBelowHeader)
                    .tvAppliesItemLink($linkedOptions, viewModel: viewModel, focus: $noFocus, apply: Self.sectionsNotHere)
            default:
                TVMovieDetailView(viewModel: viewModel, item: item, client: client, userID: userID, rememberedFocus: $rememberedFocus, isBelowHeader: $isBelowHeader, linkedOptions: $linkedOptions)
            }
        } else {
            TVDetailLoading().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
