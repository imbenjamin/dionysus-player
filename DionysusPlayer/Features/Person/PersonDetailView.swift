import SwiftUI

/// A cast or crew member's page (#18): who they are first (portrait, name,
/// born/died/place, bio), then the titles on the server that credit them, as
/// Movies and Shows rails whose tiles say what they did on each.
struct PersonDetailView: View {
    @State private var viewModel: PersonViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// The big name's middle, in the scrolled content's coordinates: past it
    /// the name is more hidden than shown. Its bottom never passed on a short
    /// page, which can't scroll that far.
    @State private var nameMiddle: CGFloat = .infinity
    /// Once the big name has scrolled under the bar, the bar names the page.
    @State private var showsBarTitle = false

    init(personID: String, preloaded: CastMember?, client: JellyfinAPIClient, userID: String) {
        _viewModel = State(initialValue: PersonViewModel(client: client, userID: userID, personID: personID, preloaded: preloaded))
    }

    var body: some View {
        content
            // Also the next page's back button label.
            .navigationTitle(viewModel.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The item stays put and only its content changes: swapping bar
                // items on iOS 26 can blank the toolbar group. Never empty, or
                // the bar falls back to drawing `navigationTitle`.
                ToolbarItem(placement: .principal) {
                    if showsBarTitle {
                        Text(viewModel.name)
                            .font(.headline)
                            .accessibilityIdentifier(A11yID.Person.barTitle)
                    } else {
                        Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                    }
                }
            }
            .task { await viewModel.loadIfNeeded() }
            // Back from the background (#528): the tiles' watched state and progress.
            .onChange(of: ForegroundRefreshBroadcaster.shared.token) {
                Task { await viewModel.refresh() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.loadState {
        case .notFound:
            ContentUnavailableView {
                Label("This Person Can't Be Found", systemImage: "person.crop.circle.badge.questionmark")
            } description: {
                Text("They may have been removed from the server.")
            }
            .accessibilityIdentifier(A11yID.Person.notFound)
        case .failed(let message):
            ErrorStateView(message: message) { Task { await viewModel.load() } }
        case .idle, .loading, .loaded:
            page
        }
    }

    @ViewBuilder
    private var page: some View {
        let scroll = ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PersonHeader(viewModel: viewModel, isRegular: horizontalSizeClass == .regular) { nameMiddle = $0 }
                    .padding(.horizontal)
                credits
            }
            .padding(.vertical)
            .coordinateSpace(.named(Self.contentSpace))
        }
        // The distance scrolled from the top, against the name's middle.
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top >= nameMiddle } action: {
            showsBarTitle = $1
        }
        // Held wide on an iPhone Duo, the portrait fills the leading page as a
        // title's poster does. Without one there's nothing to fill it with.
        if viewModel.portraitURL != nil {
            scroll.detailBookSpread(
                posterURL: viewModel.portraitURL, backdropURL: nil, logoURL: nil, title: viewModel.name, kind: .person
            )
        } else {
            scroll
        }
    }

    @ViewBuilder
    private var credits: some View {
        switch viewModel.loadState {
        case .loaded where viewModel.movies.isEmpty && viewModel.shows.isEmpty:
            Text("Nothing with \(viewModel.name) in your library.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .accessibilityIdentifier(A11yID.Person.empty)
        case .loaded:
            rail(String(localized: "Movies"), viewModel.movies, identifier: A11yID.Person.moviesRail)
            rail(String(localized: "Shows"), viewModel.shows, identifier: A11yID.Person.showsRail)
        default:
            ProgressView()
                .tint(.dionysusPrimary)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier(A11yID.State.loading)
        }
    }

    @ViewBuilder
    private func rail(_ title: String, _ credits: [PersonCredit], identifier: String) -> some View {
        if !credits.isEmpty {
            MediaRailView(
                rail: MediaCollectionRail(title: title, items: credits.map(\.item)),
                subtitleOverrides: Dictionary(uniqueKeysWithValues: credits.compactMap { credit in
                    credit.caption.map { (credit.id, $0) }
                })
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
        }
    }
}

extension PersonDetailView {
    static let contentSpace = "person.content"
}

/// Portrait, name, life line and bio: a centred column on a phone, side by
/// side on a regular-width screen. In a Duo book spread the portrait is on
/// the leading page already, so it's left out here.
private struct PersonHeader: View {
    let viewModel: PersonViewModel
    let isRegular: Bool
    /// The name's middle in `PersonDetailView.contentSpace`.
    let onNameMiddle: (CGFloat) -> Void
    @Environment(\.isDetailBookSpread) private var isBookSpread
    @State private var showsFullPortrait = false
    @Namespace private var zoom

    var body: some View {
        layout.fullScreenCover(isPresented: $showsFullPortrait) {
            PersonPortraitViewer(viewModel: viewModel)
                .navigationTransition(.zoom(sourceID: "portrait", in: zoom))
        }
    }

    @ViewBuilder private var layout: some View {
        if isRegular {
            HStack(alignment: .top, spacing: 24) {
                if !isBookSpread { portrait }
                text(alignment: .leading)
            }
            .frame(maxWidth: 720, alignment: .leading)
        } else {
            VStack(spacing: 12) {
                if !isBookSpread { portrait }
                text(alignment: .center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Tapped, the picture fills the screen (Benjamin, 2026-12-11); with no
    /// picture there's nothing to show, so it's decoration.
    @ViewBuilder private var portrait: some View {
        let image = AsyncRemoteImage(url: viewModel.portraitURL, placeholderSystemImage: "person.fill", glyphSize: 44)
            .frame(width: 160, height: 160)
            .clipShape(Circle())
        if viewModel.portraitURL != nil {
            Button { showsFullPortrait = true } label: { image }
                .buttonStyle(.plain)
                .contentShape(Circle())
                .matchedTransitionSource(id: "portrait", in: zoom)
                .accessibilityLabel(String(localized: "Photo of \(viewModel.name)"))
                .accessibilityIdentifier(A11yID.Person.portrait)
        } else {
            image.accessibilityHidden(true)
        }
    }

    private func text(alignment: HorizontalAlignment) -> some View {
        let textAlignment: TextAlignment = alignment == .center ? .center : .leading
        return VStack(alignment: alignment, spacing: 8) {
            Text(viewModel.name)
                .font(.largeTitle.bold())
                .multilineTextAlignment(textAlignment)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(A11yID.Person.name)
                .onGeometryChange(for: CGFloat.self) {
                    $0.frame(in: .named(PersonDetailView.contentSpace)).midY.rounded()
                } action: { onNameMiddle($0) }
            if let lifeLine = viewModel.lifeLine {
                Text(lifeLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(textAlignment)
                    .accessibilityIdentifier(A11yID.Person.lifeLine)
            }
            if let bio = viewModel.bio {
                PersonBio(bio: bio, alignment: alignment)
            }
            if !viewModel.links.isEmpty {
                // Opens Safari: the page is the site's, not the app's.
                HStack(spacing: 8) {
                    ForEach(viewModel.links) { link in
                        Link(destination: link.url) {
                            Label(link.name, systemImage: "arrow.up.right")
                        }
                        .accessibilityIdentifier(A11yID.Person.link(link.name))
                    }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
    }
}

/// The bio at four lines, with More when it runs longer (and Less after).
/// VoiceOver reads all of it either way.
private struct PersonBio: View {
    let bio: String
    let alignment: HorizontalAlignment
    @State private var isExpanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shortHeight: CGFloat = 0

    private static let collapsedLines = 4
    private var isTruncated: Bool { fullHeight > shortHeight + 1 }

    var body: some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(bio)
                .font(.body)
                .lineLimit(isExpanded ? nil : Self.collapsedLines)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !isExpanded { shortHeight = $0 } }
                // The whole text, laid out unseen at the same width, says whether four lines cut it.
                .background(alignment: .top) {
                    Text(bio)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
                .accessibilityLabel(bio)
                .accessibilityIdentifier(A11yID.Person.bio)
            if isTruncated {
                Button(isExpanded ? "Less" : "More") { isExpanded.toggle() }
                    .font(.body.weight(.semibold))
                    .tint(.dionysusPrimary)
                    .accessibilityIdentifier(A11yID.Person.bioToggle)
            }
        }
    }
}

/// The portrait full-screen: the header's copy at once (it's cached), the
/// big one over it as it arrives. A tap anywhere, or Close, dismisses.
private struct PersonPortraitViewer: View {
    let viewModel: PersonViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ZStack {
                AsyncRemoteImage(url: viewModel.portraitURL, contentMode: .fit, placeholderSystemImage: "person.fill", glyphSize: 64)
                AsyncRemoteImage(url: viewModel.fullPortraitURL, contentMode: .fit, showsPlaceholder: false)
            }
            .padding()
            .accessibilityElement()
            .accessibilityLabel(String(localized: "Photo of \(viewModel.name)"))
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier(A11yID.Person.fullPortrait)
        }
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .tint(.white)
                .controlSize(.large)
                .padding()
                .accessibilityIdentifier(A11yID.Person.fullPortraitClose)
        }
        .preferredColorScheme(.dark)
    }
}
