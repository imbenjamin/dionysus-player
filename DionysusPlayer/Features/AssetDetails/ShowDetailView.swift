import SwiftUI

/// Detail page for a TV Show, and — via `AssetDetailViewModel`'s
/// Series/Season/Episode consolidation — for a Season or Episode tapped
/// directly: synopsis, seasons/episodes, and a Play button that resumes where
/// the user left off.
///
/// `viewModel.item` is the Show's item for a Series or Season tap but the
/// Episode's own for an Episode tap (see `AssetDetailViewModel.item`), and
/// `isEpisodeContent` is what the body branches on. With Episode content the
/// season picker and episode list still show for browsing, but the
/// hero/synopsis/metadata/Play button/tabs reflect that episode, whose
/// artwork, technical details and versions are what's playable — the same way
/// `MovieDetailView` treats a Movie. `item` can become an Episode without a
/// fresh push; see `SeasonEpisodeList.onSelectEpisode` below.
struct ShowDetailView: View {
    let viewModel: AssetDetailViewModel
    @Environment(AppState.self) private var appState
    @State private var playbackRequest: PlaybackRequest?
    /// The "Up Next" prompt's chosen next episode, staged by `PlayerView`'s
    /// `onRequestNextItem` rather than opened immediately: setting
    /// `playbackRequest` while the current `.fullScreenCover` is still
    /// presented doesn't reliably work. Applied from `onDismiss` below, once
    /// the cover has gone through `nil`. Held as the start it becomes, with
    /// the finished session's version label and the player's decision about
    /// the next episode's version (#289), so it asks only when it must.
    @State private var pendingNextEpisode: VersionedPlaybackStart?
    /// The Play button's start waiting on its version (#289), asked about
    /// next to the button; see `versionedPlayback(_:anchor:viewModel:play:)`.
    @State private var versionedStart: VersionedPlaybackStart?
    /// The same for an episode row's Play and for auto-advance, asked about
    /// from the page.
    @State private var pageVersionedStart: VersionedPlaybackStart?
    @State private var selectedSeasonID: String?
    /// Same reasoning and fix as `MovieDetailView.refreshTrigger`, needed here
    /// for the same view shape (`viewModel` as a plain `let` plus `@State`).
    /// Scoped more narrowly than there: wrapping `SeasonEpisodeList` in
    /// `.id(refreshTrigger)` would discard its `@State` and re-trigger its
    /// list fetch with the spinner showing — the flash
    /// `episodeListRefreshToken`'s silent-refresh path exists to avoid — so this
    /// `.id()` covers only the metadata block below.
    ///
    /// The narrower scope was verified on `MovieDetailView`'s equivalent
    /// (progress bar still updates, scroll position survives the return); the
    /// `SeasonEpisodeList` half follows from the scope excluding it rather than
    /// from a separate observation on a real Show page.
    @State private var refreshTrigger = UUID()
    /// The tab a `dionysus://item?section=` link opened (#406).
    @State private var linkedTab: LinkedDetailTab?

    /// `.id()`'d by a marker near the bottom of the hero, roughly where its logo
    /// sits, so selecting an episode from the list further down can scroll back
    /// to it — otherwise the tap has no visible effect until the user scrolls up
    /// themselves. Not the page's top, which is behind the status bar/notch, and
    /// not the metadata block below the hero, which scrolled far enough to hide
    /// the hero entirely.
    private let heroAnchorID = "ShowDetailView.heroAnchor"

    /// See this type's doc comment.
    private var isEpisodeContent: Bool { viewModel.item?.kind == .episode }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                if let item = viewModel.item {
                    VStack(alignment: .leading, spacing: 20) {
                        // `railTitle` is the show's name for episode content
                        // (`dto.seriesName ?? name`) and `item.name` otherwise.
                        // `episodeTitle` is non-nil only for episode content,
                        // and is the only thing that names the episode in the
                        // hero — neither the logo nor its no-logo fallback does.
                        HeroHeaderView(
                            backdropURL: item.backdropImageURL ?? item.primaryImageURL,
                            logoURL: item.logoImageURL,
                            title: item.railTitle,
                            episodeTitle: isEpisodeContent ? item.name : nil,
                            episodeNumberAccessibilityText: isEpisodeContent ? item.episodeLabelAccessibilityText : nil,
                            kind: item.kind
                        )
                            // The scroll anchor; see `heroAnchorID`.
                            // `BackdropLogoOverlay` bottom-aligns the logo with
                            // ~16pt padding inside a max-80pt box, so ~100pt up
                            // from the hero's bottom edge lands near the logo's
                            // top whatever the hero's height — close enough for
                            // a scroll target without reaching into that
                            // component's internal layout.
                            .overlay(alignment: .bottom) {
                                Color.clear
                                    .frame(height: 1)
                                    .id(heroAnchorID)
                                    .padding(.bottom, 100)
                            }

                        VStack(alignment: .leading, spacing: 16) {
                            InfoMetadataRow(item: item)

                            // Show content (Series/Season) targets
                            // `viewModel.showPlaybackEpisode`, resolved during
                            // `load()`, which also gives the button its
                            // "Play SXX:EYY" label via
                            // `PlayResumeButtonRow`'s `targetEpisode`. That
                            // episode comes from a lightweight list fetch, not
                            // the detail page's `Fields=MediaSources` one, so
                            // its versions are fetched when Play is tapped
                            // (`MediaVersionResolver`).
                            //
                            // Episode content plays directly, like
                            // `MovieDetailView`: it has real `mediaVersions` to
                            // prompt over, and `targetEpisode` stays `nil`
                            // because `item` already is the episode.
                            // Hidden for a show with no episodes at all — see
                            // `isShowWithoutPlayableEpisode`.
                            if !viewModel.isShowWithoutPlayableEpisode {
                                HStack(spacing: 8) {
                                    PlayResumeButtonRow(
                                        item: item,
                                        targetEpisode: isEpisodeContent ? nil : viewModel.showPlaybackEpisode,
                                        onStart: {
                                            guard let target = isEpisodeContent ? item : viewModel.showPlaybackEpisode else { return }
                                            versionedStart = .start(target, request: PlaybackRequest(itemID: target.id), anchor: .playButton)
                                        },
                                        onRestart: {
                                            guard let target = isEpisodeContent ? item : viewModel.showPlaybackEpisode else { return }
                                            versionedStart = .start(
                                                target, request: PlaybackRequest(itemID: target.id, startFromBeginning: true),
                                                anchor: .restartButton
                                            )
                                        },
                                        versionHost: VersionedPlaybackHost(
                                            start: $versionedStart, viewModel: viewModel, play: { playbackRequest = $0 }
                                        )
                                    )
                                    // See `MediaItem.playbackProgressIdentity`.
                                    // Covers both `item` and `showPlaybackEpisode`,
                                    // since `PlayResumeButtonRow`'s `effectiveItem`
                                    // can resolve to either, so either changing must
                                    // force a fresh identity.
                                    .id("\(item.playbackProgressIdentity)-\(viewModel.showPlaybackEpisode?.playbackProgressIdentity ?? "")")

                                    // Episode content only: a Series/Season page has
                                    // no single file to download, since
                                    // `showPlaybackEpisode` isn't a stable "the
                                    // thing this page represents" the way a Movie or
                                    // Episode's `item` is. Downloading a whole show
                                    // isn't supported in v1.
                                    if isEpisodeContent {
                                        DownloadButton(item: item, client: viewModel.apiClient, userID: viewModel.currentUserID, downloadManager: appState.downloadManager)
                                    }
                                }
                            }

                            DetailTabsView(item: item, linkedTab: linkedTab)
                                .detailTabsPanel()
                                .id(DeepLinkPageAnchor.tabs)

                            // The show's, the picked season's and an episode's
                            // trailers, in that order (#34).
                            let trailers = viewModel.trailerChoices(selectedSeasonID: selectedSeasonID)
                            if !trailers.isEmpty {
                                TrailerSection(choices: trailers, viewModel: viewModel) { playbackRequest = $0 }
                                    .padding(.top, 8)
                            }
                        }
                        .padding(.horizontal)
                        // Caps metadata, Play/Download and tabs to a readable
                        // measure on regular width, leaving the hero above and
                        // the episode list below full-bleed. See
                        // `ReadableDetailColumn` for what goes wrong without it
                        // at 820pt/1180pt.
                        //
                        // Series content's lone Play button fills the column at
                        // 568pt rather than the 500pt the Movie and Episode
                        // variants leave for a `DownloadButton`: there's no
                        // second button here (see the `isEpisodeContent` gate
                        // above).
                        .readableDetailColumn()
                        // See `refreshTrigger`. Scoped to this metadata block,
                        // not the whole `ScrollView` and especially not
                        // `SeasonEpisodeList`: an identity reset here is enough
                        // to pick up a post-playback
                        // `item`/`showPlaybackEpisode` change, and anything
                        // wider only resets scroll position and re-flashes the
                        // episode list's spinner.
                        .id(refreshTrigger)

                        // Episode-only, in the same slot `MovieDetailView` uses
                        // (after the tabs, before anything pointing at other
                        // items): chapters describe the single item the hero and
                        // Play button represent, which Series/Season content
                        // doesn't have. A Series DTO carries no chapters anyway,
                        // so the gate is about intent, not correctness.
                        if isEpisodeContent, !item.chapters.isEmpty {
                            ChapterRailView(chapters: item.chapters) { chapter in
                                playbackRequest = PlaybackRequest(
                                    itemID: item.id,
                                    mediaSourceID: viewModel.preferredMediaSourceID(forPlayableItem: item.id),
                                    startSeconds: chapter.startSeconds
                                )
                            }
                            .id(DeepLinkPageAnchor.chapters)
                        }

                        if let seriesID = viewModel.seriesID, !viewModel.seasons.isEmpty {
                            SeasonEpisodeList(
                                seriesID: seriesID,
                                seasons: viewModel.seasons,
                                selectedSeasonID: $selectedSeasonID,
                                refreshToken: viewModel.episodeListRefreshToken,
                                currentEpisodeID: isEpisodeContent ? item.id : nil,
                                // A row's Play resumes a part-watched episode,
                                // so it decides as Resume would (D1, D4).
                                onPlayEpisode: { episode in
                                    pageVersionedStart = .start(
                                        episode, request: PlaybackRequest(itemID: episode.id), anchor: .row(episode.id)
                                    )
                                },
                                onSelectEpisode: { episodeID in
                                    Task {
                                        await viewModel.selectEpisode(episodeID)
                                        withAnimation { scrollProxy.scrollTo(heroAnchorID, anchor: .top) }
                                    }
                                }
                            )
                            // Each row's Play asks its own question
                            // (`versionQuestionAnchor(rowID:)`).
                            .environment(\.versionedRowHost, VersionedPlaybackHost(
                                start: $pageVersionedStart, viewModel: viewModel, play: { playbackRequest = $0 }
                            ))
                            .id(DeepLinkPageAnchor.seasons)
                        }

                        if !viewModel.collections.isEmpty {
                            MediaRailView(rail: MediaCollectionRail(
                                title: String(localized: "Included In"), items: viewModel.collections
                            ))
                        }

                        if !viewModel.similar.isEmpty {
                            MediaRailView(rail: MediaCollectionRail(
                                title: String(localized: "More Like This"), items: viewModel.similar
                            ))
                            .id(DeepLinkPageAnchor.similar)
                        }
                    }
                    .padding(.bottom, 32)
                    // A `dionysus://item` link's season and section (#406).
                    .takesDeepLinkPageCue(viewModel) { applyLink($0, proxy: scrollProxy) }
                    // `initial: true`, not `.onAppear`: this view renders as
                    // soon as `viewModel.item` is non-nil, immediately for a
                    // preloaded item, well before `load()` populates
                    // `viewModel.seasons`. `.onAppear` runs once, so it read
                    // `seasons` while still `[]`, left `selectedSeasonID` nil,
                    // and never fired again — the picker stayed unselected and
                    // `SeasonEpisodeList`'s `.task(id: selectedSeasonID)` never
                    // ran until the user chose a season by hand.
                    // `onChange(of:initial:)` re-runs whenever the answer
                    // changes, plus once up front if there already is one.
                    //
                    // Applied only while nothing is selected, so it never
                    // overrides the user's own pick. See `initialSeasonID` for
                    // which season that is.
                    .onChange(of: viewModel.initialSeasonID, initial: true) { _, initialSeasonID in
                        if selectedSeasonID == nil { selectedSeasonID = initialSeasonID }
                    }
                    // Keeps the season picker following the displayed episode.
                    // Only `AssetDetailViewModel.advanceToNextEpisodeIfCompleted()`
                    // needs it: `SeasonEpisodeList.onSelectEpisode`, the other
                    // caller of `selectEpisode(_:)`, can only pick from the
                    // already-selected season, while advancing past a season's
                    // last episode crosses a boundary. Guarded to Episode
                    // content and an actual mismatch, so it no-ops for every
                    // other `item` change.
                    // Moves the picker off a season that's gone, which only
                    // deleting it does: `AssetDetailViewModel` re-reads the
                    // season list and moves `preselectedSeasonID` to one that's
                    // left, but this selection is the view's own. Left on the
                    // deleted id, the episode list re-fetched it and showed the
                    // season as empty under the next season's name.
                    // Whether a folderless season's Delete row can show
                    // depends on its episodes; see
                    // `AssetDetailViewModel.loadSeasonDeletability(seasonID:)`.
                    // Keyed on the season list too, since the selection can
                    // land before the seasons do.
                    .task(id: [selectedSeasonID ?? ""] + viewModel.seasons.map(\.id)) {
                        guard let selectedSeasonID else { return }
                        await viewModel.loadSeasonDeletability(seasonID: selectedSeasonID)
                    }
                    .onChange(of: viewModel.seasons.map(\.id)) { _, seasonIDs in
                        guard let selected = selectedSeasonID, !seasonIDs.contains(selected) else { return }
                        selectedSeasonID = viewModel.preselectedSeasonID ?? seasonIDs.first
                    }
                    .onChange(of: viewModel.item?.id) { _, _ in
                        if isEpisodeContent, let preselectedSeasonID = viewModel.preselectedSeasonID,
                           selectedSeasonID != preselectedSeasonID {
                            selectedSeasonID = preselectedSeasonID
                        }
                    }
                }
            }
            .ignoresSafeArea(edges: .top)
            // The poster spread on a book-pose iPhone Duo; see `DetailBookSpread`.
            .detailBookSpread(
                posterURL: viewModel.item?.posterImageURL,
                backdropURL: viewModel.item.flatMap { $0.backdropImageURL ?? $0.primaryImageURL },
                logoURL: viewModel.item?.logoImageURL,
                title: viewModel.item?.railTitle ?? "",
                episodeTitle: isEpisodeContent ? viewModel.item?.name : nil,
                episodeNumberAccessibilityText: isEpisodeContent ? viewModel.item?.episodeLabelAccessibilityText : nil,
                kind: viewModel.item?.kind
            )
            // Keeps the bars legible once the hero scrolls away.
            .heroScrollEdgeScrim()
            // Trailing toolbar items float in the nav bar opposite the system
            // back button, staying pinned once the page scrolls, unlike a
            // hand-placed `.overlay` on the hero, which scrolled away with it.
            // See `HeroActionButtons`.
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HeroActionButtons(viewModel: viewModel, selectedSeasonID: selectedSeasonID)
                }
                .duoVerticalPreferred()
                // `ToolbarSpacer(.fixed)`, not just a second `ToolbarItem`: on
                // iOS 26 adjacent trailing items share one Liquid Glass capsule,
                // so delete drew as a third glyph inside the favorite/watched
                // group. The spacer is the API for forcing the break, as in
                // `CollectionGridView`'s sort/random pair — a destructive action
                // must not read as part of the metadata group.
                if #available(iOS 26.0, *) {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                // Offers Show/Season/Episode independently for Add to Playlist
                // and Delete, the latter only where the server permits it; see
                // `AssetActionsButton`.
                ToolbarItem(placement: .topBarTrailing) {
                    AssetActionsButton(
                        viewModel: viewModel,
                        downloadManager: appState.downloadManager,
                        selectedSeasonID: selectedSeasonID
                    )
                }
            }
        }
        // An episode row's Play and auto-advance ask from here (#289): the
        // list's rows aren't one anchor, and auto-advance has none.
        .versionedPlayback($pageVersionedStart, anchor: .page, viewModel: viewModel) { playbackRequest = $0 }
        // A `dionysus://play` link (#406) plays what this page's Play would.
        .playsDeepLinkCue(viewModel) { playbackRequest = $0 }
        .fullScreenCover(
            item: $playbackRequest,
            // Registered via `viewModel.track(_:)` so `AssetDetailView`'s
            // `.onDisappear` can cancel it if the user backs out first.
            onDismiss: {
                refreshTrigger = UUID()
                viewModel.track(Task {
                    await viewModel.refreshItem()
                    refreshTrigger = UUID()
                })
                // Only reached once `playbackRequest` has gone through `nil`;
                // see `pendingNextEpisode` for why `onRequestNextItem` can't
                // set it directly.
                if let pendingNextEpisode {
                    self.pendingNextEpisode = nil
                    pageVersionedStart = pendingNextEpisode
                }
            }
        ) { request in
            PlayerView(
                itemID: request.itemID, startFromBeginning: request.startFromBeginning, mediaSourceID: request.mediaSourceID,
                startSeconds: request.startSeconds,
                onPlaybackEnded: { viewModel.applyOptimisticPlaybackPosition($0) },
                onRequestNextItem: { itemID, previousVersionLabel, versionChoice in
                    pendingNextEpisode = .continuation(
                        versionChoice, request: PlaybackRequest(itemID: itemID, previousVersionLabel: previousVersionLabel)
                    )
                },
                // A pick from the player's episode list (#33) is a row's Play.
                onRequestEpisode: { episode in
                    pendingNextEpisode = .start(episode, request: PlaybackRequest(itemID: episode.id), anchor: .page)
                },
                linkOverrides: request.linkOverrides,
                trailerTitle: request.trailerTitle
            )
        }
    }

    /// Opens the season and section a link names (#406): the season by id or
    /// number, scrolled to when no section is named. Returns what the page
    /// doesn't have.
    private func applyLink(_ options: DeepLink.ItemOptions, proxy: ScrollViewProxy) -> [String] {
        guard let item = viewModel.item else { return [] }
        var notices: [String] = []
        if let season = options.season {
            if let seasonID = DeepLink.ItemOptions.seasonID(for: season, in: viewModel.seasons) {
                selectedSeasonID = seasonID
                if options.section == nil { proxy.scrollToLinkedSection(.seasons) }
            } else {
                notices.append(DeepLink.ItemOptions.missingSeasonNotice(season, isShow: viewModel.seriesID != nil))
            }
        }
        if let section = options.section {
            switch DeepLinkPageSection.target(
                for: section, item: item, showsChapters: isEpisodeContent, hasSimilar: !viewModel.similar.isEmpty
            ) {
            case .tab(let tab):
                linkedTab = LinkedDetailTab(tab: tab)
                proxy.scrollToLinkedSection(.tabs)
            case .anchor(let anchor):
                proxy.scrollToLinkedSection(anchor)
            case nil:
                notices.append(section.missingNotice)
            }
        }
        return notices
    }
}
