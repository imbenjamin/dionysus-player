# Critic Ratings (#79) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show the critics score Jellyfin already stores (`CriticRating`) beside the audience score on the iOS, iPadOS and Apple TV detail pages, with our own fresh/rotten tomatoes (or a generic good/bad pair, by setting), labelled apart from the audience score.

**Architecture:** One pure model file (`RatingScores.swift` in `Core/Models`, so both apps compile it) owns the range guards, the 60% rule, the icon choice and the VoiceOver strings. The views only draw what it returns. Two custom symbols in the shared asset catalog draw the tomatoes; the generic pair are system symbols. One `@AppStorage` key holds the setting on both platforms.

**Tech Stack:** Swift 6, SwiftUI, XCTest/XCUITest, XcodeGen, SF Symbols custom symbol templates.

**Spec:** GitHub issue #79 (its description is the design). The look is chosen on the private design canvas shared in chat (never link it from the repo, issue or PR).

## Decisions from the design canvas

Benjamin's picks (2026-12-21), except where a line says otherwise:

- **D1 tomatoes:** fresh is the whole tomato (canvas style A's fresh icon). Rotten is **splat S2**: a paint splat with the tomato's leafy top stuck in it, drawn from scratch. Each is a single-layer symbol.
- **D2 generic pair:** `hand.thumbsup.fill` / `hand.thumbsdown.fill`.
- **D3 colour: Mono.** Every icon takes its row's text colour, as the star does: `.secondary` on iOS, and `Color.dionysusRoseGoldLight` on the Apple TV. No per-icon colours, so the shapes alone tell fresh from rotten.
- **D4 layout on iPhone and iPad: Inline.** The critics score ends the first line: `2017 · GB-PG · 1h 43m · ★ 7.5 · 🍅 99%`.

## Global Constraints

- Floors: iOS 18, tvOS 26.0. Built with Xcode 27.1 (CI) and 27.2 (Mac).
- Fresh at **60% and above**, rotten at **59% and below**: one constant, `CriticScore.favourableThreshold = 60`.
- `CommunityRating` shows only within **0…10**, `CriticRating` only within **0…100**, both inclusive. Anything else, or `nil`, hides that score; the downloaded page too.
- VoiceOver, verbatim, with each score one element and its icon hidden:
  - Tomato: "Rotten Tomatoes critics score: 94 percent, Fresh" / "…, Rotten"
  - Generic: "Critics score: 94 percent, favourable" / "…, unfavourable"
  - Audience, either setting: "Audience rating: 7.9 out of 10" (replaces "Rated: 7.9 stars")
- Setting: Profile → Appearance → **"Critic Rating Icon"**, options **"Tomato"** (default) and **"Generic"**. Stored at key `criticRatingIcon` in `UserDefaults`, on both platforms.
- No new network destination, key or dependency. `PRIVACY.md`, the privacy manifests (UserDefaults is already declared) and `THIRD-PARTY-NOTICES` stay unchanged.
- No Rotten Tomatoes art. The tomato and the splat are drawn from scratch (the canvas paths), never traced from RT's Fresh tomato or Rotten splat, and there's no "Certified Fresh". "Rotten Tomatoes" stays plain text: it's a brand name and isn't localised.
- New user-facing strings: `String(localized:)` outside view literals, and the catalog synced from an Xcode.app build in the same PR.
- `A11yID` rules apply: never select on a label, and never put an identifier on a screen-root container.
- Commit only after Benjamin has seen the diff and approved it. Branch `feature/79-critic-ratings` from `develop`.

## Review Focus

1. **Large Dynamic Type on an iPhone.** `DotSeparatedRow` is an `HStack` that never wraps, so Inline (D4) adds about 60pt to a line that already holds date, age and duration. At accessibility sizes the row must stay readable rather than clip. Task 3 adds a test-free check at `.accessibility3`, and if it clips, the scores go to their own line at accessibility sizes (`dynamicTypeSize.isAccessibilitySize`).
2. **Downloads made before this change.** `DownloadedItemMetadata` gains an optional field. A store that can't migrate opens empty and hides every download (DOWNLOADS.md), so the field is `Double?` with no default, and Task 3 tests decoding metadata JSON that has no `criticRating` key.
3. **A fractional score at the boundary**, e.g. `59.5`. The icon must agree with the number shown, so the rule is applied to the rounded percent: `59.5` shows "60%" and fresh. Task 1 pins it.
4. **An audience score written as a percentage.** An NFO `<rating name="…">` can store `85` in `CommunityRating`, and it must be hidden rather than read as "85 out of 10". Task 1 tests the model and Task 6 tests a fixture.
5. **Switching the setting while a detail page is open.** On iPad, Profile and a detail page can be on screen together, so the page must follow without a reload. Each label reads the key through `@AppStorage` itself, and Task 6's iOS journey flips it and checks the open page.

---

### Task 1: The scores model

**Files:**
- Create: `DionysusPlayer/Core/Models/RatingScores.swift`
- Modify: `DionysusPlayer/Core/Networking/JellyfinModels.swift:143` (add `var criticRating: Double?` after `communityRating`)
- Modify: `DionysusPlayer/Core/Models/MediaItem.swift:67` (replace `communityRating` with the two accessors below; its only readers are the three views Tasks 3 and 5 rewrite)
- Test: `DionysusPlayerTests/Core/Models/RatingScoresTests.swift` (`DionysusTVTests` already compiles `Core/Models/**`)

**Interfaces:**
- Produces:
  - `enum CriticRatingIconStyle: String, CaseIterable, Identifiable { case tomato, generic }`, with `displayName` ("Tomato" / "Generic").
  - `let criticRatingIconStorageKey = "criticRatingIcon"` and `let criticRatingIconDefault = CriticRatingIconStyle.tomato`.
  - `enum CriticRatingSymbol: String { case tomatoFresh, tomatoRotten, favourable, unfavourable }`. Its `imageName: String` is `"tomato.fresh"`, `"tomato.rotten"` or D2's system names, and `isSystemSymbol: Bool` says which.
  - `struct CriticScore: Equatable`:
    - `init?(_ rating: Double?)` and `let percent: Int`, rounded half up.
    - `static let favourableThreshold = 60` and `var isFavourable: Bool`.
    - `var text: String` ("94%").
    - `func symbol(_ style: CriticRatingIconStyle) -> CriticRatingSymbol`.
    - `func accessibilityLabel(_ style: CriticRatingIconStyle) -> String`.
  - `struct AudienceScore: Equatable`:
    - `init?(_ rating: Double?)` and `let value: Double`.
    - `var text: String` (`"%.1f"`).
    - `var accessibilityLabel: String`.
  - `MediaItem.criticScore: CriticScore?` and `MediaItem.audienceScore: AudienceScore?`.

- [ ] **Step 1: Write the failing tests** in `RatingScoresTests` (XCTest, like `MediaItemTests`):
  - `test_criticScore_hiddenOutsideRange`: `nil`, `-1`, `100.1` and `101` each give `nil`; `0` and `100` give a score.
  - `test_criticScore_threshold`:
    - `59` is not favourable, and `60` is.
    - `59.5` gives `percent == 60` and is favourable; `59.4` gives `59` and is not.
    - `0` is not favourable, and `100` is.
  - `test_criticScore_symbolPerStyle`: for 94 and 42, tomato gives `.tomatoFresh`/`.tomatoRotten` and generic gives `.favourable`/`.unfavourable`.
  - `test_criticScore_accessibilityLabels`: the four Global Constraints strings, exactly, for 94 and 42.
  - `test_audienceScore_hiddenOutsideRange`: `nil`, `-0.1`, `10.1` and `85` give `nil`; `0` and `10` give a score.
  - `test_audienceScore_textAndLabel`: `7.85` shows `text == "7.8"` or `"7.9"`, matching `String(format: "%.1f", 7.85)`, and its label is "Audience rating: <text> out of 10".
  - `test_mediaItem_readsBothFields`: a `BaseItemDto` with `criticRating: 94, communityRating: 7.5` gives both scores; one with `communityRating: 85` gives `audienceScore == nil`.
  - `test_baseItemDto_decodesCriticRating`: JSON `{"Id":"m","Name":"M","Type":"Movie","CriticRating":94}` decodes `criticRating == 94`.
  - `test_iconStyle_defaultIsTomato`: `criticRatingIconDefault == .tomato`, and `UserDefaults` holding `"generic"` under the key reads back as `.generic` through `CriticRatingIconStyle(rawValue:)`.

- [ ] **Step 2: Run to see them fail** (compile errors).
  `xcodegen generate && xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusPlayer -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:DionysusPlayerTests/RatingScoresTests`

- [ ] **Step 3: Implement `RatingScores.swift`, the DTO field and the `MediaItem` accessors.** Use `percent = Int((rating).rounded(.toNearestOrAwayFromZero))`, so the rule and the text agree. `CommunityRating` and `CriticRating` both come without `Fields`: checked on 12.4, where `/Users/{id}/Items/{id}` returns `CriticRating: 99` for Paddington 2 with no `Fields`. So `JellyfinAPIClient` doesn't change.

- [ ] **Step 4: Run them to see them pass** (same command), then the tvOS unit plan: `xcodebuild test -project DionysusPlayer.xcodeproj -scheme DionysusTV -testPlan TVUnitTests -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)' -only-testing:DionysusTVTests/RatingScoresTests`

- [ ] **Step 5: Show Benjamin the diff and commit when he approves:** "Model the critics and audience scores (#79)".

### Task 2: The tomato symbols

**Files:**
- Create:
  - `DionysusPlayer/Resources/Assets.xcassets/tomato.fresh.symbolset/` (`Contents.json`, `tomato.fresh.svg`)
  - `DionysusPlayer/Resources/Assets.xcassets/tomato.rotten.symbolset/` (`Contents.json`, `tomato.rotten.svg`)
- Test: `DionysusPlayerTests/Shared/RatingSymbolAssetTests.swift`. Add `"Shared/RatingSymbolAssetTests.swift"` to `DionysusTVTests`' `includes` in `project.yml`, since both apps compile this catalog, then run `xcodegen generate`.

**Interfaces:**
- Consumes: `CriticRatingSymbol.imageName` (Task 1).
- Produces: `Image("tomato.fresh")` and `Image("tomato.rotten")`: single-layer template symbols that take the foreground colour.

- [ ] **Step 1: Write the failing test** `test_tomatoSymbols_load`: `UIImage(named: "tomato.fresh")` and `UIImage(named: "tomato.rotten")` are non-nil, and each `.isSymbolImage`.
- [ ] **Step 2: Run it to see it fail.**
- [ ] **Step 3: Author the two templates** from D1's canvas paths, in the custom-symbol template format with only the Regular-M variant (a static template).
  - Scale the 24-unit art to the template's cap-height guides, so the glyph sits on the text baseline like `star.fill`.
  - Each symbol is one monochrome layer.
  - Cut the gap around the fresh tomato's calyx and the splat's top out of the body path, as the canvas's mask does, so it reads in one colour.
  - There's no SF Symbols app on the Mac, so the SVG is written by hand and checked in Xcode's asset preview.
- [ ] **Step 4: Run the test (iOS and tvOS) to see it pass.** Then render both symbols at 15pt and 31pt (callout on the Apple TV), in `.secondary` on dark and light and in rose gold on the Apple TV's dark. **Send Benjamin the screenshot sheet and wait before going on.**
- [ ] **Step 5: Show the diff and commit when he approves:** "Draw our own fresh and rotten tomatoes (#79)".

### Task 3: iOS and iPadOS detail rows, live and downloaded

**Files:**
- Create: `DionysusPlayer/Shared/Components/RatingLabels.swift`
- Modify:
  - `DionysusPlayer/Features/AssetDetails/Components/InfoMetadataRow.swift:45-61`
  - `DionysusPlayer/Features/Downloads/Components/DownloadedInfoMetadataRow.swift:48-59`
  - `DionysusPlayer/Core/Downloads/DownloadedItem.swift:101`: add `var criticRating: Double?` after `communityRating`.
  - `DionysusPlayer/Core/Downloads/DownloadManager.swift:381`: capture `criticRating: item.dto.criticRating`.
  - `DionysusPlayerTests/Core/Downloads/DownloadTestHelpers.swift:19`: pass `criticRating: nil`.
  - `DionysusPlayer/Shared/Accessibility/AccessibilityIdentifiers.swift`: add `enum Rating`.
- Test:
  - `DionysusPlayerTests/Core/Downloads/DownloadedItemMetadataTests.swift` (create)
  - `DionysusPlayerTests/Core/Models/RatingScoresTests.swift`

**Interfaces:**
- Consumes: Task 1's types, and Task 2's images.
- Produces (also used by Task 5):
  - `struct CriticScoreLabel: View`, made with `init(score: CriticScore)`. It takes the surrounding foreground colour, and it reads `@AppStorage(criticRatingIconStorageKey) var style = criticRatingIconDefault`.
  - `struct AudienceScoreLabel: View`, made with `init(score: AudienceScore)`.
  - `A11yID.Rating.audience = "rating.audience"` and `A11yID.Rating.critic(_ symbol: CriticRatingSymbol) -> String` (`"rating.critic.\(symbol.rawValue)"`), plus `A11yID.Rating.criticPrefix = "rating.critic."`.

- [ ] **Step 1: Write the failing tests.**
  - `test_downloadedMetadata_decodesWithoutCriticRating`: today's metadata JSON (no `criticRating` key) decodes, with `criticRating == nil` and every other field intact.
  - `test_downloadedMetadata_roundTripsCriticRating`: encode then decode keeps `94`.
- [ ] **Step 2: Run them to see them fail.**
- [ ] **Step 3: Implement.**
  - The labels draw icon, then number.
  - The star stays `star.fill` in the row's `.secondary`.
  - Every icon is in the row's `.secondary` (D3).
  - Each label is `.accessibilityElement(children: .ignore)`, labelled with Task 1's strings and identified by `A11yID.Rating`.
  - Both rows place the labels per D4. Using the labels in both rows replaces each row's star block, and removes their "Rated: … stars" string.
  - `DownloadedInfoMetadataRow` builds its scores with `CriticScore(item.metadata.criticRating)` and `AudienceScore(item.metadata.communityRating)`.
- [ ] **Step 4: Run the unit tests to see them pass.** Then build, install on the iPhone 17 Simulator (signed in to SavareseHillFlix) and screenshot:
  - Paddington 2 (`dionysus://item/95a86f4ab7d3d7897e84355ece7e1c24`, 99%) and The Greatest Showman (`…/8d31b38c8e6e84b715fc19a9c65d264c`, 56%), dark and light.
  - Dynamic Type at `.accessibility3` (Review Focus 1).

  **Send the screenshots to Benjamin and wait for his approval of the look before any journey runs.**
- [ ] **Step 5: Show the diff and commit when he approves:** "Show the critics score on the iOS detail pages (#79)".

### Task 4: The setting on iOS and iPadOS

**Files:**
- Modify:
  - `DionysusPlayer/Features/Profile/ProfileView.swift`: `appearanceRows` (line 596), the `@AppStorage` block (around line 110), and the Appearance section footer at line 287.
  - `DionysusPlayer/Shared/Accessibility/AccessibilityIdentifiers.swift`: add `Profile.criticRatingIcon = "profile.criticRatingIcon"`.

**Interfaces:**
- Consumes: `CriticRatingIconStyle`, `criticRatingIconStorageKey`, `criticRatingIconDefault` and `CriticRatingSymbol` (Task 1).
- Produces: a `Picker("Critic Rating Icon", …)` identified `A11yID.Profile.criticRatingIcon`, whose options show each style's good/bad pair beside its name, as the canvas's menu does.

- [ ] **Step 1: Add the picker** after "3D Depth Effects", with `@AppStorage(criticRatingIconStorageKey) private var criticRatingIcon = criticRatingIconDefault`. Add the section footer: "Critic Rating Icon sets how a title's critics score is drawn. Tomato suits Rotten Tomatoes scores, which Jellyfin fetches by default; Generic suits scores from other sources."
- [ ] **Step 2: Build, open `dionysus://profile/appearance`, and screenshot the row and its open menu on the iPhone 17 Simulator and on the iPad (A16) Simulator, where it's a split view.** Send them to Benjamin and wait.
- [ ] **Step 3: Show the diff and commit when he approves:** "Add the Critic Rating Icon setting on iOS (#79)".

### Task 5: Apple TV header and setting

**Files:**
- Modify:
  - `DionysusTV/Browse/Detail/TVDetailHeader.swift:67-72`
  - `DionysusTV/Shell/Profile/TVProfileView.swift`:
    - the cover enum at line 26 gains `criticRatingIcon`
    - the Appearance section at line 308 gains a row
    - the cover switch at line 153 gains a `TVSettingsPicker` page
    - the section gains a `TVSettingsFooter` with the iOS footer's text
  - `project.yml`: the `DionysusTV` target's `includes` gains `Shared/Components/RatingLabels.swift`. Then run `xcodegen generate`.
  - `AccessibilityIdentifiers.swift`: add `TV.Profile.criticRatingIcon = "tv.profile.criticRatingIcon"`. Options use the existing `TV.Profile.option("tomato")` and `option("generic")`.

**Interfaces:**
- Consumes: `CriticScoreLabel(score:)` and `AudienceScoreLabel` (Task 3); `A11yID.Rating` (Task 3).

- [ ] **Step 1: Implement.**
  - The header keeps one line in every D4 layout: `… · ★ 7.5 · 🍅 99%`, in `.callout.weight(.semibold)`.
  - The star and both numbers are in `Color.dionysusRoseGoldLight`.
  - The icons, like the star, are in `Color.dionysusRoseGoldLight` (D3).
  - Each score is its own VoiceOver element with Task 1's label. The page reads what's beside the focused button, as the title does (`DionysusTV/CLAUDE.md`, M5).
- [ ] **Step 2: Build for `id=4579C960-6D53-40E6-9B28-1DDAE9367E0E` into a scratch DerivedData, and install over the signed-in app.** Screenshot Paddington 2 and The Greatest Showman through `Scripts/deeplink.sh`, and the Appearance row and its page. **Send them to Benjamin and wait.**
- [ ] **Step 3: Show the diff and commit when he approves:** "Show the critics score and its setting on the Apple TV (#79)".

### Task 6: Fixtures, journeys, strings and docs

**Files:**
- Modify:
  - `DionysusPlayer/Core/UITestSupport/UITestFixtureLibrary.swift:86`, in the movies map:
    - `movie-01`: `criticRating = 94`.
    - `movie-02`: `criticRating = 42`.
    - `movie-03`: `communityRating = 85`, out of range.
    - The rest keep no critic rating.
    - No journey reads ratings today, as grep confirms, and the stub's `CommunityRating` sort has no journey either.
  - `DionysusPlayerUITests/Journeys/AssetDetailJourneyTests.swift` and `DionysusTVUITests/DetailJourneyTests.swift`
  - `DionysusPlayerUITests/Journeys/ProfileJourneyTests.swift` and `DionysusTVUITests/ProfileJourneyTests.swift`
  - `DionysusPlayer/Resources/Localizable.xcstrings`, synced from an Xcode.app build
  - `CLAUDE.md`: one short paragraph under "Architecture" on where the scores, guards and 60% rule live (`RatingScores.swift`), and that the icon is the user's call because the server doesn't say where a score came from

- [ ] **Step 1: Write the iOS journeys.**
  - `test_criticScore_freshAndRotten`: `movie-01`'s page has `A11yID.Rating.critic(.tomatoFresh)` and `A11yID.Rating.audience`; `movie-02`'s has `.tomatoRotten`.
  - `test_criticScore_absentAndAudienceGuard`: `movie-03`'s page has no element with `criticPrefix` and no `Rating.audience`.
  - `test_criticScore_genericSetting`: launched with `-criticRatingIcon generic`, as `SubtitleAppearanceJourneyTests` passes `-subtitleAppearance`, `movie-01` shows `.favourable` and `movie-02` `.unfavourable`.
  - `test_criticRatingIcon_pickerSwitchesOpenPage` (iPad destination, Review Focus 5): open `movie-01`, open Profile's Appearance pane, pick Generic, and the page's `.favourable` element exists without navigating.
  - Open pages with `dionysus://item/<id>` links (`TESTING.md`, "Deep links").
- [ ] **Step 2: Write the Apple TV journeys.** `test_criticScore_freshAndRotten` and `test_criticScore_genericSetting` for the header. Then `test_criticRatingIcon_picksFromAList`, modelled on `test_subtitleAppearance_picksFromAList`: Tomato is focused and selected first, Generic is listed second, and choosing returns to the row with its value changed. Add the new row to the list on line 49 of `ProfileJourneyTests`.
- [ ] **Step 3: Run them.**
  - iOS: `xcodebuild test … -scheme DionysusPlayer -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:DionysusPlayerUITests/AssetDetailJourneyTests -only-testing:DionysusPlayerUITests/ProfileJourneyTests -only-testing:DionysusPlayerUITests/AccessibilityAuditTests`
  - The iPad test: on `iPad (A16)`.
  - tvOS: `… -scheme DionysusTV -testPlan TVUITests -only-testing:DionysusTVUITests/DetailJourneyTests -only-testing:DionysusTVUITests/ProfileJourneyTests -only-testing:DionysusTVUITests/AccessibilityAuditTests`
  - Expected: all pass, with no audit failure from the icons, which are hidden inside their elements.
- [ ] **Step 4: Sync the string catalog** with an Xcode.app build (Cmd+B), and check the new keys are in `Localizable.xcstrings`:
  - "Critic Rating Icon", "Tomato", "Generic"
  - the footer
  - the four critic strings and the audience string
  - "Rated: %@ stars" is gone, or marked stale.
- [ ] **Step 5: Run the full unit plans (`UnitTests`, `TVUnitTests`) and `UITests-Smoke`.**
- [ ] **Step 6: Re-point both Simulators at SavareseHillFlix as Ben, screenshot to confirm, and shut them down.** Then show Benjamin the diff, commit when he approves ("Test critics scores on both platforms (#79)"), and open the PR against `develop` only on his go-ahead, with `Closes #79`.
