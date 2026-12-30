# In-Player Episode List (#33) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** While an episode plays, list the show's episodes inside the player and let the viewer jump to one, on iOS and the Apple TV.

**Architecture:** One shared view model, `PlayerEpisodeListViewModel`, builds the list: from the server while streaming, and from `DownloadStore` while playing a download (iOS only, `#if DOWNLOADS`). `PlayerViewModel` owns it, and only for a session that offers it. iOS draws it as a panel opened from an Episodes button, built like `ChapterPickerOverlay`, and hands the pick to the page through the same teardown Next Up uses. Both platforms put season tabs above the selected season's episodes, starting on the playing episode's season. The Apple TV adds `TVPanelTab.episodes` to the swipe-down panel: its season tabs are content rows numbered before the episodes (as the Audio tab numbers its offset column), they follow focus like the show page's, and the reducer emits `.selectEpisodeSeason(_:)` and `.playEpisode(id:)`. The host plays the pick in place on the same engine (`advance(to:mediaSourceID:)`), after the row-play version decision.

**Tech Stack:** Swift 6, SwiftUI, Observation, XCTest/XCUITest, XcodeGen.

**Spec:** GitHub issue #33 ("[Feature] In-player episode browsing"), body as of 2026-12-17.

## Global Constraints

- Deployment floors: iOS 18, tvOS 26.0. Build with Xcode 27.2 locally (CI uses 27.1).
- Shared code that names a Downloads type sits inside `#if DOWNLOADS`. Every `Features/**/*ViewModel.swift` compiles on tvOS, so the new view model must build there.
- A change to a shared view model ships on both platforms.
- View models take a resolved `client` and `userID`, never `AppState`.
- No identifier on a screen-root container. Select on identifiers (`A11yID`), never on labels.
- A decorative `Image(systemName:)` gets `.accessibilityHidden(true)`.
- Image sites use `MediaPlaceholderBox` with `BaseItemKind.episode.placeholderSystemImage`, never a spinner.
- Strings: literals in SwiftUI, `String(localized:)` elsewhere. Sync `Localizable.xcstrings` with an Xcode.app build in the same change. "S1:E4", titles and season names stay plain.
- The Apple TV plays the next item on the **same engine**. Never a new engine, and never `fullScreenCover`.
- Versions (#289): a pick from the list is a **row play** (`MediaVersionResolver.decision(for:isResume:)`), never a continuation. On iOS it asks once the player has closed. On the Apple TV it asks over the paused player.
- **Never quit, close or relaunch Device Hub** (Benjamin, 2026-12-17). Interact only with the Simulators inside it. Don't run anything that relaunches it, such as `set-duo-pose.sh` when it isn't already open.
- Benjamin's workflow: no `git commit` or `push` until he has seen the diff and said so. Show a screenshot of any visual change and wait before writing its journey. During review rounds run only new or changed tests. The four full suites run after his sign-off. Work stays on the Simulator: iPhone 17 (the Duo only for fold checks) and Apple TV 4K (4th generation). One Simulator booted at a time, shut down afterwards.

## Decisions to confirm before Task 1 (they differ from the issue's text)

- **D1, season tabs on both platforms (Benjamin, 2026-12-17).** When a show has more than one season, a row of season tabs sits above the episodes, opening on the playing episode's season. The whole show is still one request (`/Shows/{id}/Episodes` without `seasonId`), grouped client-side. With one season there's no tab row.
- **D2, playlists get no Episodes.** A session with a `playbackQueue` (a playlist) offers no list. A pick would leave the queue, and `loadNextUpItem` would then find nothing next. The issue only excluded non-episode playlist members.
- **D3, tab order on the Apple TV (Benjamin, 2026-12-17):** Info, Chapters, Audio, Subtitles, **Episodes**, Night.
- **D4, missing episodes** (`locationType == "Virtual"`, no file) are left out.
- **D5, a pick that answers 404** (deleted since the list loaded) shows the player's usual error for that episode. The issue says the current session should keep playing, but both hand-offs stop it before the next one loads. Checking first would cost a request on every pick for a rare case.
- **Left out:** the optional `dionysus://play/<id>?panel=episodes` link. Journeys open the panel with a tap or a Down press.

## Review Focus

1. **A pick while the version question would ask:** a two-version episode with no resume point and nothing remembered must ask, never auto-pick by label. Tests: Task 6 (TV host), Task 4 (iOS journey in `MediaVersionJourneyTests`).
2. **Picking the episode that's already playing** does nothing: no reload, no reported stop. Tests: Task 5 (`activateRow`), Task 4 (the row is disabled).
6. **Switching seasons and coming back:** the playing episode stays marked when its season is chosen again, and Down from a season that doesn't hold it lands on that season's first episode. Tests: Task 1 (`test_selectSeason_clampsAndClearsCurrentIndex`), Task 5 (`episodesDown` from a season tab).
3. **The list fails to load:** the panel says so and offers Retry, never "no episodes". Tests: Task 1 (`.failed`, then Retry reaches `.loaded`), Task 5 (the Retry row's command).
4. **A download with no other episode downloaded:** no Episodes button. Another user's downloads, incomplete downloads and ones marked for deletion never appear. Test: Task 2.
5. **The episode it leaves keeps its progress:** the outcome is recorded and the stop reported before the next one loads. Tests: Task 4 (iOS journey reads the page's progress), Task 6 (`TVPlayerHostAdvanceTests` reads the recorded outcome).

---

### Task 1: Shared episode list view model (online)

**Files:**
- Create: `DionysusPlayer/Features/Player/PlayerEpisodeListViewModel.swift`
- Test: `DionysusPlayerTests/Features/Player/PlayerEpisodeListViewModelTests.swift`
- Run `xcodegen generate` after adding files.

**Interfaces:**
- Produces:
  ```swift
  @Observable @MainActor final class PlayerEpisodeListViewModel {
      enum LoadState: Equatable { case idle, loading, loaded, failed }
      struct Section: Equatable, Identifiable { let id: String; let title: String; let episodes: [MediaItem] }
      private(set) var state: LoadState
      private(set) var sections: [Section]
      let currentEpisodeID: String
      var episodes: [MediaItem] { get }            // sections flattened, list order
      var currentIndex: Int? { get }               // index of currentEpisodeID in `episodes`
      private(set) var selectedSeasonIndex: Int     // into `sections`; set on load to the current episode's season
      var selectedEpisodes: [MediaItem] { get }    // sections[selectedSeasonIndex].episodes, [] before load
      var currentIndexInSelectedSeason: Int? { get }
      func selectSeason(at index: Int)             // clamped to sections.indices
      var hasOtherEpisodes: Bool { get }           // episodes.contains { $0.id != currentEpisodeID }
      init(client: JellyfinAPIClient, userID: String, seriesID: String, currentEpisodeID: String, images: ImageURLBuilder)
      func load() async                            // idle/failed → loading → loaded|failed; a no-op while loading or loaded
      nonisolated static func sections(from items: [MediaItem]) -> [Section]
      nonisolated static func offers(item: MediaItem, trailerTitle: String?, playbackQueue: [MediaItem]) -> Bool
  }
  ```

- [ ] **Step 1: Write the failing tests.** Build `MediaItem`s from `BaseItemDto` fixtures, following `PlayerViewModelTests`.
  - `test_sections_groupsBySeasonInServerOrder`: episodes from S1 (E1, E2) and S2 (E1) give 2 sections. Each section's `id` is its `seasonId` and its `title` its `seasonName`, and episode order is kept.
  - `test_sections_dropsVirtualEpisodes`: an item with `locationType: "Virtual"` is absent.
  - `test_sections_episodeWithoutSeasonGoesUnderEmptyTitledSection`: `seasonId == nil` gives `id: ""` and `title: ""`.
  - `test_offers_episodeOnly`: an episode with a `seriesId`, no trailer and no queue gives true. Each of these gives false: a movie, `trailerTitle: "Trailer - X"`, a non-empty `playbackQueue`, and an episode with `seriesId == nil`.
  - `test_load_selectsCurrentEpisodesSeason`: the current episode is in S2, so `selectedSeasonIndex == 1`, and `currentIndexInSelectedSeason` is its index there.
  - `test_selectSeason_clampsAndClearsCurrentIndex`: selecting S1 gives `currentIndexInSelectedSeason == nil`, and an out-of-range index is clamped.
  - `test_currentIndexAndHasOtherEpisodes`: with only the current episode, `hasOtherEpisodes == false`.
  - `test_load_failureThenRetry`: the stub client errors, so the state is `.failed` and `sections` is empty. The stub then succeeds, so after `load()` again the state is `.loaded`. Use the stub-client pattern `PlayerViewModelTests` uses.
- [ ] **Step 2: Run the tests and confirm they fail.**
  `xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:DionysusPlayerTests/PlayerEpisodeListViewModelTests`
  Expected: build failure, because `PlayerEpisodeListViewModel` doesn't exist yet.
- [ ] **Step 3: Implement.**
  - `load()` calls `client.episodes(seriesID:seasonID: nil, userID:)` with `defaultFields` (Overview and BasicSyncInfo are included), maps through `MediaItem(dto:images:)`, then `sections(from:)`.
  - Keep the file free of Downloads types. Task 2 adds them under `#if DOWNLOADS`.
- [ ] **Step 4: Run the tests again. Expected: they PASS.** Also build the `DionysusTV` scheme, since the file compiles there.
- [ ] **Step 5: Stop for Benjamin's review.**

### Task 2: Offline source (downloads, iOS)

**Files:**
- Modify: `DionysusPlayer/Features/Player/PlayerEpisodeListViewModel.swift` (a `#if DOWNLOADS` extension)
- Test: `DionysusPlayerTests/Features/Player/PlayerEpisodeListViewModelTests.swift`

**Interfaces:**
- Consumes: `DownloadedItem`, and `PlayerViewModel.offlineMediaItem(for:)`. Make it `static` internal if it's private.
- Produces:
  ```swift
  #if DOWNLOADS
  convenience init(offline current: DownloadedItem, among items: [DownloadedItem])   // state starts .loaded
  nonisolated static func downloadedEpisodes(of current: DownloadedItem, among items: [DownloadedItem]) -> [DownloadedItem]
  #endif
  ```
  `downloadedEpisodes` includes `current`. It filters with the same rule as `DownloadedNextEpisode`'s candidates: same `seriesID`, same `userID`, `kind == .episode`, `status == .completed`, `!markedForDeletion`. Specials (season 0) are allowed. Results sort by `(seasonNumber ?? .max, episodeNumber ?? .max)`. Sections are keyed by `seasonID` and titled `seasonName`, or "Season N" when the name is nil.

- [ ] **Step 1: Write the failing tests** (`DownloadTestHelpers` builds the rows).
  - `test_offline_onlyThisShowsCompletedDownloadsForThisUser`: excluded are another series, another user, `status == .downloading`, and `markedForDeletion`.
  - `test_offline_sortedBySeasonThenEpisode`
  - `test_offline_selectsCurrentDownloadsSeason`
  - `test_offline_onlyCurrentDownloaded_hasNoOtherEpisodes`: `hasOtherEpisodes == false`.
- [ ] **Step 2: Run the tests and confirm they fail.**
- [ ] **Step 3: Implement.** If `DownloadedItem` has no `seasonName`, use `String(localized: "Season \(n)")`.
- [ ] **Step 4: Run the tests again. Expected: they PASS.**
- [ ] **Step 5: Stop for Benjamin's review.**

### Task 3: `PlayerViewModel` owns the list

**Files:**
- Modify: `DionysusPlayer/Features/Player/PlayerViewModel.swift` (`start()`, beside `loadNextUpItem(for:images:)` at about line 1111; `startOffline(_:resumeSeconds:)` at about line 931)
- Test: `DionysusPlayerTests/Features/Player/PlayerViewModelTests.swift`, `PlayerViewModelOfflineTests.swift`

**Interfaces:**
- Produces: `private(set) var episodeList: PlayerEpisodeListViewModel?` on `PlayerViewModel`.
  - It's `nil` unless `PlayerEpisodeListViewModel.offers(item:trailerTitle:playbackQueue:)`.
  - Online, it's created once the item has loaded, and `load()` starts in its own task, fire-and-forget like Next Up.
  - Offline, it's `PlayerEpisodeListViewModel(offline:among: downloadStore.allItems())`, set to `nil` when `!hasOtherEpisodes`.

- [ ] **Step 1: Write the failing tests.**
  - `test_episodeList_presentForEpisode_absentForMovieAndTrailer`
  - `test_episodeList_absentWithPlaybackQueue`
  - Offline: `test_offlineEpisodeList_nilWhenNoOtherDownloadedEpisode`, and `test_offlineEpisodeList_listsDownloadedEpisodes`.
- [ ] **Step 2: Run the tests and confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests again. Expected: they PASS.**
- [ ] **Step 5: Stop for Benjamin's review.**

### Task 4: iOS panel, button and hand-off

**Files:**
- Create: `DionysusPlayer/Features/Player/EpisodeListOverlay.swift`
- Modify: `DionysusPlayer/Features/Player/PlayerControlsOverlay.swift` (the row under the scrubber, about line 1549; add `episodesButton` beside `chapterButton`)
- Modify: `DionysusPlayer/Features/Player/PlayerView.swift` (state, auto-hide guard, `tearDown`)
- Modify: `DionysusPlayer/Features/AssetDetails/ShowDetailView.swift:369` (the cover's `PlayerView`)
- Modify: `DionysusPlayer/Shared/Accessibility/AccessibilityIdentifiers.swift` (`A11yID.Player`)
- Test: `DionysusPlayerUITests/Journeys/PlayerJourneyTests.swift`, `DownloadsJourneyTests.swift`, `MediaVersionJourneyTests.swift`, `AccessibilityAuditTests.swift`; `DionysusPlayerTests/Features/Player/PlayerControlsOverlayTests.swift`

**Interfaces:**
- Consumes: `PlayerViewModel.episodeList` (Task 3).
- Produces:
  - `PlayerView.onRequestEpisode: ((MediaItem) -> Void)? = nil`.
  - `A11yID.Player.episodesButton = "player.episodes"`, `A11yID.Player.episodeList = "player.episodes.list"`, `static func episodeRow(_ id: String) -> String` (`"player.episodes.row.\(id)"`), `static func episodeSeasonTab(_ index: Int) -> String` (`"player.episodes.season.\(index)"`).
  - `EpisodeListOverlay(list: PlayerEpisodeListViewModel, isOffline: Bool, onSelect: (MediaItem) -> Void)`.

Behaviour:
- **When the button shows:** `viewModel.episodeList != nil`, and a hand-off exists for the route (`downloadedItem != nil ? onRequestNextDownload != nil : onRequestEpisode != nil`). The row under the scrubber now renders when chapters, the format label or this button is present. The button's title is "Episodes" with symbol `list.bullet.rectangle`.
- **The panel:** it reuses `ChapterPickerOverlay`'s `idealWidth`, `maxWidth`, `animation` and landscape height cap, and its estimated-height approach. It's anchored `.bottomLeading` like the chapter picker. Visibility is `@Binding isShowingEpisodeList`, owned by `PlayerView` and added to the auto-hide guard at `PlayerControlsOverlay.swift:247` and to `scheduleAutoHide()`.
  - With more than one section, a horizontally scrolling row of season capsules sits at the top, styled like `SeasonEpisodeList`'s season picker. Each has the identifier `A11yID.Player.episodeSeasonTab(index)` and `.isSelected` when chosen. Tapping one calls `selectSeason(at:)`. Below the row, only `selectedEpisodes` show.
  - Each row has an 80×45 thumb (`AsyncRemoteImage`, or `LocalFileImage` offline), `numberedEpisodeName`, then the runtime or time remaining, a watched checkmark and a progress bar.
  - The current row is marked "Playing", is disabled and carries the `.isSelected` trait.
  - The panel opens scrolled to the current row.
  - `.loading` shows the rows' placeholders. `.failed` shows "Couldn't Load Episodes" with a Retry button that calls `load()`.
  - On the iPhone Duo it follows the fold as the chapter picker does (`PlayerFoldLayout`). Check tabletop and book pose by screenshot.
- **A pick:** `PlayerView.playChosenEpisode(_ episode: MediaItem)` calls `tearDown(chosenEpisode:)`. Add that parameter (`MediaItem? = nil`). After `stop()`:
  - With a `downloadedItem`, it calls `onRequestNextDownload?(episode.id, false)`.
  - Otherwise it calls `onRequestEpisode?(episode)`.
- **`ShowDetailView`** passes `onRequestEpisode: { pendingNextEpisode = .start($0, request: PlaybackRequest(itemID: $0.id), anchor: .page) }`. That's the row-play rule, applied from the cover's existing `onDismiss`.
- **`DownloadedAssetDetailView`** needs no change: its `onRequestNextDownload` and `resolvePendingAdvance()` already play the given id.

- [ ] **Step 1: Build the views and screenshot them on the iPhone 17.** Capture portrait, landscape, a download, and the Duo in tabletop. Open the player with `Scripts/deeplink.sh 'play/<episode id>'` and the stub. **Stop and show Benjamin. Wait for his OK on the look.**
- [ ] **Step 2: Write the failing journeys.**
  - `PlayerJourneyTests.testEpisodesPanelPlaysAnotherEpisode`: open an episode's player, tap `episodesButton`, and check the current row is selected and its season tab is selected. Tap Season 2's tab and check its episodes replace Season 1's. Tap a row and check the player reopens on it (title row). Then check that, back on the page, the first episode's row shows progress.
  - `PlayerJourneyTests.testMovieHasNoEpisodesButton`
  - `DownloadsJourneyTests.testADownloadsEpisodeListShowsOnlyDownloadedEpisodes`: download two episodes of a show, play one offline, and check the list holds exactly those two. A pick plays the other offline.
  - `MediaVersionJourneyTests.testEpisodePickedInPlayerAsksForItsVersion`: in the versions scenario, a two-version pick with no resume asks once the player has closed.
  - `AccessibilityAuditTests`: audit with the panel open.
  - Unit `PlayerControlsOverlayTests`: the row's visibility rule with only the episodes button.
- [ ] **Step 3: Run those tests and confirm they fail, then implement until they pass.** Use `-testPlan UITests-Full` and `-only-testing:` for each journey.
- [ ] **Step 4: Stop for Benjamin's review.**

### Task 5: Apple TV reducer: the Episodes tab

**Files:**
- Modify: `DionysusTV/Player/TVPlayerInputModel.swift` (`TVPanelTab`, `TVPlayerCommand`, `TVPlayerContext`)
- Modify: `DionysusTV/Player/TVPlayerInputModel+Panel.swift` (`availableTabs`, `contentCount`, `defaultIndex`, `activateRow`)
- Modify: `TVPlayerContext.init(viewModel:defaults:)` (where `chapterStarts` is filled)
- Test: `DionysusTVTests/TVPlayerPanelTests.swift`, `TVPlayerContextTests.swift`, `TVPlayerFocusIDTests.swift`

**Interfaces:**
- Produces:
  - `TVPanelTab` gains `.episodes`, declared between `.subtitles` and `.night` (D3), with `id` `"episodes"` and `isList == false`.
  - `TVPlayerCommand` gains `.selectEpisodeSeason(Int)`, `.playEpisode(id: String)` and `.retryEpisodes`.
  - `TVPlayerContext` gains `var episodes: EpisodeList?`, with `struct EpisodeList: Equatable { var seasonCount: Int; var selectedSeasonIndex: Int; var ids: [String]; var currentIndex: Int?; var failed: Bool }`.
    - `seasonCount` is 0 when there's a single season, so no tab row shows.
    - `ids` holds the selected season's episodes.
    - `currentIndex` is the current episode's index within `ids`, or nil when it's in another season.
    - The whole value is `nil` when `viewModel.episodeList == nil`.
  - Rows are numbered season tabs first (`0..<seasonCount`), then episodes (`seasonCount + i`). Call `S = seasonCount`.
  - `availableTabs` drops `.episodes` when `context.episodes == nil`.
  - `contentCount(.episodes)` is `S + (failed ? 1 : ids.count)`.
  - `defaultIndex(.episodes)` is `S + (currentIndex ?? 0)`.
  - New `episodesUp`, `episodesDown` and `episodesArrow` work like `audioUp`/`audioDown`/`audioArrow`:
    - On a season tab, Left/Right moves to the neighbouring tab and returns `[.selectEpisodeSeason(newIndex)]`. The tabs follow focus, as on the show page (no Select).
    - From a season tab, Down goes to `S + (currentIndex ?? 0)` and Up goes to `.tabs`.
    - On an episode, Left/Right moves within `S..<count`.
    - From an episode, Up goes to the selected season's tab (`selectedSeasonIndex`) when `S > 0`, otherwise to `.tabs`. Down does nothing.
  - `activateRow(.episodes, i)`:
    - On a season tab (`i < S`), it returns `([], false)`.
    - When failed, it returns `([.retryEpisodes], false)`.
    - On the current episode, it returns `([], false)`.
    - Otherwise it returns `([.playEpisode(id: ids[i - S])], true)`.

- [ ] **Step 1: Write the failing tests:** each of the rules above, one test each (use `TVPlayerInputModelHarness`), plus the context snapshot from a view model with and without a list, and with one season against two.
- [ ] **Step 2: Run the tests and confirm they fail.**
  `xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusTV -testPlan TVUnitTests -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)' -only-testing:DionysusTVTests/TVPlayerPanelTests`
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests again. Expected: they PASS.**
- [ ] **Step 5: Stop for Benjamin's review.**

### Task 6: Apple TV host: play the pick in place

**Files:**
- Modify: `DionysusTV/Player/TVPlayerCommandRunner.swift` (a `playEpisode: (String) -> Void` closure; `.selectEpisodeSeason(i)` calls `viewModel.episodeList?.selectSeason(at: i)`; `.retryEpisodes` runs `Task { await viewModel.episodeList?.load() }`)
- Modify: `DionysusTV/Player/TVPlayerHostController.swift` (wire the runner at about line 301; add `playChosenEpisode(id:)`)
- Modify: `DionysusTV/Player/TVPlayerPresenter.swift:62` (wire `decideChosenVersion`)
- Test: `DionysusTVTests/TVPlayerCommandRunnerTests.swift`, `TVPlayerHostAdvanceTests.swift`

**Interfaces:**
- Consumes: `.playEpisode(id:)` (Task 5) and `PlayerViewModel.episodeList` (Task 3).
- Produces: `var decideChosenVersion: ((MediaItem) async -> MediaVersionChoice)?` on `TVPlayerHostController`. The presenter sets it to `MediaVersionResolver(...).decision(for: item, isResume: item.canResume)`.

Behaviour:
- `playChosenEpisode(id:)` looks the item up in `viewModel.episodeList?.episodes`.
- It does nothing while `isChoosingNextVersion` is set.
- Otherwise it sets the flag, awaits `decideChosenVersion`, and drops the result if the session changed or ended meanwhile (as `advanceToNextItem` does).
  - `.play` calls `advance(to:mediaSourceID:)`.
  - `.ask` calls `askVersion(for:_:)`.
- A nil `decideChosenVersion` plays the server's default (`.play(mediaSourceID: nil)`). That's only reachable in unit tests.

- [ ] **Step 1: Write the failing tests.**
  - `TVPlayerCommandRunnerTests.test_playEpisode_callsClosure`, and `test_selectEpisodeSeason_selectsOnTheList`
  - `TVPlayerHostAdvanceTests.test_chosenEpisode_oneVersion_advancesOnSameEngine`: the engine is identical before and after, and the outcome is recorded.
  - `test_chosenEpisode_twoVersionsNoResume_asks`: `decideChosenVersion` returns `.ask` and the question is presented. It must not continue by label.
  - `test_chosenEpisode_ignoredWhileChoosing`
- [ ] **Step 2: Run the tests and confirm they fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the tests again. Expected: they PASS.**
- [ ] **Step 5: Stop for Benjamin's review.**

### Task 7: Apple TV panel view and journeys

**Files:**
- Modify: `DionysusTV/Player/TVPlayerPanelView.swift`: `title` for `.episodes` is "Episodes", and the `content` switch gets an `episodes` rail modelled on `chapters` (about line 140). It uses the same `control(...)` wrapper, scroll-to-focus and the `panelRow(TVPanelTab.episodes.id, index)` identifier.
- Modify: `DionysusPlayer/Shared/Accessibility/AccessibilityIdentifiers.swift` (`A11yID.TV.Player`: `episodesFailed`)
- Test: `DionysusTVUITests/PlayerPanelJourneyTests.swift`, `AccessibilityAuditTests.swift`, `PlayerAccessibleTransportJourneyTests.swift`

Behaviour:
- Each tile is a 16:9 thumb with `TVEpisodeLogoOverlay` omitted (the show is already known), "E4 · Title" and the time remaining or runtime, plus watched and progress.
- With more than one season, a row of season capsules sits above the rail, drawn like the panel's own tabs but smaller. Each has the identifier `panelRow("episodes", i)` and is marked selected when it's the season on show. Episodes rows use `panelRow("episodes", S + i)`. Both rows fit the panel's fixed 370pt.
- The focused tile's overview shows beneath the rail, two lines at most, within the panel's fixed 370pt.
- The current tile is marked "Playing".
- Loading shows placeholder tiles. Failed shows "Couldn't Load Episodes" with a Retry tile (row 0).
- VoiceOver reads each tile as one element, label `numberedEpisodeNameAccessibilityText` and value "Watched" / "N minutes left" / "Playing".

- [ ] **Step 1: Build the panel and screenshot it on the Apple TV Simulator.** Open the player with `Scripts/deeplink.sh 'play/<episode id>' <udid>`, then Down, then move to Episodes. **Stop and show Benjamin. Wait for his OK.**
- [ ] **Step 2: Write the failing journeys.**
  - `PlayerPanelJourneyTests.testEpisodesTabPlaysAnotherEpisodeInPlace`: open the panel, move to Episodes, and check focus starts on the current episode's row (the `A11yID.TV.Player.focus` marker). Then Up to the season tabs and Right, and check Season 2's episodes show. Then Down, Right and Select, and check the title changes without the player closing.
  - `testMovieHasNoEpisodesTab`
  - `PlayerAccessibleTransportJourneyTests`: select an episode row as a button.
  - `AccessibilityAuditTests`: audit with the Episodes tab open.
- [ ] **Step 3: Run those journeys and confirm they fail, then implement until they pass.** Use `-testPlan TVUITests` and `-only-testing:` for each.
- [ ] **Step 4: Stop for Benjamin's review.**

### Task 8: Docs, strings and full suites

**Files:**
- Modify: `DionysusPlayer/Core/Playback/CLAUDE.md` (a short "Episodes" section: who offers it, the season tabs, D2, a pick is a row play, the hand-off)
- Modify: `DionysusTV/CLAUDE.md` ("The swipe-down panel" bullet: the tab list and the in-place pick)
- Modify: `TESTING.md` (the new journeys), and `README.md` (the feature list, if it lists player features)
- Modify: `DionysusPlayer/Resources/Localizable.xcstrings`

- [ ] **Step 1: Write the docs.**
- [ ] **Step 2: Sync the string catalog.** Open the project in Xcode.app, build once, and check the diff holds "Episodes", "Couldn't Load Episodes", "Playing", "Retry" and "Season %lld" if added.
- [ ] **Step 3: Run the full suites after Benjamin's sign-off.** That's `UnitTests`, `UITests-Full`, `TVUnitTests` and `TVUITests`. Expected: they all pass.
- [ ] **Step 4: Commit once he approves, then open a PR to `develop`** whose body is "Closes #33" plus tight bullets.
