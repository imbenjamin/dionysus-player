import SwiftUI
import UIKit

/// Which tab is showing. Tracked explicitly (rather than leaving `TabView`
/// to manage selection internally, unobserved) purely so `selectedTabBinding`
/// below can tell a re-tap of the already-selected Search tab apart from
/// switching into Search from elsewhere — see its doc comment.
private enum MainTab: Hashable {
    case home
    case search
    case downloads
    case profile
}

/// The signed-in app's root: bottom tab bar for Home, Search, and Profile,
/// each with its own navigation stack.
struct MainTabView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.pendingDeepLink) private var pendingLink
    @Environment(\.deepLinkApplied) private var deepLinkApplied
    /// The query the last `dionysus://search` link asked for (#406).
    @State private var linkedSearch: LinkedSearchQuery?
    /// The Profile page the last `dionysus://profile` link asked for (#406).
    @State private var linkedProfilePage: LinkedProfilePage?
    @State private var profileTabIcon: UIImage?
    /// Bound (rather than the plain declarative `NavigationLink(value:)` the
    /// other two tabs use) so `SearchView` can push a result from inside a
    /// `Button` action — the same closure that records it to search
    /// history, guaranteeing both happen together. A `NavigationLink` +
    /// `.simultaneousGesture` combo was tried first and is a known-flaky
    /// pattern for a `List` row (the row's own tap handling can swallow the
    /// simultaneous gesture), which is exactly what caused history to never
    /// actually record.
    @State private var searchPath: [AppRoute] = []
    /// Bound (unlike before) so `HomeView` can observe it to detect the
    /// user popping back to Home's own root — see `HomeView`'s `path`
    /// property and its `.onChange` for why that triggers a soft refresh.
    @State private var homePath: [AppRoute] = []
    @State private var selectedTab: MainTab = .home
    /// Bumped whenever the user re-taps the Search tab while already on
    /// it — `SearchView` observes this (as a plain `let`, not a binding;
    /// it only ever needs to react, never write it) to clear its query and
    /// pop back to its landing page. Re-tapping while on a *different* tab
    /// doesn't touch this, so switching back into Search from elsewhere
    /// leaves it exactly as it was.
    @State private var searchResetToken = 0

    /// A hand-rolled `Binding` rather than `$selectedTab` directly: a plain
    /// `@State`-derived binding short-circuits when `TabView` "sets" it to
    /// the value it already holds (which is exactly what happens on a
    /// reselect tap — the tab doesn't change), so `.onChange(of:
    /// selectedTab)` alone could never distinguish a reselect from nothing
    /// happening at all. A hand-rolled `Binding`'s `set` closure has no
    /// such short-circuit — `TabView` calls it on *every* tap regardless of
    /// whether the value differs, which is what makes catching a same-tab
    /// reselect possible here.
    private var selectedTabBinding: Binding<MainTab> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                if newValue == .search, selectedTab == .search {
                    searchResetToken += 1
                }
                selectedTab = newValue
            }
        )
    }

    var body: some View {
        TabView(selection: selectedTabBinding) {
            NavigationStack(path: $homePath) {
                // `isActiveTab` lets `HeroRailView`'s auto-advance timer
                // stop doing real work while another tab is showing,
                // instead of ticking once a second for the app's entire
                // lifetime regardless — see `HomeView.isActiveTab`'s doc
                // comment. `path` is bound (rather than left implicit, as
                // this used to be) so `HomeView` can observe pops back to
                // its own root — see `HomeView.path`'s doc comment.
                HomeView(isActiveTab: selectedTab == .home, path: $homePath)
                    .navigationDestination(for: AppRoute.self, destination: AppRouteDestinationView.init)
            }
            // Only the stack's owner can unwind it — see
            // `EnvironmentValues.popNavigationToRoot`. Emptying `homePath`
            // also trips `HomeView`'s existing pop-to-root soft refresh, so
            // a screen removed by a deletion doesn't linger on Home either.
            .environment(\.popNavigationToRoot) { homePath.removeAll() }
            // See `stableContentTint()` — keeps this stack's own toolbars
            // off the tab bar's artwork-derived tint. Applied to the
            // stack, not its content: a navigation bar resolves its tint
            // above whatever view declared the `.toolbar`, so tinting the
            // content leaves a pushed screen's bar buttons untouched
            // (measured — the failing glyphs stayed at 2.46:1).
            .stableContentTint()
            // Inside the `.tabItem` closure, not on the tab's content.
            // Applied outside, `.accessibilityIdentifier` attaches to the
            // *content view* the tab shows rather than to the tab bar button
            // — verified against the live accessibility tree, which put the
            // identifier on an 820x1180 container and left the button
            // carrying SwiftUI's own fallback (the SF Symbol name, e.g.
            // "magnifyingglass").
            .tabItem { Label("Home", image: "DionysusGlyph").accessibilityIdentifier(A11yID.Tabs.home) }
            .tag(MainTab.home)

            NavigationStack(path: $searchPath) {
                SearchView(path: $searchPath, resetToken: searchResetToken, linkedQuery: linkedSearch)
                    .navigationDestination(for: AppRoute.self, destination: AppRouteDestinationView.init)
            }
            .environment(\.popNavigationToRoot) { searchPath.removeAll() }
            .stableContentTint()
            .tabItem { Label("Search", systemImage: "magnifyingglass").accessibilityIdentifier(A11yID.Tabs.search) }
            .tag(MainTab.search)

            NavigationStack {
                DownloadsView()
                    .navigationDestination(for: AppRoute.self, destination: AppRouteDestinationView.init)
            }
            .stableContentTint()
            // "arrow.down.circle", the glyph the system's own media apps use
            // for downloads, and the same arrow the app's download buttons
            // draw. This used to be "square.and.arrow.down.on.square", chosen
            // when the selected tab sat on a filled circular highlight that a
            // circular symbol merged into; iOS 26's selection is a wide
            // capsule behind icon and label together, and the square symbol
            // read as "save" or "import" rather than as downloads.
            .tabItem { Label("Downloads", systemImage: "arrow.down.circle").accessibilityIdentifier(A11yID.Tabs.downloads) }
            .tag(MainTab.downloads)
            // Small pending/downloading count — `0` hides the badge
            // entirely (SwiftUI's own behavior for `.badge(Int)`), so
            // there's nothing to gate here beyond reading the live count.
            .badge(appState.downloadManager.pendingOrActiveDownloadsCount)

            // The only tab not wrapped in a `NavigationStack` here:
            // `ProfileView` owns its own container because that container
            // differs by device — a `NavigationSplitView` on iPad, a
            // `NavigationStack` elsewhere — and a split view nested
            // inside a stack isn't a supported arrangement. It applies
            // the same `.navigationDestination(for: AppRoute.self)` in
            // both of its layouts, so nothing is lost here.
            ProfileView(linkedPage: linkedProfilePage)
            // Applied to the view itself rather than to a stack, since
            // this tab has none — see the comment just above. `.tabItem`
            // wraps the already-tinted view either way, so the tab bar's
            // own label still reads `TabBarTintModel`'s tint.
            .stableContentTint()
            .tabItem {
                Label {
                    Text(appState.currentUser?.name ?? String(localized: "Profile"))
                } icon: {
                    if let profileTabIcon {
                        Image(uiImage: profileTabIcon)
                    } else {
                        Image(systemName: "person.crop.circle")
                    }
                }
                // The visible label is deliberately the signed-in user's
                // own name (a personal touch, not a generic tab title —
                // see this tab's own icon fetch above), but that reads as
                // just a name to VoiceOver with no indication of what the
                // tab actually is. Override with what the tab does, not
                // who's using it.
                .accessibilityLabel(String(localized: "Profile & Settings"))
                .accessibilityIdentifier(A11yID.Tabs.profile)
            }
            .tag(MainTab.profile)
        }
        // Selected-item tint, chosen per-hero rather than fixed — see
        // `TabBarTintModel` for the measured contrast failure a fixed
        // tint produces on the Liquid Glass selection pill, and why
        // recolouring alone can't fix it. Reading `.tint` here is what
        // registers this view's Observation dependency on the model.
        // Without any tint at all, the tab bar inherits the app-wide
        // `AccentColor` asset, which is a static burgundy.
        // Applied here, above every tab and every pushed screen, because a
        // toast outlives the thing that raised it — adding to a playlist
        // confirms *after* its own sheet has closed. See `ToastHost`.
        .overlay { ToastHost() }
        #if DEBUG
        // Nothing unless the harness simulates VoiceOver (TQ-12).
        .overlay(alignment: .topLeading) { UITestAnnouncementProbe() }
        .overlay(alignment: .topTrailing) { UITestTimeZoneProbe() }
        .overlay(alignment: .bottomLeading) { UITestOpenedURLProbe() }
        #endif
        // Per-hero only where the bar sits over the hero: `HeroRailView`
        // publishes a backdrop only for a bar at the top, so anywhere else
        // this is `dionysusPrimary`. At the bottom of an iPhone a dark hero's
        // light tint landed on a light pill, about 2.6:1 (Benjamin,
        // 2026-10-20), and the same on an iPhone Duo's inner display, which
        // is regular width with the bar at the bottom or the side (2.35:1,
        // 2026-10-26).
        .tint(TabBarTintModel.shared.tint)
        .task(id: appState.currentUser?.id) { await loadProfileTabIcon() }
        .onChange(of: pendingLink, initial: true) { _, link in
            if let link { apply(link) }
        }
        // Cold launch can reach `.main` with `currentUser` still `nil` —
        // resumed from a cached session because the server was
        // unreachable at launch (see `AppState.start()`). The Profile tab
        // already tolerates that (falls back to a generic label/icon), but
        // once real connectivity returns, quietly upgrade to a real sign-in
        // so the tab picks up the user's actual name/avatar without them
        // having to do anything — same "catch the reconnect transition"
        // idea as `HomeView`'s dynamic-rail retry.
        .onChange(of: ConnectivityMonitor.shared.isOffline) { wasOffline, isOffline in
            guard wasOffline, !isOffline, appState.currentUser == nil,
                  let credentials = appState.sessionStore.credentials else { return }
            Task { try? await appState.signIn(username: credentials.username, password: credentials.password ?? "") }
        }
    }

    /// A `dionysus://` link (#406), already cleared for this session by
    /// `RootView`: whatever is presented closes first (the player reporting
    /// its stop), then the tabs move as `DeepLinkNavigation` plans.
    private func apply(_ link: DeepLink) {
        deepLinkApplied()
        let store = appState.downloadManager.store
        guard let plan = DeepLinkNavigation.plan(
            for: link.destination, issues: link.issues,
            isDownloaded: { id in store.item(itemID: id).map { $0.status == .completed && !$0.markedForDeletion } ?? false },
            isOffline: ConnectivityMonitor.shared.isOffline
        ) else {
            ToastCenter.shared.post(.notice(DeepLink.cantOpenMessage))
            return
        }
        DeepLinkPlaybackCue.shared.clear()
        DeepLinkPageCue.shared.clear()
        let userID = appState.signedInUserID
        let client = appState.apiClient
        Task { @MainActor in
            @MainActor func canFinish() -> Bool {
                guard let userID else { return false }
                return DeepLinkRouter.canFinish(
                    appliedFor: userID, isSignedIn: appState.phase == .main, signedInUserID: appState.signedInUserID
                )
            }
            var homePath = plan.homePath
            if let link = plan.library {
                // Found before anything moves: a library that isn't the
                // user's leaves the app where it was.
                guard let client, let userID,
                      let library = await DeepLinkLibrary.resolve(id: link.id, client: client, userID: userID)
                else {
                    if canFinish() { ToastCenter.shared.post(.notice(DeepLinkLibrary.notFoundMessage)) }
                    return
                }
                homePath = [.collection(DeepLinkLibrary.query(for: library, options: link.options))]
            }
            await DeepLinkPresentations.clear()
            guard canFinish() else { return }
            switch plan.tab {
            case .home: selectedTab = .home
            case .search: selectedTab = .search
            case .downloads: selectedTab = .downloads
            case .profile: selectedTab = .profile
            }
            if let homePath { self.homePath = homePath }
            if let query = plan.searchQuery { linkedSearch = LinkedSearchQuery(query: query) }
            if let page = plan.profilePage { linkedProfilePage = LinkedProfilePage(page: page) }
            if let cue = plan.playback { DeepLinkPlaybackCue.shared.post(cue) }
            if let cue = plan.page { DeepLinkPageCue.shared.post(cue) }
            if let notice = plan.notice { ToastCenter.shared.post(.notice(notice)) }
        }
    }

    private func loadProfileTabIcon() async {
        guard let user = appState.currentUser,
              let tag = user.primaryImageTag,
              let client = appState.apiClient else {
            profileTabIcon = nil
            return
        }
        let builder = await client.makeImageURLBuilder()
        guard let url = builder.userImageURL(userID: user.id, tag: tag, maxWidth: 96) else {
            profileTabIcon = nil
            return
        }
        do {
            // `RemoteImageLoader.shared`, not a hand-rolled
            // `URLSession.shared` fetch (this used to be one) — this
            // avatar gets the same retry-with-backoff and shared in-memory
            // cache as every other image in the app for essentially free,
            // rather than silently going permanently blank on a single
            // transient failure with nothing else in the app any wiser.
            let raw = try await RemoteImageLoader.shared.image(for: url)
            profileTabIcon = raw.circularTabIcon()
        } catch {
            profileTabIcon = nil
        }
    }
}

private extension UIImage {
    /// Renders this image as a circular tab-bar icon.
    ///
    /// The result is marked `.alwaysOriginal` so UIKit doesn't tint it with the
    /// tab bar's tint color — a profile photo should show its actual colours,
    /// not a monochrome silhouette. Sized to the standard 25pt tab icon.
    func circularTabIcon(size: CGFloat = 25) -> UIImage {
        let dimension = CGSize(width: size, height: size)
        let renderer = UIGraphicsImageRenderer(size: dimension)
        let rendered = renderer.image { _ in
            let rect = CGRect(origin: .zero, size: dimension)
            UIBezierPath(ovalIn: rect).addClip()
            draw(in: rect)
        }
        return rendered.withRenderingMode(.alwaysOriginal)
    }
}

#Preview {
    MainTabView()
        .environment(AppState())
}
