import SwiftUI

/// Which settings pane the iPad sidebar has selected.
///
/// Only used by `ProfileView`'s split layout; the compact layout shows these
/// as `Section`s of one list, with no selection.
private enum ProfileSettingsPane: Identifiable, Hashable {
    /// Selected by the contact card at the top of the sidebar, not a labelled
    /// row — hence its absence from `listed`, and why the type isn't
    /// `CaseIterable`: `allCases` would put a duplicate "Account" row under
    /// the card.
    case account
    case appearance
    case playback
    case downloads
    case about

    var id: Self { self }

    /// The panes shown as labelled sidebar rows, in order. `.account` is
    /// reachable only through the contact card.
    static let listed: [ProfileSettingsPane] = [.appearance, .playback, .downloads, .about]

    /// `String(localized:)` rather than bare literals: these feed
    /// `Label(_:systemImage:)`'s `String` overload, which isn't auto-extracted
    /// into the String Catalog. Each key already exists there from the section
    /// header or navigation title it duplicates.
    var title: String {
        switch self {
        case .account: return String(localized: "Account")
        case .appearance: return String(localized: "Appearance")
        case .playback: return String(localized: "Playback")
        case .downloads: return String(localized: "Downloads")
        case .about: return String(localized: "About")
        }
    }

    /// Unused for `.account`, whose card shows an avatar instead, but kept
    /// total so `listed`'s `ForEach` needs no unwrapping.
    var systemImage: String {
        switch self {
        case .account: return "person.crop.circle"
        case .appearance: return "paintbrush"
        case .playback: return "play.rectangle"
        case .downloads: return "arrow.down.circle"
        case .about: return "info.circle"
        }
    }

    /// The sidebar row's identifier, so a UI test can open a pane on iPad
    /// before reaching rows that live only there.
    var accessibilityIdentifier: String {
        switch self {
        case .account: return A11yID.Profile.accountCard
        case .appearance: return A11yID.Profile.appearancePane
        case .playback: return A11yID.Profile.playbackPane
        case .downloads: return A11yID.Profile.downloadsPane
        case .about: return A11yID.Profile.aboutPane
        }
    }
}

/// The screens pushed inside Profile, by value so a `dionysus://profile`
/// link (#406) can push one (`ProfileView.open(_:)`).
private enum ProfileSubpage: Hashable {
    case advancedPlayback
    case nightMode
    /// A push on the one list only; the split layout has a Downloads pane.
    case downloads
    case license
    case privacyPolicy

    @ViewBuilder
    var destination: some View {
        switch self {
        case .advancedPlayback: AdvancedPlaybackSettingsView()
        case .nightMode: NightModeSettingsView()
        case .downloads: DownloadsSettingsView()
        case .license: LicenseView()
        case .privacyPolicy: PrivacyPolicyView()
        }
    }
}

/// Account/server settings: who's signed in and where, plus sign out and
/// change server.
///
/// ## Two layouts
///
/// On iPhone, one scrolling `List` of sections (`compactLayout`).
///
/// On iPad, a `NavigationSplitView` with the sections as sidebar items and
/// their contents in the detail column, mirroring Settings.app. On an 11-inch
/// iPad in landscape (1180x820pt) the single-column layout ran to y=1044 on an
/// 820pt screen — the About section and version footer below the fold while
/// 40% of the width sat empty — and stretched rows to 1140pt, putting ~1,060pt
/// between a label and its value. The sidebar also flattens a level of depth:
/// Downloads is a destination rather than a push, so
/// `DownloadsSettingsView`'s "Advanced" is the first push on iPad.
///
/// This view owns its navigation container, unlike the other three tabs which
/// `MainTabView` wraps in a `NavigationStack`, because the container differs
/// per layout — a `NavigationSplitView` inside a `NavigationStack` is not
/// supported.
struct ProfileView: View {
    /// A page a `dionysus://profile` or `quickconnect` link asked for (#406).
    var linkedPage: LinkedProfilePage?

    @Environment(AppState.self) private var appState
    @AppStorage(themePreferenceStorageKey) private var themePreference: ThemePreference = .system
    /// Default `true`, matching `HeroHeaderView`'s default for this key. An
    /// `@AppStorage` initial value is local and writes nothing to
    /// `UserDefaults` until the Toggle is flipped, so both sites must declare
    /// the same default to agree before this screen is ever visited.
    @AppStorage(hero3DDepthEnabledStorageKey) private var hero3DDepthEnabled = true
    /// Default `true`, matching `HeroRailView`, same reasoning as
    /// `hero3DDepthEnabled`. VoiceOver forces manual navigation regardless —
    /// see `HeroRailView.manualCarouselModeEnabled`; this is only the
    /// preference.
    @AppStorage(heroAutoCarouselEnabledStorageKey) private var autoCarouselEnabled = true
    /// Default `.seconds30`, matching `NextUpPreferenceStore.countdownSeconds`,
    /// same reasoning as `hero3DDepthEnabled`.
    @AppStorage(nextUpCountdownStorageKey) private var nextUpCountdown: NextUpCountdownPreference = .seconds30
    /// Default `true`, matching `PlayerControlsOverlay`'s read of this key. See
    /// `chaptersInScrubberEnabledDefault` for what it does and doesn't gate.
    @AppStorage(chaptersInScrubberEnabledStorageKey) private var isChaptersInScrubberEnabled = chaptersInScrubberEnabledDefault
    @AppStorage(subtitleAppearanceStorageKey) private var subtitleAppearance = subtitleAppearanceDefault
    @AppStorage(criticRatingIconStorageKey) private var criticRatingIcon = criticRatingIconDefault
    /// A copy of the stored global offset (`AudioOffsetStore`), which nothing
    /// observes.
    @State private var audioOffsetMilliseconds = AudioOffsetStore().globalOffsetMilliseconds
    /// A copy of the stored Spatial Audio settings (`SpatialAudioStore`),
    /// written back on every change.
    @State private var spatialAudio = SpatialAudioStore().settings
    @State private var showsSpatialAudioHelp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showAccountDetails = false
    @State private var pendingAccountAction: AccountAction?
    @State private var avatarImageURL: URL?

    /// Non-optional default so the detail column never opens on a "select
    /// something" placeholder, like Settings.app. Declared `Optional` because
    /// that's what `List(selection:)` binds to.
    @State private var selectedPane: ProfileSettingsPane? = .appearance
    /// What each layout's stack has pushed; bound so a link can push.
    @State private var compactPath = NavigationPath()
    @State private var detailPath = NavigationPath()
    /// The one list's sections, for a link to scroll to.
    @State private var compactScrollTarget: LinkedProfileScroll?
    /// A sub-page a link asked for in a pane other than the one showing,
    /// pushed once that pane's stack has mounted (`push(_:in:)`).
    @State private var pendingDetailSubpage: ProfileSubpage?
    /// A Quick Connect code a link asked to approve, for the Account rows.
    @State private var linkedQuickConnect: QuickConnectLink?
    /// The link last opened, so a change of layout doesn't open it again.
    @State private var openedLinkID: UUID?

    /// See `SettingsLayout` for why this ANDs both size classes rather than
    /// testing width alone like the Home/Search/Downloads grids, and for the
    /// minimum width on top.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The width Profile is drawn in, measured on the container that holds
    /// either layout, so it doesn't change with the choice it feeds.
    @State private var containerWidth: CGFloat = 0
    private var usesSplitLayout: Bool {
        SettingsLayout.usesSplitLayout(
            horizontalSizeClass: horizontalSizeClass,
            verticalSizeClass: verticalSizeClass,
            width: containerWidth
        )
    }

    /// Recomputed on every `body` evaluation: a `FileManager` directory scan
    /// (`DownloadFileStore.totalSizeOnDisk()`), neither cached nor tied to
    /// `DownloadManager`. Cheap enough for an occasionally-visited settings row
    /// to not need a dedicated `@Observable` size tracker.
    private var downloadsStorageUsedText: String {
        ByteCountFormatter.string(fromByteCount: DownloadFileStore.totalSizeOnDisk(), countStyle: .file)
    }

    /// Identical copy of `DownloadedInfoMetadataRow.spokenFileSize(_:)`, not
    /// shared, for the reason documented there. Parses an already-formatted
    /// `ByteCountFormatter` string rather than reimplementing its unit
    /// selection and rounding.
    private static func spokenFileSize(_ text: String) -> String {
        guard let spaceIndex = text.lastIndex(of: " ") else { return text }
        let number = text[..<spaceIndex]
        let unit = text[text.index(after: spaceIndex)...]
        let spokenUnit: String?
        switch unit {
        case "byte", "bytes": spokenUnit = String(localized: "bytes")
        case "KB": spokenUnit = String(localized: "kilobytes")
        case "MB": spokenUnit = String(localized: "megabytes")
        case "GB": spokenUnit = String(localized: "gigabytes")
        case "TB": spokenUnit = String(localized: "terabytes")
        case "PB": spokenUnit = String(localized: "petabytes")
        default: spokenUnit = nil
        }
        guard let spokenUnit else { return text }
        return "\(number) \(spokenUnit)"
    }

    /// Fetches the signed-in user's avatar URL via a
    /// `client.makeImageURLBuilder()` actor hop, like
    /// `MainTabView.loadProfileTabIcon()`, but hands it to `AsyncRemoteImage`
    /// rather than rendering it directly — this avatar is large enough to want
    /// the usual retry/placeholder/shimmer treatment.
    private func loadAvatarImageURL() async {
        guard let user = appState.currentUser, let tag = user.primaryImageTag,
              let client = appState.apiClient else {
            avatarImageURL = nil
            return
        }
        let builder = await client.makeImageURLBuilder()
        avatarImageURL = builder.userImageURL(userID: user.id, tag: tag, maxWidth: 240)
    }

    private var accountDisplayName: String {
        appState.currentUser?.name ?? appState.sessionStore.credentials?.username ?? "\u{2014}"
    }

    private var accountServerName: String {
        appState.sessionStore.serverConfiguration?.name ?? "\u{2014}"
    }

    var body: some View {
        Group {
            if usesSplitLayout {
                splitLayout
            } else {
                compactLayout
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
        // Once the width is known, which picks the layout the page opens in.
        .task(id: linkedPage?.id) {
            guard let link = linkedPage, link.id != openedLinkID else { return }
            for _ in 0..<20 where containerWidth == 0 {
                try? await Task.sleep(for: .milliseconds(50))
            }
            openedLinkID = link.id
            open(link.page)
        }
        .task(id: appState.currentUser?.id) { await loadAvatarImageURL() }
        .sheet(isPresented: $showsSpatialAudioHelp) { SpatialAudioHelpView() }
        // Sign Out and Change Server close the sheet first and run from here,
        // once it's gone — see `AccountAction`.
        .sheet(isPresented: $showAccountDetails, onDismiss: {
            linkedQuickConnect = nil
            guard let action = pendingAccountAction else { return }
            pendingAccountAction = nil
            action.perform(on: appState)
        }) {
            AccountDetailsSheet(quickConnectLink: linkedQuickConnect) { action in
                pendingAccountAction = action
                showAccountDetails = false
            }
        }
        // Drives `DeviceTiltObserver.shared` from the toggle itself rather
        // than through whichever `HeroHeaderView` happens to still be mounted
        // in another tab's nav stack: with no detail page live, that
        // `.onChange` never runs and `stop()` is never called.
        // `HeroHeaderView` keeps its own `.onChange` for when one is on
        // screen; both calls are idempotent, so they no-op against each other.
        .onChange(of: hero3DDepthEnabled) { _, isEnabled in
            Task {
                if isEnabled, !reduceMotion {
                    await DeviceTiltObserver.shared.start()
                } else {
                    await DeviceTiltObserver.shared.stop()
                }
            }
        }
    }

    // MARK: Layouts

    /// iPhone, and any non-iPad regular-width container (see
    /// `usesSplitLayout`). One list, every section inline.
    private var compactLayout: some View {
        NavigationStack(path: $compactPath) {
            ScrollViewReader { proxy in
                List {
                    Section { accountCard }
                        .id(LinkedProfileScroll.Section.top)

                    Section {
                        appearanceRows
                    } header: {
                        Text("Appearance")
                    } footer: {
                        appearanceFooter
                    }
                    .id(LinkedProfileScroll.Section.appearance)

                    Section {
                        playbackRows
                    } header: {
                        Text("Playback")
                    } footer: {
                        playbackFooter
                    }
                    .id(LinkedProfileScroll.Section.playback)

                    spatialAudioSection

                    Section { downloadsRow }

                    Section("About") { aboutRows }
                        .id(LinkedProfileScroll.Section.about)

                    // Page-wide footer, not tied to the section above it: the
                    // build's branch/commit, plus a GitHub repo link.
                    Section {
                    } footer: {
                        versionFooter
                    }
                }
                .navigationTitle("Profile & Settings")
                .navigationDestination(for: AppRoute.self, destination: AppRouteDestinationView.init)
                .navigationDestination(for: ProfileSubpage.self) { $0.destination }
                .task(id: compactScrollTarget) {
                    guard let target = compactScrollTarget else { return }
                    // After the list has laid out, when the tab has only just
                    // been chosen by the link.
                    try? await Task.sleep(for: .milliseconds(300))
                    withAnimation { proxy.scrollTo(target.section, anchor: .top) }
                }
            }
        }
    }

    /// iPad. Sidebar of panes + detail column, mirroring Settings.app.
    ///
    /// The sidebar is pinned open: `.constant(.all)` leaves no writable
    /// binding to collapse it, and `.toolbar(removing:)` drops the show/hide
    /// button. With four fixed destinations, collapsing would leave the detail
    /// pane with no way back to its siblings.
    private var splitLayout: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar
        } detail: {
            // `.id(pane)` rebuilds the stack on a selection change, so a
            // screen pushed from the previous pane can't be stranded on top of
            // the new one's root. Costs the pane's scroll position on return.
            let pane = selectedPane ?? .appearance
            NavigationStack(path: $detailPath) {
                detailContent(for: pane)
                    .navigationDestination(for: AppRoute.self, destination: AppRouteDestinationView.init)
                    .navigationDestination(for: ProfileSubpage.self) { $0.destination }
            }
            // A task per stack, since `.id(pane)` below rebuilds it: a link's
            // sub-page is pushed here, once the stack has mounted.
            .task { await pushPendingDetailSubpage() }
            .id(pane)
        }
        // `.balanced` is what actually keeps the sidebar beside the detail in
        // portrait. Without it iOS 18 shows the sidebar as an overlay there,
        // slides it away once a row is picked, and — the binding being a
        // constant — leaves an invisible layer over the detail column that
        // swallows every tap: Sign Out, Change Server and Quick Connect were
        // all dead on an iPad in portrait (#259). iOS 26 already tiled the
        // two columns, so it looks the same there with or without this.
        .navigationSplitViewStyle(.balanced)
    }

    private var sidebar: some View {
        List(selection: Binding(get: { selectedPane }, set: { select($0) })) {
            // Tagged, so it selects the Account pane like any other sidebar
            // row — no `Button`, no sheet. No chevron, which would imply a
            // push; selection highlight is the affordance.
            Section {
                accountCardLabel(showsChevron: false)
                    .tag(ProfileSettingsPane.account)
                    // Same identifier as the compact layout's `Button`-wrapped
                    // `accountCard`, so a screen object needn't know which
                    // layout rendered it.
                    .accessibilityIdentifier(A11yID.Profile.accountCard)
            }

            Section {
                ForEach(ProfileSettingsPane.listed) { pane in
                    // The identifier on the title alone: on the whole `Label`
                    // it also overwrote the icon's own (its symbol name).
                    Label {
                        Text(pane.title)
                            .accessibilityIdentifier(pane.accessibilityIdentifier)
                    } icon: {
                        Image(systemName: pane.systemImage)
                    }
                    .tag(pane)
                }
            }
        }
        .navigationTitle("Profile & Settings")
        // The sidebar is pinned open (see `splitLayout`), so its toggle would
        // do nothing.
        .toolbar(removing: .sidebarToggle)
        // Five fixed rows rarely fill a full-height column, so the scroll view
        // rubber-banded and painted touch highlights in the empty space below
        // the last row. `.basedOnSize` makes it inert while the content fits,
        // without hard-disabling scrolling, which would trap rows off-screen at
        // the largest Dynamic Type sizes.
        .scrollBounceBehavior(.basedOnSize)
    }

    /// No section headers: the navigation title already names the pane.
    @ViewBuilder
    private func detailContent(for pane: ProfileSettingsPane) -> some View {
        switch pane {
        case .account:
            // The same rows the iPhone shows in a sheet.
            AccountDetailsContent(quickConnectLink: linkedQuickConnect)
                .navigationTitle("Account")
        case .appearance:
            List {
                Section {
                    appearanceRows
                } footer: {
                    appearanceFooter
                }
            }
                .navigationTitle("Appearance")
        case .playback:
            List {
                Section {
                    playbackRows
                } footer: {
                    playbackFooter
                }
                spatialAudioSection
            }
            .navigationTitle("Playback")
        case .downloads:
            // The whole screen, not a link to it — the level of depth the
            // sidebar flattens on iPad. `.large` to match the other panes; it
            // defaults to `.inline` because elsewhere it's a pushed sub-screen.
            DownloadsSettingsView(titleDisplayMode: .large)
        case .about:
            // The GitHub link and build stamp belong in the About pane rather
            // than under the sidebar, which is navigation, not a place to park
            // content. A plain section footer trailing the rows, not pinned to
            // the bottom of the pane, so it reads as part of this list like the
            // compact layout's page-wide footer.
            List {
                Section {
                    aboutRows
                } footer: {
                    versionFooter
                }
            }
            .navigationTitle("About")
        }
    }

    // MARK: Links

    /// A pane chosen in the sidebar starts at its own root.
    private func select(_ pane: ProfileSettingsPane?) {
        selectedPane = pane
        detailPath = NavigationPath()
        pendingDetailSubpage = nil
    }

    /// Shows `pane` with `subpage` pushed on it, for a link.
    ///
    /// Changing the pane rebuilds the detail stack (`.id(pane)`), and on
    /// iOS 18 a path filled then doesn't hold: the pane opened at its root
    /// (seen on an iPad on 18.6, where `profile/about/license` showed About
    /// with License unpushed; iOS 27 pushed it), whether the sub-page was
    /// appended in the same update or as the new stack's task began. So for
    /// another pane the sub-page waits for `pushPendingDetailSubpage()`; for
    /// the pane already showing, the stack is live and takes it at once.
    private func push(_ subpage: ProfileSubpage, in pane: ProfileSettingsPane) {
        let isShowing = (selectedPane ?? .appearance) == pane
        select(pane)
        if isShowing {
            detailPath.append(subpage)
        } else {
            pendingDetailSubpage = subpage
        }
    }

    /// Pushes the sub-page a link left pending for the pane just shown, and
    /// sees that it stays: it's appended a beat after the stack mounts, and
    /// again if the path is emptied under it, until it has held for two
    /// checks running (or about two seconds have passed). Selecting another
    /// pane cancels this with the stack it belongs to.
    private func pushPendingDetailSubpage() async {
        guard let subpage = pendingDetailSubpage else { return }
        var held = 0
        for _ in 0..<14 where held < 2 {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, pendingDetailSubpage == subpage else { return }
            if detailPath.isEmpty {
                detailPath.append(subpage)
                held = 0
            } else {
                held += 1
            }
        }
        pendingDetailSubpage = nil
    }

    /// Opens a page a link asked for (#406): in the split layout its pane,
    /// with a sub-page pushed in the detail column; in the one list its
    /// section scrolled to, or its screen pushed, or the Account sheet.
    private func open(_ page: DeepLink.ProfilePage) {
        if usesSplitLayout {
            switch page {
            case .root: break
            case .account: select(.account)
            case .quickConnect(let code):
                select(.account)
                linkedQuickConnect = QuickConnectLink(code: code)
            case .appearance: select(.appearance)
            case .playback: select(.playback)
            case .downloads: select(.downloads)
            case .about: select(.about)
            case .advancedPlayback: push(.advancedPlayback, in: .playback)
            case .nightMode: push(.nightMode, in: .playback)
            case .license: push(.license, in: .about)
            case .privacyPolicy: push(.privacyPolicy, in: .about)
            }
            return
        }
        compactPath = NavigationPath()
        switch page {
        case .root: compactScrollTarget = LinkedProfileScroll(section: .top)
        case .account: showAccountDetails = true
        case .quickConnect(let code):
            linkedQuickConnect = QuickConnectLink(code: code)
            showAccountDetails = true
        case .appearance: compactScrollTarget = LinkedProfileScroll(section: .appearance)
        case .playback: compactScrollTarget = LinkedProfileScroll(section: .playback)
        case .about: compactScrollTarget = LinkedProfileScroll(section: .about)
        case .downloads: compactPath.append(ProfileSubpage.downloads)
        case .advancedPlayback: compactPath.append(ProfileSubpage.advancedPlayback)
        case .nightMode: compactPath.append(ProfileSubpage.nightMode)
        case .license: compactPath.append(ProfileSubpage.license)
        case .privacyPolicy: compactPath.append(ProfileSubpage.privacyPolicy)
        }
    }

    // MARK: Shared section content
    //
    // Used by both layouts: `compactLayout` wraps them in `Section`s of one
    // list, `detailContent(for:)` gives each its own pane.

    /// The compact layout's contact card; tapping it presents
    /// `AccountDetailsSheet` (username/server/address, Sign Out, Change
    /// Server). iPad instead makes the same card a selectable sidebar row
    /// opening the identical content as a pane, with no `Button` and no sheet.
    private var accountCard: some View {
        Button {
            showAccountDetails = true
        } label: {
            accountCardLabel(showsChevron: true)
                .accessibilityHint("Shows account details and sign-out options.")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(A11yID.Profile.accountCard)
    }

    /// The card's visuals, shared by both layouts. `showsChevron` is false in
    /// the sidebar, where a chevron would imply a push.
    private func accountCardLabel(showsChevron: Bool) -> some View {
        HStack(spacing: 12) {
            AsyncRemoteImage(url: avatarImageURL, placeholderSystemImage: "person.fill", glyphSize: 24)
                .frame(width: 60, height: 60)
                .clipShape(Circle())
                // Decorative: `accountDisplayName` below identifies the user,
                // and a loaded `Image(uiImage:)` isn't hidden by default, so
                // it would fold into the row's label as an unlabeled stop.
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(accountDisplayName)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(accountServerName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    // Decorative affordance, same reasoning as the avatar.
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        // The `Spacer()` and padding paint nothing, so without this only the
        // avatar and text hit-test and a tap elsewhere in the row does
        // nothing. Makes the row's full bounds the tap target.
        .contentShape(Rectangle())
        // `.ignore` plus an explicit label, like the Downloads row below,
        // rather than `.combine`, which relies on no child carrying a label of
        // its own. Applied to the label content rather than the `Button`:
        // on the `Button` it would collapse the "Button" trait too, leaving
        // VoiceOver no indication the row is tappable.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(accountDisplayName), \(accountServerName)"))
    }

    @ViewBuilder
    private var appearanceRows: some View {
        Picker("Theme", selection: $themePreference) {
            ForEach(ThemePreference.allCases) { preference in
                Text(preference.displayName).tag(preference)
            }
        }
        Toggle("Auto Carousel on Home", isOn: $autoCarouselEnabled)
        Toggle(isOn: $hero3DDepthEnabled) {
            HStack {
                Text("3D Depth Effects")
                // `DeviceTiltObserver.shared`, not anything local to this
                // view, does the work this spinner stands in for — see its
                // `isApplyingChange` for why it takes a perceptible moment
                // even off the main thread.
                if DeviceTiltObserver.shared.isApplyingChange {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        // Each option shows its favourable icon; a menu item draws one image.
        Picker("Critic Rating Icon", selection: $criticRatingIcon) {
            ForEach(CriticRatingIconStyle.allCases) { style in
                Label {
                    Text(style.displayName)
                } icon: {
                    Image(criticSymbol: style == .tomato ? .tomatoFresh : .favourable)
                }
                .accessibilityIdentifier(A11yID.Profile.criticRatingIconOption(style.rawValue))
                .tag(style)
            }
        }
        .accessibilityIdentifier(A11yID.Profile.criticRatingIcon)
    }

    private var appearanceFooter: some View {
        Text("Critic Rating Icon sets how a title's critics score is drawn. Tomato suits Rotten Tomatoes scores, which Jellyfin fetches by default; Generic suits scores from other sources.")
            .readableSettingsFooter()
    }

    @ViewBuilder
    private var playbackRows: some View {
        Picker("Next Episode Countdown", selection: $nextUpCountdown) {
            ForEach(NextUpCountdownPreference.allCases) { preference in
                Text(preference.displayName)
                    .accessibilityLabel(preference.accessibilityLabel)
                    .tag(preference)
            }
        }
        Toggle("Chapters in Scrubber", isOn: $isChaptersInScrubberEnabled)
        Picker("Subtitle Style", selection: $subtitleAppearance) {
            ForEach(SubtitleAppearance.allCases) { appearance in
                Text(appearance.displayName).tag(appearance)
            }
        }
        .accessibilityIdentifier(A11yID.Profile.subtitleAppearance)
        Stepper(
            value: Binding(
                get: { audioOffsetMilliseconds },
                set: { newValue in
                    let store = AudioOffsetStore()
                    store.globalOffsetMilliseconds = newValue
                    audioOffsetMilliseconds = store.globalOffsetMilliseconds
                }
            ),
            in: AudioOffset.range, step: AudioOffset.step
        ) {
            LabeledContent("Audio Offset", value: AudioOffsetFormat.value(audioOffsetMilliseconds))
                .monospacedDigit()
        }
        .accessibilityValue(Text(verbatim: AudioOffsetFormat.spoken(audioOffsetMilliseconds)))
        .accessibilityIdentifier(A11yID.Profile.audioOffsetStepper)
        if audioOffsetMilliseconds != 0 {
            Button("Reset to 0 ms") {
                AudioOffsetStore().globalOffsetMilliseconds = 0
                audioOffsetMilliseconds = 0
            }
            .accessibilityIdentifier(A11yID.Profile.audioOffsetReset)
        }
        NavigationLink(value: ProfileSubpage.nightMode) {
            LabeledContent("Night Mode") {
                NightModeController.shared.settings.isOn ? Text("On") : Text("Off")
            }
        }
        .accessibilityIdentifier(A11yID.Profile.nightLink)
        // Streaming mode/bitrate and the Playback Stats toggle live on their
        // own pushed screen — see `AdvancedPlaybackSettingsView`. "Advanced"
        // is also `DownloadsQualityLadderView`'s link text, so the identifier
        // is what tells the two apart.
        NavigationLink("Advanced", value: ProfileSubpage.advancedPlayback)
            .accessibilityIdentifier(A11yID.Profile.advancedPlaybackLink)
    }

    /// TrueHD Atmos and DTS:X as Spatial Audio (Benjamin, 2026-10-19): a
    /// toggle each, and while one is on, its speaker layout. Hidden below
    /// iOS 26, where AetherEngine has no APAC encoder.
    @ViewBuilder
    private var spatialAudioSection: some View {
        let formats = SpatialAudioFormat.allCases.filter(SpatialAudioSupport.isOffered)
        if !formats.isEmpty {
            Section {
                ForEach(formats, id: \.self) { format in
                    spatialAudioRows(for: format)
                }
            } header: {
                Text("Spatial Audio")
            } footer: {
                // One sentence; the rest, with #850's caveat, is a sheet of
                // its own (`SpatialAudioHelp`, Benjamin, 2026-10-23).
                VStack(alignment: .leading, spacing: 4) {
                    Text("Keeps the height channels of Dolby TrueHD Atmos and DTS:X tracks, for a receiver with height speakers or for AirPods.")
                    // A footnote line is 16pt tall, under the audit's minimum
                    // tap size (failed v1.2.0-beta.2's release on iOS 27): the
                    // frame takes 44pt, and the negative padding gives the
                    // extra back so the footer lays out as before.
                    Button("Learn More…") { showsSpatialAudioHelp = true }
                        .font(.footnote)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                        .padding(.vertical, -14)
                        .accessibilityIdentifier(A11yID.Profile.spatialAudioLearnMore)
                }
                .readableSettingsFooter()
            }
        }
    }

    @ViewBuilder
    private func spatialAudioRows(for format: SpatialAudioFormat) -> some View {
        let isAtmos = format == .dolbyAtmos
        let enabled: WritableKeyPath<SpatialAudioSettings, Bool> = isAtmos ? \.atmosEnabled : \.dtsXEnabled
        let layout: WritableKeyPath<SpatialAudioSettings, SpeakerLayout> = isAtmos ? \.atmosLayout : \.dtsXLayout
        // Two `Text`s, not a ternary of literals, which would be a plain
        // `String` and skip the String Catalog.
        Toggle(isOn: spatialAudioBinding(enabled)) {
            isAtmos ? Text("Dolby Atmos as Spatial Audio") : Text("DTS:X as Spatial Audio")
        }
            .accessibilityIdentifier(isAtmos ? A11yID.Profile.spatialAtmosToggle : A11yID.Profile.spatialDTSXToggle)
        if spatialAudio[keyPath: enabled] {
            // Named for its format, so the two rows don't share a label
            // (Benjamin, 2026-10-19).
            Picker(selection: spatialAudioBinding(layout)) {
                ForEach(format.layouts, id: \.self) { option in
                    Text(verbatim: option.optionLabel).tag(option)
                }
            } label: {
                isAtmos ? Text("Dolby Atmos Speaker Layout") : Text("DTS:X Speaker Layout")
            }
            .accessibilityIdentifier(isAtmos ? A11yID.Profile.spatialAtmosLayout : A11yID.Profile.spatialDTSXLayout)
        }
    }

    private func spatialAudioBinding<Value>(_ keyPath: WritableKeyPath<SpatialAudioSettings, Value>) -> Binding<Value> {
        Binding(
            get: { spatialAudio[keyPath: keyPath] },
            set: { newValue in
                let store = SpatialAudioStore()
                var settings = store.settings
                settings[keyPath: keyPath] = newValue
                store.settings = settings
                spatialAudio = store.settings
            }
        )
    }

    private var playbackFooter: some View {
        Text("Next Episode Countdown sets how long before the end of an episode to count down the next one, if end credits aren't detected. Chapters in Scrubber overlays chapter markers on the scrubber with magnetic snapping while dragging. Subtitle Style can follow your choices in Settings › Accessibility › Subtitles & Captioning. Audio Offset delays or advances audio to correct lip sync for your TV or receiver. Titles can override it from the player's Audio panel. Night Mode quiets and dims playback, by hand or on a schedule.")
            .readableSettingsFooter()
    }

    private var downloadsRow: some View {
        NavigationLink(value: ProfileSubpage.downloads) {
            LabeledContent("Downloads", value: downloadsStorageUsedText)
                // `LabeledContent` folds title and value into one combined
                // label rather than a label/value pair, so
                // `.accessibilityValue` alone appends a second reading
                // ("Downloads. 2.44 GB. 2.44 gigabytes.") instead of replacing
                // it. `.accessibilityElement(children: .ignore)` suppresses the
                // combine so only the explicit label below is read.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(localized: "Downloads, \(Self.spokenFileSize(downloadsStorageUsedText))"))
        }
        .accessibilityIdentifier(A11yID.Profile.downloadsSettingsLink)
    }

    @ViewBuilder
    private var aboutRows: some View {
        NavigationLink("License", value: ProfileSubpage.license)
            .accessibilityIdentifier(A11yID.Profile.licenseLink)
        NavigationLink("Privacy Policy", value: ProfileSubpage.privacyPolicy)
            .accessibilityIdentifier(A11yID.Profile.privacyPolicyLink)
    }

    private var versionFooter: some View {
        // Tight, because the Link's frame below already pads out to a 44pt
        // touch target and that padding doubles as the gap to the version text.
        VStack(spacing: 0) {
            Link(destination: URL(string: "https://github.com/imbenjamin/dionysus-player")!) {
                Image("GitHubGlyph")
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 28, height: 28)
                    // 28pt glyph padded out to HIG's 44pt minimum touch
                    // target; a 44pt mark would look oversized next to the
                    // caption-sized version text.
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            // Without this, VoiceOver reads the asset name ("Github Glyph")
            // rather than what the link does.
            .accessibilityLabel(String(localized: "Open Dionysus Player on GitHub"))
            Text(AppVersionInfo.footerText())
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

#Preview {
    ProfileView()
        .environment(AppState())
}

/// A section of Profile's one list a link scrolls to; a new id scrolls
/// again even to the same section.
private struct LinkedProfileScroll: Equatable {
    enum Section: Hashable { case top, appearance, playback, about }
    let id = UUID()
    let section: Section
}
