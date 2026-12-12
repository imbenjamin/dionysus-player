import SwiftUI

/// A cast or crew member's page on the Apple TV (#18): portrait, name, life
/// line and bio, then their Movies and Shows. The text block is one
/// focusable button, since focus is VoiceOver's only way to text on tvOS and
/// most people have no bio; with one, Select opens all of it, under the life
/// line. Focus starts there, always. Left to the portrait, whose Select shows
/// it full screen, as on iOS.
struct TVPersonPage: View {
    let viewModel: PersonViewModel
    @Binding var rememberedFocus: String?
    /// Pops this page: the way out of one whose person is gone.
    let onBack: () -> Void
    @Environment(\.tvOpenRoute) private var open
    @Environment(\.tvPageIsOnShow) private var isOnShow
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focus: String?
    @State private var showsBio = false
    @State private var showsPortrait = false
    /// Bumped by Menu once scrolled: the page goes back to its top.
    @State private var topRequest = 0
    @State private var isScrolled = false

    private static let header = "header"
    private static let portrait = "portrait"

    var body: some View {
        TVPageScaffold(background: { EmptyView() }) {
            content
        }
        .task { await viewModel.loadIfNeeded() }
        // Back on show, a title's page above may have changed what's watched.
        .onChange(of: isOnShow) { _, onShow in
            if onShow, viewModel.loadState == .loaded { Task { await viewModel.refresh() } }
        }
        // And on the app's return from the background (#528).
        .onChange(of: ForegroundRefreshBroadcaster.shared.token) {
            if isOnShow, viewModel.loadState == .loaded { Task { await viewModel.refresh() } }
        }
        .fullScreenCover(isPresented: $showsBio) {
            TVTextPageView(title: Text(verbatim: viewModel.name), paragraphs: bioParagraphs)
        }
        .fullScreenCover(isPresented: $showsPortrait) {
            TVPersonPortraitPage(name: viewModel.name, url: viewModel.fullPortraitURL, preview: viewModel.portraitURL)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.loadState {
        case .failed(let message):
            TVPageMessage(
                title: String(localized: "Couldn't Load This Person"), message: message,
                actionTitle: "Try Again", actionIdentifier: A11yID.TV.Person.retry
            ) { Task { await viewModel.load() } }
        case .notFound:
            // No Try Again: asking again gets the same 404.
            TVPageMessage(
                title: String(localized: "This Person Can't Be Found"),
                message: String(localized: "They may have been removed from the server."),
                actionTitle: "Go Back", actionIdentifier: A11yID.TV.Person.back, action: onBack
            )
        default:
            page
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                header
                credits
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 60)
            .padding(.bottom, 160)
        }
        .tvScrollsToTop(on: topRequest, isScrolled: $isScrolled)
        .scrollClipDisabled()
        .tvClaimsFocus($focus, ids: focusIDs, remembered: $rememberedFocus)
        .tvMenuReturnsToLanding($focus, landing: Self.header, isAway: focus != nil && focus != Self.header && focus != Self.portrait) { topRequest += 1 }
    }

    /// The full bio, led by the life line in the header's secondary style.
    private var bioParagraphs: [AttributedString] {
        let bio = TVTextPageView.paragraphs(of: viewModel.bio ?? "", markdown: false)
        guard let lifeLine = viewModel.lifeLine else { return bio }
        var line = AttributedString(lifeLine)
        line.font = .callout
        line.foregroundColor = .secondary
        return [line] + bio
    }

    private var focusIDs: [String] {
        // The header first: it's where the page lands.
        [Self.header] + (viewModel.portraitURL == nil ? [] : [Self.portrait]) + viewModel.movies.map { "movie.\($0.id)" } + viewModel.shows.map { "show.\($0.id)" }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 60) {
            if viewModel.portraitURL != nil {
                Button { showsPortrait = true } label: { portraitImage }
                    .buttonStyle(TVPersonPortraitStyle())
                    .focused($focus, equals: Self.portrait)
                    .accessibilityLabel(Text(verbatim: String(localized: "Photo of \(viewModel.name)")))
                    .accessibilityIdentifier(A11yID.TV.Person.portrait)
            } else {
                portraitImage.accessibilityHidden(true)
            }
            Button { if viewModel.bio != nil { showsBio = true } } label: {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: viewModel.name).font(.title.bold())
                    if let lifeLine = viewModel.lifeLine {
                        Text(verbatim: lifeLine).font(.callout).foregroundStyle(.secondary)
                    }
                    if let bio = viewModel.bio {
                        Text(verbatim: bio)
                            .lineLimit(5)
                            .foregroundStyle(.white.opacity(TVContrast.opacity(0.82, increased: contrast == .increased)))
                    }
                }
                .frame(maxWidth: 1100, alignment: .leading)
                .multilineTextAlignment(.leading)
                .padding(30)
            }
            .buttonStyle(TVPersonHeaderStyle())
            .focused($focus, equals: Self.header)
            .accessibilityLabel(Text(verbatim: viewModel.name))
            .accessibilityValue(Text(verbatim: [viewModel.lifeLine, viewModel.bio].compactMap { $0 }.joined(separator: ". ")))
            .accessibilityHint(viewModel.bio == nil ? Text(verbatim: "") : Text("Shows the whole biography"))
            .accessibilityIdentifier(A11yID.TV.Person.header)
        }
        .padding(.trailing, 80)
    }

    private var portraitImage: some View {
        AsyncRemoteImage(url: viewModel.portraitURL, placeholderSystemImage: "person.fill")
            .frame(width: 300, height: 300)
            .clipShape(Circle())
    }

    @ViewBuilder
    private var credits: some View {
        if viewModel.loadState == .loaded, viewModel.movies.isEmpty, viewModel.shows.isEmpty {
            // Plain text: the header keeps focus, so Menu always has somewhere to go.
            Text(verbatim: String(localized: "Nothing with \(viewModel.name) in your library."))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(A11yID.TV.Person.empty)
        } else if viewModel.loadState == .loaded {
            rail(String(localized: "Movies"), viewModel.movies, prefix: "movie",
                 ids: (A11yID.TV.Person.moviesHeading, A11yID.TV.Person.moviesGroup, A11yID.TV.Person.moviesRow))
            rail(String(localized: "Shows"), viewModel.shows, prefix: "show",
                 ids: (A11yID.TV.Person.showsHeading, A11yID.TV.Person.showsGroup, A11yID.TV.Person.showsRow))
        } else {
            ProgressView().accessibilityLabel(Text("Loading"))
        }
    }

    @ViewBuilder
    private func rail(_ title: String, _ credits: [PersonCredit], prefix: String, ids: (heading: String, group: String, row: String)) -> some View {
        if !credits.isEmpty {
            TVRail(title: title, titleIdentifier: ids.heading, groupIdentifier: ids.group, rowIdentifier: ids.row) {
                let shape = TVTileShape(items: credits.map(\.item))
                ForEach(credits) { credit in
                    TVShapedTile(item: credit.item, shape: shape, subtitleOverride: credit.caption, identifier: A11yID.TV.Person.tile(credit.id)) {
                        open(.assetDetail(itemID: credit.item.id, preloadedItem: credit.item))
                    }
                    .focused($focus, equals: "\(prefix).\(credit.id)")
                }
            }
        }
    }
}

/// The person page's text block: a soft panel and a small lift on focus.
/// Not the system's platter, which turns white and drowned the bio's white
/// text.
private struct TVPersonHeaderStyle: ButtonStyle {
    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.white.opacity(isFocused ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 24))
            .scaleEffect(isFocused ? 1.02 : 1)
            .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 20, y: 10)
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

/// The portrait's lift on focus: larger, with a ring and a shadow.
private struct TVPersonPortraitStyle: ButtonStyle {
    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay { Circle().strokeBorder(.white.opacity(isFocused ? 0.9 : 0), lineWidth: 6) }
            .scaleEffect(isFocused ? 1.08 : 1)
            .shadow(color: .black.opacity(isFocused ? 0.5 : 0), radius: 24, y: 12)
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

/// A person's photo full screen, at up to 2000px, over the page's own copy
/// while it loads. The photo takes focus, so Menu and VoiceOver reach it;
/// Menu closes it.
private struct TVPersonPortraitPage: View {
    let name: String
    let url: URL?
    let preview: URL?

    var body: some View {
        ZStack {
            AsyncRemoteImage(url: preview, contentMode: .fit, placeholderSystemImage: "person.fill")
            AsyncRemoteImage(url: url, contentMode: .fit, showsPlaceholder: false)
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .focusable()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String(localized: "Photo of \(name)")))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier(A11yID.TV.Person.fullPortrait)
    }
}
