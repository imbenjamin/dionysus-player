# Decades Rails on Home Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Home's dynamic rails gain "90s Movies"/"00s Shows"-style decade rails, discovered from `/Years`, shuffled in with the genre, studio, actor and director rails on iOS and the Apple TV.

**Architecture:** A new `DynamicRailCandidate.decade(kind:startYear:)` case. `HomeViewModel.loadDynamicRailCandidates()` adds two `/Years` discovery calls (Movie, Series), groups years into decades, and appends them to the one shuffled pool; `loadMoreDynamicRails()` fetches a decade's items with `Years=` (ten years). See All presets the grid's existing Decade facet through `CollectionQuery.initialDecade`.

**Tech Stack:** Swift, SwiftUI, XCTest/XCUITest, the in-process UI-test stub server (`UITestStubURLProtocol`).

**Spec:** `docs/superpowers/specs/2026-12-12-decades-rails-design.md`

## Global Constraints

- Titles: two digits for the 1930s through the 2020s ("90s Movies", "00s Shows", "20s Shows"); four digits before 1930 ("1920s Movies"). Shows read "Shows", movies "Movies". Unlocalized interpolation, like the other `railTitle`s.
- A title's decade is `(ProductionYear / 10) * 10` (`MediaItem.decade`'s rule); no weighting between decades.
- `/Years` is best-effort like the other five discovery calls: a failure sets `dynamicRailCandidatesFailed`, never drops other rails.
- Same fetch rules as every candidate: `SortBy=Random` then `SortName` fallback, `limit: 16`, `minimumDynamicRailItemCount` (5).
- Shared view model: the change ships on iOS and the Apple TV (`DionysusTV/CLAUDE.md` before touching TV files).
- No commit without Benjamin's sign-off: tasks stage their work; one commit at the end once he has reviewed.
- Regenerate the project (`xcodegen generate`) only if a source file is added (none planned).

## Review Focus

1. **A `/Years` entry whose `Name` isn't a number** (or is empty): skipped, using `ProductionYear` when present; never crashes or makes a "0s" rail. Test in Task 2.
2. **Two years in one decade** (1994, 1998): one candidate, not two. Test in Task 2.
3. **Existing `HomeViewModelTests` handlers `XCTFail` on unknown paths**: every handler listing `"/Studios", "/Persons"` must also answer `/Years` (empty), or the suite fails or flips `dynamicRailCandidatesFailed`. Task 2.
4. **See All identifier collision on iOS**: a 2010s movies rail's See All would share `"<moviesLib>.Movie"` with Recently Added Movies; `identifierKey` gains a decade suffix. Task 1.
5. **`thinDynamicRails` journey expects one rail**: the stub's `/Years` answers `[]` in that scenario. Task 3.

---

### Task 1: The decade candidate and its See All

**Files:**
- Modify: `DionysusPlayer/Features/Home/DynamicRailCandidate.swift`
- Modify: `DionysusPlayer/Core/Models/CollectionQuery.swift`
- Modify: `DionysusPlayer/Features/Collection/CollectionGridViewModel.swift` (`init`, line ~137)
- Modify: `DionysusPlayer/Shared/Accessibility/CollectionQuery+AccessibilityIdentifier.swift`
- Test: `DionysusPlayerTests/Features/Home/DynamicRailCandidateTests.swift`, the existing `CollectionGridViewModel` tests file

**Interfaces:**
- Produces: `case decade(kind: BaseItemKind, startYear: Int)` (kind is `.movie` or `.series`); `static func decades(fromYears: [BaseItemDto]) -> [Int]` on `DynamicRailCandidate` (sorted, distinct decade start years); `CollectionQuery.initialDecade: Int? = nil`.

- [ ] **Step 1: Write the failing tests**

```swift
func test_railTitle_decades() {
    XCTAssertEqual(DynamicRailCandidate.decade(kind: .movie, startYear: 1990).railTitle, "90s Movies")
    XCTAssertEqual(DynamicRailCandidate.decade(kind: .series, startYear: 2000).railTitle, "00s Shows")
    XCTAssertEqual(DynamicRailCandidate.decade(kind: .series, startYear: 2020).railTitle, "20s Shows")
    XCTAssertEqual(DynamicRailCandidate.decade(kind: .movie, startYear: 1930).railTitle, "30s Movies")
    XCTAssertEqual(DynamicRailCandidate.decade(kind: .movie, startYear: 1920).railTitle, "1920s Movies")
}

func test_seeAllQuery_movieDecade_presetsTheDecade() {
    let query = DynamicRailCandidate.decade(kind: .movie, startYear: 2010)
        .seeAllQuery(moviesLibraryID: "lib-movies", showsLibraryID: "lib-shows")
    XCTAssertEqual(query?.title, "Movies")
    XCTAssertEqual(query?.parentID, "lib-movies")
    XCTAssertEqual(query?.includeItemTypes, ["Movie"])
    XCTAssertEqual(query?.initialDecade, 2010)
    XCTAssertEqual(query?.identifierKey, "lib-movies.Movie.decade-2010")
}

func test_decadesFromYears_groupsDistinctDecades_andSkipsNonYears() {
    let years = ["1994", "1998", "2016", "abc", ""].enumerated().map {
        BaseItemDto(id: "y\($0.offset)", name: $0.element, type: .unknown)
    }
    XCTAssertEqual(DynamicRailCandidate.decades(fromYears: years), [1990, 2010])
}
```

Plus, in the grid view model's tests: a `CollectionQuery(… initialDecade: 2010)` starts with `selectedDecade == 2010`, as `initialGenre` does for `selectedGenre`.

- [ ] **Step 2: Run them, expect compile failure**

Run: `xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:DionysusPlayerTests/DynamicRailCandidateTests`
Expected: build fails, `decade` / `initialDecade` undefined.

- [ ] **Step 3: Implement**

`railTitle`: `startYear < 1930 ? "\(startYear)s" : String(format: "%02ds", startYear % 100)`, then " Movies"/" Shows". `seeAllQuery` mirrors `.genre` with `initialDecade: startYear`. `decades(fromYears:)` reads `Int(name)`, else `productionYear`, keeps values > 0. `identifierKey` appends `".decade-\(initialDecade)"` only when set (other keys unchanged). Grid `init` seeds `selectedDecade = query.initialDecade`. Extend the type's doc comment with a line on why years come from `/Years`.

- [ ] **Step 4: Run the tests, expect PASS** (same command, plus the grid view model's test class).

- [ ] **Step 5: Stage** `git add` the files above.

### Task 2: Discovery and fetching in the client and `HomeViewModel`

**Files:**
- Modify: `DionysusPlayer/Core/Networking/JellyfinAPIClient.swift` (beside `genres`/`studios`, and `items(...)` at line ~281)
- Modify: `DionysusPlayer/Features/Home/HomeViewModel.swift` (`loadDynamicRailCandidates`, `loadMoreDynamicRails`' `fetchCandidateItems`)
- Test: `DionysusPlayerTests/Core/Networking/JellyfinAPIClientTests.swift`, `DionysusPlayerTests/Features/Home/HomeViewModelTests.swift`

**Interfaces:**
- Consumes: Task 1's `.decade` case and `decades(fromYears:)`.
- Produces: `func years(userID: String, includeItemTypes: [String]) async throws -> BaseItemDtoQueryResult` (`GET /Years`, `userId`, `IncludeItemTypes`, `Recursive=true`); `items(…, years: [Int] = [], …)` sending `Years` comma-delimited.

- [ ] **Step 0: Check `/Years` on the local 12.4 server** (`jellyfin-test-server` memory for address and token): `curl '<server>/Years?userId=<id>&IncludeItemTypes=Movie&Recursive=true' -H 'Authorization: MediaBrowser Token="<token>"'`. Expected: `Items` whose `Name` is a year string. If the shape differs, adjust `decades(fromYears:)` and its test before going on.

- [ ] **Step 1: Write the failing tests**

- `test_years_requestsExpectedPathAndScopesByIncludeItemTypes`, shaped like `test_studios_…`: path `/Years`, `userId == "user-1"`, `IncludeItemTypes == "Movie"`, `Recursive == "true"`.
- `test_items_sendsYearsCommaDelimited`: `items(userID:, years: [1990, 1991])` sends `Years == "1990,1991"`.
- `test_load_addsDecadeRails_perKind_withTheDecadesYears`: identity shuffle; `/Years` answers `["1994", "1998"]` for Movie and `["2003"]` for Series; `/Items` answers five items when `Years == "1990,…,1999"` with `IncludeItemTypes == "Movie"`, and when `Years == "2000,…,2009"` with `Series`. Assert dynamic rail titles `["90s Movies", "00s Shows"]` (no other candidates stubbed) and that exactly one `/Items` request carried the 1990s years.
- `test_load_failedYears_keepsOtherRails_andSetsFailedFlag`: `/Years` throws for Movie; a genre rail still appears and `dynamicRailCandidatesFailed` is true.

- [ ] **Step 2: Run, expect failure**

Run: `xcodebuild test … -only-testing:DionysusPlayerTests/HomeViewModelTests -only-testing:DionysusPlayerTests/JellyfinAPIClientTests`
Expected: compile failure on `years`.

- [ ] **Step 3: Implement**

Client: `years(...)` mirrors `genres(...)` plus `Recursive=true`; `items` gains `years:` after `personIDs:`. View model: two more `async let`s (`movieYears`, `showYears`) with their own do/catch, mapping `decades(fromYears:)` to `.decade(kind:startYear:)`; `fetchCandidateItems` gets `case .decade(let kind, let start)` passing `includeItemTypes: [kind.rawValue], years: Array(start...start + 9)`. Update the "six concurrent calls" doc comments to eight.

- [ ] **Step 4: Answer `/Years` in every existing handler** that lists `/Studios`/`/Persons` (including `stubNoDynamicRailCandidates`) with an empty result, so no test `XCTFail`s on the new path or flips the failed flag.

- [ ] **Step 5: Run both test classes, expect PASS.**

- [ ] **Step 6: Stage.**

### Task 3: Stub server, a scenario, and a journey per platform

**Files:**
- Modify: `DionysusPlayer/Core/UITestSupport/UITestConfiguration.swift` (new scenario beside `thinDynamicRails`)
- Modify: `DionysusPlayer/Core/UITestSupport/UITestStubURLProtocol.swift` (discovery cases ~786, `/Items` filtering ~964, the scenario list ~616)
- Modify: `TESTING.md` (scenario table, ~412)
- Test: `DionysusPlayerUITests/Journeys/HomeJourneyTests.swift`, `DionysusPlayerUITests/Screens/Screens.swift`, `DionysusTVUITests/HomeJourneyTests.swift`

**Interfaces:**
- Consumes: Task 2's `/Years` request and `Years` param; Task 1's `identifierKey` suffix.
- Produces: scenario `decadeRails`.

- [ ] **Step 1: Stub server**
  - `/Years`: the distinct `productionYear`s of `library.movies` (Movie) or `[series]` (Series) through `named(_:)`; `[]` under `thinDynamicRails`.
  - `/Items`: filter by `Years` (comma list) on `productionYear`, next to `Genres`/`Studios`.
  - `decadeRails`: `.standard`, but `/Genres`, `/Studios`, `/Persons` answer `[]`, so the only dynamic rail is the fixture's five 2010s movies, "10s Movies" (2000s has four, the rest fewer). Doc comment says so; one row in `TESTING.md`'s table.

- [ ] **Step 2: Write the journeys**
  - iOS `testDecadeRail_seeAllOpensTheGridFilteredToItsDecade`: launch with `decadeRails`; scroll until `A11yID.Home.seeAll("\(moviesLibraryID).Movie.decade-2010")` exists; tap; the grid shows exactly the five 2010s movies (assert by their tile identifiers, as the collection grid journeys do) and its decade filter pill is the selected one.
  - Apple TV `test_decadeRail_appears`: `launchAtHome(scenario: "decadeRails")`, press down until `A11yID.TV.Main.rail("10s Movies")` exists (the `thinDynamicRails` journey's loop), assert it does.

- [ ] **Step 3: Run them, expect PASS**

```sh
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:DionysusPlayerUITests/HomeJourneyTests
xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusTV -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)' -only-testing:DionysusTVUITests/HomeJourneyTests
```

Also run `test_moreRails_keepLoading_pastBatchesThatFindNothing` (it's in the TV class above) to confirm `thinDynamicRails` still yields Drama alone.

- [ ] **Step 4: Full suites**: iOS `UnitTests`, `TVUnitTests`, `UITests-Smoke` and `TVUITests-Smoke`, all green.

- [ ] **Step 5: Ponytail review** (`/ponytail-review`) of the whole change once the code review's fixes are in: every line needed, nothing over-built. Fix what it finds that's real, re-run the affected tests, and report the rest.

- [ ] **Step 6: Show Benjamin a screenshot** of a decade rail on Home against SavareseHillFlix (iPhone 17, then shut it down), then commit everything with his sign-off, the spec and plan included, push, and open a PR to `develop` closing #169.
