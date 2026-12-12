# Person Page (#18) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Cast & Crew entries on live detail pages open a person page (portrait, name, life line, bio, then Movies and Shows rails captioned with the person's role) on iOS and the Apple TV, plus a `dionysus://person/<id>` link.

**Architecture:** One shared `PersonViewModel` (`Features/Person/`, compiled into tvOS by the `**/*ViewModel.swift` include) over pure credit/life-line builders; a new `AppRoute.person` case; `PersonDetailView` on iOS and `TVPersonPage` on the Apple TV, both built from the existing rails and tiles with an optional per-tile caption.

**Tech Stack:** Swift 6, SwiftUI, XCTest/XCUITest, XcodeGen, the in-process UI-test stub server.

**Spec:** `docs/superpowers/specs/2026-12-11-person-page-design.md` (approved by Benjamin, 2026-12-11).

## Global Constraints

- iOS floor 18, tvOS floor 26.0; builds with Xcode 27.2 locally, 27.1 in CI.
- **No `git commit` or push without Benjamin's sign-off on the diff** (standing rule). Tasks end at a checkpoint, not a commit. During review rounds run only new/changed tests; the four full suites run after sign-off, before the commit.
- **Show a look before testing it**: at each UI checkpoint, screenshot the page on the Simulator (iPhone 17; Apple TV 4K 4th gen, tvOS 27.2) and wait for Benjamin. One Simulator booted at a time, shut down after.
- Regenerate the project (`xcodegen generate`) whenever files are added.
- Shared code must compile on tvOS: no Downloads type outside `#if DOWNLOADS`.
- View models take a resolved `client` and `userID`, never `AppState`.
- User-facing strings: plain literals in SwiftUI `Text`/`Button`, `String(localized:)` elsewhere; names, titles, roles from the server and Jellyfin's crew `Type` stay plain. Sync `Localizable.xcstrings` by an Xcode.app build (Cmd+B) in the same change.
- Never select on an accessibility label in UI tests; never put an identifier on a screen-root container; decorative `Image(systemName:)` gets `.accessibilityHidden(true)`.
- `MediaItem`/`BaseItemDto` equality stays structural.
- Dates from Jellyfin are midnight UTC: format birth/death dates in UTC.
- Copy, verbatim: "Born {date} (Age {n})" (living only), "Died {date}", "{birth} – {death}", parts joined by " · "; "as {character}"; "Actor"; "{n} episode(s)" (catalog plural: "1 episode", "9 episodes"); "Nothing with {name} in your library."; "This Person Can't Be Found"; bio toggle "More" / "Less".

## Review Focus

1. **A birthday west of UTC** (e.g. America/Los_Angeles) must show the server's date, not the day before → `PersonLifeLineTests.test_formatsInUTC` (Task 2).
2. **Duplicate birthplaces** (`ProductionLocations` came back as `["New York City, New York, United States", "New York City, New York, USA"]` on SavareseHillFlix) show only the first → `test_usesFirstPlaceOnly` (Task 2).
3. **A death date with no birth date** reads "Died …", never "– 5 May 2020" → `test_deathOnly` (Task 2).
4. **An episode credit whose episode has no `SeriesId`** is skipped, not a crash or an empty tile → `test_episodeWithoutSeriesIsSkipped` (Task 2).
5. **A title with no year or no matching People entry** shows the role alone or the year alone, never " · " dangling → `PersonCreditsTests.test_captionWithoutYear` / `test_captionWithoutRole` (Task 2).

---

### Task 1: Data plumbing (DTO, API, CastMember)

**Files:**
- Modify: `DionysusPlayer/Core/Networking/JellyfinModels.swift` (`BaseItemDto`: add `var productionLocations: [String]?`)
- Modify: `DionysusPlayer/Core/Networking/JellyfinAPIClient.swift` (`items(...)`: add `personIDs: [String] = []` → `PersonIds` comma-joined, and `ids: [String] = []` → `Ids` comma-joined, both after `personTypes`)
- Modify: `DionysusPlayer/Core/Models/MediaItem.swift` (`CastMember`: add `var personID: String? = nil`; `MediaItem.cast` sets it to `person.id`)
- Test: `DionysusPlayerTests/Core/Networking/JellyfinAPIClientTests.swift`, `DionysusPlayerTests/Core/Models/MediaItemTests.swift` (or the existing file covering `cast`; grep `\.cast` in `DionysusPlayerTests/Core/Models`)

**Interfaces:**
- Produces: `BaseItemDto.productionLocations: [String]?`; `JellyfinAPIClient.items(..., personIDs: [String] = [], ids: [String] = [], ...)`; `CastMember.personID: String?` (nil from `DownloadedDetailTabsView`, which is left untouched).

- [ ] **Step 1: Write the failing tests**
  - `test_items_sendsPersonIdsAndIds`: call `items(userID: "u", personIDs: ["p1"], ids: ["s1","s2"])`; assert the request's query has `PersonIds=p1` and `Ids=s1,s2`.
  - `test_cast_carriesPersonID`: a `MediaItem` whose dto has people `[BaseItemPerson(id: "p1", name: "A", role: "X", type: "Actor"), BaseItemPerson(id: "p1", name: "A", type: "Director")]` → `cast.map(\.personID) == ["p1","p1"]` and `cast.map(\.id) == ["p1-0","p1-1"]`.
  - `test_decodesProductionLocations`: decoding `{"Id":"p","Name":"A","Type":"Person","ProductionLocations":["Santiago, Chile"]}` gives `["Santiago, Chile"]`.
- [ ] **Step 2: Run and see them fail** — `xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:DionysusPlayerTests/JellyfinAPIClientTests -only-testing:DionysusPlayerTests/<cast test class>` → compile failure / FAIL.
- [ ] **Step 3: Implement** the three changes above. Add `case person = "Person"` to `BaseItemKind` (`JellyfinModels.swift`; today a person decodes as `.unknown`) and fix any exhaustive `switch` the compiler flags on both schemes.
- [ ] **Step 4: Run** the same command → PASS. Also build `DionysusTV` (`xcodebuild build -scheme DionysusTV -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)'`) → succeeds.

### Task 2: Pure builders: role captions, roll-up, life line

**Files:**
- Create: `DionysusPlayer/Features/Person/PersonCredits.swift`
- Create: `DionysusPlayer/Features/Person/PersonLifeLine.swift`
- Modify: `project.yml` only if the tvOS target's `includes` doesn't already pick these up: it includes `Features/**/*ViewModel.swift` only, so **add `"Person/PersonCredits.swift"` and `"Person/PersonLifeLine.swift"` to the DionysusTV target's `DionysusPlayer/Features` `includes`** (beside `"Home/DynamicRailCandidate.swift"`) (and the Top Shelf's not at all).
- Test: `DionysusPlayerTests/Features/Person/PersonCreditsTests.swift`, `DionysusPlayerTests/Features/Person/PersonLifeLineTests.swift` (both reused by `DionysusTVTests` as the shared tests are; check `project.yml`'s DionysusTVTests sources and add the folder if needed)

**Interfaces:**
- Produces:
  ```swift
  struct PersonCredit: Identifiable, Equatable {
      let item: MediaItem
      let role: String?          // "as Jo March", "Director, Writer", "as Ellie · 9 episodes"
      var id: String { item.id }
      var caption: String?        // "<year> · <role>", either alone, nil when both missing
  }
  enum PersonCredits {
      /// direct: Movie+Series credited to the person (Fields=People);
      /// episodes: Episode credits (Fields=People); series: shows fetched by id for episodes whose show isn't in `direct`.
      static func build(personID: String, direct: [BaseItemDto], episodes: [BaseItemDto], series: [BaseItemDto],
                        images: ImageURLBuilder) -> (movies: [PersonCredit], shows: [PersonCredit])
      static func role(personID: String, people: [BaseItemPerson]) -> String?
  }
  enum PersonLifeLine {
      static func text(birth: Date?, death: Date?, place: [String]?, locale: Locale = .current) -> String?
  }
  ```
- Role rules (spec "Roles"): entries whose `id == personID`, in server order, duplicates dropped; `Actor`/`GuestStar` with a non-empty `role` → "as {role}"; actor without → "Actor"; others → their `type` verbatim; joined ", ". Rolled-up show: distinct roles across its episodes, then " · {n} episode(s)"; a show in `direct` takes its own role then appends episode roles it lacks (no count). Movies then shows each sorted by `premiereDate` (fallback `productionYear`) descending, then name; a title appears once.
- Life line (spec "Life line"): `Date.FormatStyle(date: .long, time: .omitted)` with `timeZone = UTC`, `locale`; first `place` only.

- [ ] **Step 1: Write the failing tests** (`locale: Locale(identifier: "en_GB")` throughout):
  - LifeLine: `test_bornWithPlace` → "Born 2 April 1975 · Santiago, Chile"; `test_birthAndDeath` → "2 April 1925 – 5 May 2020 · Santiago, Chile"; `test_deathOnly` → "Died 5 May 2020"; `test_placeOnly` → "Santiago, Chile"; `test_nothing` → nil; `test_usesFirstPlaceOnly` (two places → first); `test_formatsInUTC`: with `NSTimeZone.default = America/Los_Angeles` restored in tearDown, birth `1963-01-12T00:00:00Z` → "Born 12 January 1963".
  - Credits: `test_actorWithCharacter` → role "as Jo March"; `test_actorWithoutCharacter` → "Actor"; `test_crewUsesType` → "Director"; `test_severalCreditsJoinedInServerOrder` (Director, Writer, Actor "Jo") → "Director, Writer, as Jo"; `test_duplicateCreditsDropped`; `test_splitsMoviesAndShows`; `test_newestFirst`; `test_episodeRollUp` (3 episodes of `s1`, roles "Ellie" ×3, `series: [s1]`) → one show, role "as Ellie · 3 episodes"; `test_singleEpisodeSingular` → "… · 1 episode"; `test_directShowPlusEpisodeRoles` (show credited "Producer", episode as "Ellie") → one show, "Producer, as Ellie", no count; `test_episodeWithoutSeriesIsSkipped`; `test_captionWithoutYear` → caption == role; `test_captionWithoutRole` (person not in People) → caption "2019".
- [ ] **Step 2: Run and see them fail** (`-only-testing:DionysusPlayerTests/PersonCreditsTests -only-testing:DionysusPlayerTests/PersonLifeLineTests`).
- [ ] **Step 3: Implement** both files to the interfaces above.
- [ ] **Step 4: Run** → PASS; `xcodegen generate` first if files were added.

### Task 3: PersonViewModel

**Files:**
- Create: `DionysusPlayer/Features/Person/PersonViewModel.swift`
- Test: `DionysusPlayerTests/Features/Person/PersonViewModelTests.swift` (MockURLProtocol harness as in `AssetDetailViewModelTests`)

**Interfaces:**
- Consumes: Task 1's `items(personIDs:ids:)`, `item(userID:itemID:fields:)`; Task 2's builders.
- Produces:
  ```swift
  @Observable @MainActor final class PersonViewModel {
      enum LoadState: Equatable { case idle, loading, loaded, failed(String), notFound }
      init(client: JellyfinAPIClient, userID: String, personID: String, preloaded: CastMember?)
      private(set) var loadState: LoadState
      private(set) var name: String            // preloaded name until loaded
      private(set) var portraitURL: URL?       // preloaded imageURL until loaded; maxWidth 600
      private(set) var lifeLine: String?
      private(set) var bio: String?            // nil when empty/whitespace
      private(set) var movies: [PersonCredit]
      private(set) var shows: [PersonCredit]
      func loadIfNeeded() async                // tvOS-safe: runs in its own Task, as AssetDetailViewModel.loadIfNeeded
      func load() async
      func refresh() async                     // credits only, no spinner, keeps content on failure
  }
  ```
- Requests: person `item(userID:itemID: personID, fields: "Overview,ProductionLocations")`; concurrently `items(personIDs: [id], includeItemTypes: ["Movie","Series"], sortBy: "PremiereDate,ProductionYear,SortName", sortOrder: "Descending", fields: defaultFields + ",People")` and the same with `["Episode"]`; then, if any episode's `seriesId` isn't among direct Series, `items(ids: missing, includeItemTypes: ["Series"], fields: defaultFields)`. Person 404 → `.notFound` (no other fetch result shown); person other error or either credits query failing → `.failed(message)`; roll-up query failing → those shows dropped, page loaded.

- [ ] **Step 1: Write the failing tests**: `test_load_fillsHeaderAndRails`; `test_load_rollsUpEpisodesWithOneSeriesFetch` (asserts the `Ids` request lists only the missing show); `test_load_noRollUpFetchWhenNoEpisodes` (XCTFail on an `Ids` request); `test_load_personNotFound` (404 → `.notFound`); `test_load_creditsFailure_fails`; `test_load_rollUpFailure_keepsTheRest`; `test_refresh_keepsContentOnFailure`; `test_emptyBioIsNil` (`"  \n"` → nil); `test_preloadedHeaderBeforeLoad` (name/portrait from `CastMember`).
- [ ] **Step 2: Run, see them fail. Step 3: Implement. Step 4: Run → PASS**, and build `DionysusTV` (the view model compiles there).

### Task 4: Stub server people (shared by both apps' journeys)

**Files:**
- Modify: `DionysusPlayer/Core/UITestSupport/UITestFixtureLibrary.swift`: `static let people: [BaseItemDto]` for the five fixture names (`person-mara-ellis` … ids as `cast(seed:)` builds them), type `.person`; **Mara Ellis** gets overview "Mara Ellis is a fixture actor with a biography long enough to be cut at four lines. …" (≥ 600 characters), `premiereDate` 1975-04-02, `productionLocations ["Santiago, Chile"]`, primary tag; **Peter Vance** gets nothing but a name. Add `people` to `allItems` (not to `browsableItems`). Give one fixture episode a `GuestStar` credit for `person-mara-ellis` whose series doesn't credit her.
- Modify: `DionysusPlayer/Core/UITestSupport/UITestStubURLProtocol.swift` `items(matching:)`: filter `PersonIds` (any person id in `people`) and `Ids` (id in list), beside the existing `Person` filter.

**Interfaces:** Produces fixture ids `person-mara-ellis` (bio, dates, place, movie + rolled-up show credits) and `person-peter-vance` (no bio, no dates); unknown person ids 404 through the existing unrouted path.

- [ ] **Step 1:** Add a case to the stub's existing unit coverage (`DionysusPlayerTests/Core/UITestSupport/`): `PersonIds=person-mara-ellis&IncludeItemTypes=Movie,Series` returns only titles whose people include her; `Ids=a,b` returns exactly those. Run → FAIL. **Step 2:** implement. **Step 3:** run → PASS.

### Task 5: Tile captions (both platforms)

**Files:**
- Modify: `DionysusPlayer/Shared/Components/PosterCard.swift` (`PosterCard`, `MediaCardLabel`: `var subtitleOverride: String? = nil`; shown in place of `item.railSubtitle`; accessibility label `"\(item.railTitle), \(override)"` when set)
- (`LandscapeMediaCard` is in the same file: same parameter)
- Modify: `DionysusPlayer/Features/Home/MediaRailView.swift` (`var subtitleOverrides: [String: String] = [:]`, keyed by item id, passed to each card)
- Modify: `DionysusTV/Browse/Tiles/TVTileShape.swift` (`TVShapedTile.subtitleOverride: String? = nil`), `TVPosterTile.swift` (same, into `TVTileCaptionText` and the label), landscape: pass as `subtitle` and `accessibilityLabel`.

**Interfaces:** Produces `MediaRailView(rail:subtitleOverrides:)`, `TVShapedTile(..., subtitleOverride:)`. Every existing caller compiles unchanged.

- [ ] **Step 1:** Extend `TVTileCaptionTests` (tvOS) with `test_subtitleOverrideReplacesRailSubtitle` if that file tests caption text; otherwise covered by Task 6/7 journeys (caption read by identifier `A11yID.Person.tile(id)`'s value — see Task 6). **Step 2:** implement. **Step 3:** run the existing `HomeJourneyTests` subset that reads card labels (`-only-testing:DionysusPlayerUITests/HomeJourneyTests`) → still PASS.

### Task 6: iOS person page, route and cast links

**Files:**
- Modify: `DionysusPlayer/Shared/Navigation/AppRoute.swift` (`case person(personID: String, preloaded: CastMember? = nil)`; `CastMember` must be `Hashable`, which it is)
- Modify: `DionysusPlayer/Shared/Navigation/AppRouteDestinationView.swift` (key `.person` by `personID`; build `PersonDetailView` with the same client/userID resolution as `.assetDetail`)
- Create: `DionysusPlayer/Features/Person/PersonDetailView.swift`
- Modify: `DionysusPlayer/Features/AssetDetails/Components/CastCrewGridView.swift` (card in a `NavigationLink(value: AppRoute.person(personID:preloaded:))` when `person.personID != nil`, wrapped in a `ZStack` as `PosterCard` is, plain otherwise; button trait only when linked)
- Modify: `DionysusPlayer/Shared/Accessibility/AccessibilityIdentifiers.swift` (`enum Person { header, portrait, name, lifeLine, bio, bioToggle, moviesRail, showsRail, empty, notFound; static func tile(_ id: String) }`)
- Modify: `DionysusTV/Browse/TVMainView.swift` `pushedPage`'s `default:` comment only if the new case falls into it before Task 7 (it will render `EmptyView` until then; acceptable mid-plan, never shipped so)
- Test: `DionysusPlayerUITests/PersonJourneyTests.swift` (new, full plan only), `DionysusPlayerUITests/AccessibilityAuditTests.swift` (add the page)

**Interfaces:** Consumes Tasks 3–5. Layout per spec "iOS" (compact: centred column, 160pt portrait circle, `.largeTitle` name, `.subheadline` secondary life line, bio `.body` 4 lines with More/Less shown only when truncated — measure with `ViewThatFits` or a hidden full-height comparison; regular width: header side by side capped at a readable width; Duo held wide with a portrait: the `DetailBookSpreadLayout` split, portrait on the leading page — reuse `DetailBookSpread` if its parameters fit a person (poster URL, title), else a sibling modifier in the same file; no portrait → no spread). Rails: `MediaRailView(rail: MediaCollectionRail(title: String(localized: "Movies"), items: movies.map(\.item)), subtitleOverrides: …)` then "Shows". No credits → `Text("Nothing with \(name) in your library.")`. `.notFound` → the detail pages' not-found view with "This Person Can't Be Found". Listens to `ForegroundRefreshBroadcaster.shared.token` → `refresh()`, as `CollectionGridView` does. Inline navigation title = name.

- [ ] **Step 1: Build and screenshot** Mara Ellis's page (stub, `Scripts/deeplink.sh` not yet available — reach it via a movie's Cast & Crew tab) in compact, iPad (regular) and the Duo held wide if Benjamin wants the Duo checked now. **Checkpoint: wait for Benjamin's look sign-off.**
- [ ] **Step 2: Write the journeys** (`PersonJourneyTests`): `test_castCard_opensPersonPage_withBioAndRails` (tap `A11yID.AssetDetail.castMember("person-mara-ellis-0")` → `Person.name` exists, `Person.bio` exists, `Person.moviesRail` and `Person.showsRail` exist; the rolled-up show's tile value contains "1 episode"); `test_personPage_tileOpensTitle`; `test_personWithoutBio_showsNoBio` (Peter Vance → no `Person.bio`, no `Person.bioToggle`); `test_bioMore_expands` (toggle exists for Mara, tap, label value changes); `test_downloadedTitle_castIsNotTappable` (in `DownloadsJourneyTests` or here: a downloaded title's cast card lacks the button trait and tapping pushes nothing). Audit: add Mara's page to `AccessibilityAuditTests`.
- [ ] **Step 3: Run** `-only-testing:DionysusPlayerUITests/PersonJourneyTests -only-testing:DionysusPlayerUITests/AccessibilityAuditTests/<new test>` → PASS (they fail first if run before the view exists; run once with `CastCrewGridView`'s link removed to confirm the first journey fails).
- [ ] **Step 4: Add** the new journeys to `TestPlans/UITests-Full` only (not Smoke).

### Task 7: Apple TV person page

**Files:**
- Create: `DionysusTV/Browse/Person/TVPersonPage.swift`
- Modify: `DionysusTV/Browse/TVMainView.swift` (`open(_:)`: `.person` makes a `PersonViewModel` kept per path entry in a `personModels` dictionary as `detailModels`; `pushedPage`: `.person` → `TVPersonPage`; `TVPageKeepAlive` needs nothing new)
- Modify: `DionysusTV/Browse/Detail/TVCastRail.swift` (`@Environment(\.tvOpenRoute)`; Button action `open(.person(personID:preloaded:))` when `member.personID != nil`; drop `.accessibilityRemoveTraits(.isButton)`; update the doc comment)
- Modify: `AccessibilityIdentifiers.swift` (`A11yID.TV.Person { header, bioPage, moviesHeading/Group/Row, showsHeading/Group/Row, empty; static func tile(_:) }`)
- Test: `DionysusTVUITests/PersonJourneyTests.swift`, `DionysusTVUITests/AccessibilityAuditTests.swift`

**Interfaces:** Consumes Tasks 3–5 and `tvOpenRoute`. Layout per spec "Apple TV": `TVPageScaffold`, no backdrop; portrait ~300pt circle left; the text block is one focusable `Button` (identifier `TV.Person.header`, label name, value life line + bio) claiming focus on arrival with `tvClaimsFocus`; with a bio its Select opens a full-screen cover of `TVTextPageView` over the bio split into paragraphs on blank lines (`TV.Person.bioPage`); rails `TVRail` + `TVShapedTile(..., subtitleOverride: credit.caption)` → `open(.assetDetail(itemID:preloadedItem:))`, focus ids `movie.<id>`/`show.<id>`, remembered focus through the shell's binding; `tvMenuReturnsToLanding` back to the header; empty text under the header when no credits; loading → `TVDetailLoading`, not found → `TVDetailEmptyMessage` with "This Person Can't Be Found". Refresh on coming back on show and on `ForegroundRefreshBroadcaster`, as detail pages do.

- [ ] **Step 1: Build and screenshot** on the Apple TV Simulator (header focused; Down to Movies). **Checkpoint: wait for Benjamin's look sign-off.**
- [ ] **Step 2: Write the journeys**: `test_castTile_opensPersonPage_headerFocused`; `test_header_select_opensFullBio_menuCloses`; `test_down_toTile_select_opensTitle_menuMenu_returnsToCastTile`; `test_personWithoutBio_headerStillFocusable`. Audit: Mara's page.
- [ ] **Step 3: Run** `xcodebuild test -scheme DionysusTV -testPlan TVUITests -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)' -only-testing:DionysusTVUITests/PersonJourneyTests` → PASS (confirm the first fails with the cast action removed).

### Task 8: `dionysus://person/<id>`

**Files:**
- Modify: `DionysusPlayer/Core/DeepLinks/DeepLink.swift` (`Destination.person(id: String)`; parse host `"person"` with `singleID(path)`; build in `url`)
- Modify: `DionysusPlayer/Shared/Navigation/DeepLinkNavigation.swift` (`.person(let id)` → `DeepLinkNavigation(tab: .home, homePath: [.person(personID: id)])`; offline needs nothing special: the page shows its own failure)
- Modify: `DionysusTV/Browse/TVMainView.swift` (`apply`: `.person(let id)` → after the same `canFinish` waits as `.item`, `open(.person(personID: id))` with no prefetch; add `.person` to `applyPlace`'s exhaustive `case .item, .play, .serverSetup: break` list)
- Modify: any other exhaustive switch over `Destination` the compiler flags (Top Shelf extension compiles `DeepLink.swift`: it must still build)
- Modify: `TESTING.md` link table: row `| \`person/<id>\` | The person's page, pushed on Home. An unknown id shows "This Person Can't Be Found" |`
- Test: `DionysusPlayerTests/Core/DeepLinks/DeepLinkTests.swift`, `DeepLinkRouterTests.swift` or the `DeepLinkNavigation` tests; journeys in `DionysusPlayerUITests/DeepLinkPlacesJourneyTests.swift` and `DionysusTVUITests/DeepLinkPlacesJourneyTests.swift` (or the TV equivalent; grep `library/` in `DionysusTVUITests`)

- [ ] **Step 1: Failing tests**: `test_parsesPersonLink` (`dionysus://person/p1` → `.person(id: "p1")`); `test_personLinkRoundTrips` (`url` then parse); `test_personLinkWithoutID_isNil`; navigation plan `test_personLink_pushesPersonOnHome`. Journeys `test_personLink_opensPage` (both apps) and iOS `test_unknownPersonLink_showsNotFound`. **Step 2:** run → FAIL. **Step 3:** implement. **Step 4:** run → PASS; build `DionysusTV` (incl. Top Shelf).

### Task 9: Docs, strings, full runs

**Files:** root `CLAUDE.md` (a short "Person page (#18)" section: the `personID`-nil rule for downloads; the episode roll-up and why; captions; the UTC date rule), `DionysusTV/CLAUDE.md` ("Cast tiles take focus though Select does nothing" → opens the person page; header-always-focusable rule), `README.md` if it lists features, `Localizable.xcstrings`.

- [ ] **Step 1:** Edit the docs. **Step 2:** Sync the catalog (open in Xcode.app, Cmd+B; `automate-xcstrings-catalog-sync` memory has the watcher) and check every new string from Global Constraints is present, plural variants for "episode". **Step 3: Checkpoint**: summarise the whole diff and screenshots for Benjamin. **Step 4 (after his sign-off):** run the four suites — `UnitTests`, `UITests-Full` (iPhone 17), `TVUnitTests`, `TVUITests` — and report results; commit only when he says so.

### Task 10: Ponytail review (Benjamin, 2026-12-11)

- [ ] **Step 1:** Run the `ponytail:ponytail-review` skill over the whole branch diff against `develop`.
- [ ] **Step 2:** Fix what it finds that holds up (re-running only the tests the fixes touch), list anything declined with the reason, and report to Benjamin for sign-off before any commit.
