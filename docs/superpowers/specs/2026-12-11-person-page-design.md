# Person page (#18): design

**Status:** proposed, awaiting Benjamin's approval (2026-12-11).
**Platforms:** iPhone/iPad (incl. the iPhone Duo) and Apple TV.

## Intent

A person in a detail page's Cast & Crew opens a page about them: their
picture, name and a short bio, then everything else on the server they're
credited in. The page answers "who is this?" first, and "what else of
theirs is here?" second (Benjamin: lead with the bio, then the titles).

## Goals

- Every Cast & Crew entry on a live (network-backed) detail page opens that
  person's page, on both apps: iOS's `CastCrewGridView` cards and the Apple
  TV's `TVCastRail` tiles (whose Select is a deliberate no-op today).
- The page shows, top to bottom: portrait, name, a life line (born, died,
  birthplace, when the server has them), the bio, then **Movies** and
  **Shows** rails of the titles on the server that credit them.
- Every title on the page opens its detail page, as any tile does.
- **Every tile says what the person did on it** (Benjamin, 2026-12-11:
  crew credits share the rails with acting ones, each tile labelled with
  its role, e.g. "2019 · as Jo March", "2017 · Director").
- A `dionysus://person/<id>` link opens it (project rule for new pages).

## Non-goals

- **Downloads (iOS) stay as they are** (Benjamin): Cast & Crew on a
  downloaded title's page is untappable rows, online or not.
- People in Search results, a "People" rail on Home, or a person page
  reached from anywhere but Cast & Crew and the link.
- Editing a person, favouriting a person.
- Links out on the Apple TV: tvOS has no browser to open them in.

## Links out (iOS; Benjamin, 2026-12-11)

Under the bio, an IMDb and a TMDB button (in that order, each only when the
server lists it in `ExternalUrls`) open the person's page in Safari. Only
an `https` address with a host counts: the server's text decides where
Safari goes. TheTVDB, which Jellyfin also lists, is left out. `PRIVACY.md`'s
"People" says nothing goes to either site until one is tapped.
- Music, books, Live TV: only Movies and Shows rails.
- A filterable/sortable filmography grid (approach C, rejected).

## Anti-goals

- A page that looks broken when the server has no bio, birth date or
  portrait: most people on a typical server have no bio. Missing fields
  simply aren't drawn; never a "No biography available" placeholder.
- Matching by name: two people with the same name must never share a page.
- A person page that offers playback or acts on data: it navigates only.

## Constraints (from the codebase and Jellyfin)

- A Jellyfin person is an item. `GET /Users/{userId}/Items/{personId}`
  returns `Name`, `Overview` (bio), `PremiereDate` (birth), `EndDate`
  (death), `ProductionLocations` (birthplace; `[String]`, first entry used)
  and `ImageTags.Primary`. `BaseItemDto` lacks `productionLocations`: add it.
- Titles come from `/Users/{userId}/Items?PersonIds=<id>`. The client's
  `items(...)` has only `person:` (a name); add `personIDs:`. The id, not
  the name, is the anti-goal above.
- `PersonIds` matches only items that carry the credit themselves. A guest
  star credited on episodes isn't on the Series. So episodes **roll up to
  their show**: a second query `IncludeItemTypes=Episode` (`Fields` minimal;
  `SeriesId` comes back by default), then the shows not already listed are
  fetched by id (`Ids=`), and appear in Shows like any other.
- The user's library permissions apply server-side: the page lists only
  what this user can see. Nothing to do client-side.
- `CastMember.id` is `"<personId>-<index>"` (one person can hold several
  credits), so the real person id must be carried separately.
- Root `CLAUDE.md` rules that bind this: a new destination is an
  `AppRoute` case plus a branch in `AppRouteDestinationView`; view models
  take a resolved `client` and `userID`; a new page showing user data
  listens to `ForegroundRefreshBroadcaster`; a new link updates `TESTING.md`'s
  table with a parser test and a journey per platform; a view change adds or
  updates a journey; never select on a label; decorative SF Symbols hidden;
  strings through the catalog and synced by an Xcode build in the same PR;
  `MediaItem` equality stays structural.

## Approaches

- **A. A new person page on both apps, one shared view model** (chosen,
  Benjamin 2026-12-11). `PersonViewModel` in `Features/Person/` (compiled
  into tvOS by the `**/*ViewModel.swift` include), `AppRoute.person`,
  `PersonDetailView` on iOS, `TVPersonPage` on the Apple TV, both built from
  the existing rails and tiles. Follows the house pattern; one new screen
  per platform.
- **B. Reuse `AssetDetailView` and switch on the item type.** Rejected: its
  view model is built around playback, versions, downloads and deletion; a
  person has none, so every path would need a "not a person" guard.
- **C. Bio header over `CollectionGridView` filtered to the person.**
  Rejected: sort and facets for free, but it's a browse-first page, the
  opposite of the bio-first page wanted, and doesn't map onto the Apple TV's
  UIKit grid with a header above it.

## Design

### Data

- `CastMember` gains `personID: String?`. `MediaItem.cast` sets it to the
  `BaseItemPerson.id`; `DownloadedDetailTabsView` leaves it `nil`. **A card
  links only when `personID` is set** — that is the whole of the downloads
  rule, with no platform or online check.
- `AppRoute.person(personID: String, preloaded: CastMember? = nil)`. The
  preloaded name and portrait draw the header at once while the fetch runs,
  as `assetDetail`'s `preloadedItem` does. `AppRouteDestinationView` keys it
  by `personID`.
- `PersonViewModel(client:userID:personID:preloaded:)`, `@Observable
  @MainActor`, `LoadState` `idle/loading/loaded/failed/notFound` like
  `AssetDetailViewModel`'s (a 404 shows "This Person Can't Be Found", no
  retry). Exposes `name`, `portraitURL`, `lifeLine: String?`, `bio:
  String?`, `movies: [MediaItem]`, `shows: [MediaItem]`. `load()` runs the
  person fetch and both credit queries concurrently, then the series-by-id
  fetch for rolled-up episodes. A failed credits query is a failed page
  (it's half the page); a failed roll-up fetch drops only those shows.
- **Roles.** Both credit queries ask `Fields=People` (heavier, but a
  person's titles on one server are few), and each title's role caption is
  built from its `People` entries whose id is the person's, by a pure,
  unit-tested function:
  - an actor with a character: "as Jo March" (`String(localized:)` with the
    name as an argument); an actor without one: "Actor";
  - crew: the credit's `Type` as Jellyfin sends it ("Director", "Writer",
    "Producer"), as Cast & Crew already shows it (my call: no new mapping);
  - several credits on one title: joined in server order with ", ",
    duplicates dropped ("Director, Writer, as Jo March");
  - a show reached only through episodes: the distinct roles across those
    episodes, then the count, "as Ellie · 9 episodes" ("1 episode"
    singular, through the catalog's plural rules); a show credited directly
    takes its own credits, plus the episodes' roles it doesn't already have.
  The view model exposes each rail as `[(item: MediaItem, role: String?)]`
  (a small struct), never by mutating `MediaItem`.
- **Order:** each rail newest first (`SortBy=PremiereDate,ProductionYear,SortName`,
  descending), a rolled-up show placed by its own date. A title is listed
  once however many credits the person has on it.
- **Life line** (formatted with the locale's long date style, in UTC):
  "Born 2 April 1975 (Age 51) · Santiago, Chile" (a living person's current
  age, whole years, Benjamin 2026-12-11); with a death date, the age at
  death follows the dates, "2 April 1925 – 5 May 2020 (Age 95) · Santiago,
  Chile"; any part missing is left
  out, and with nothing at all the line isn't drawn. A 1 January date shows
  its year alone and the line no age ("Born 1965"), since TMDB enters a
  year-only date as 1 January (Benjamin, 2026-12-12). `lifeLine` is pure and
  unit-tested.
- `refresh()` re-runs the credits queries without a spinner, keeping
  content on failure, for `ForegroundRefreshBroadcaster` (watched badges and
  progress on the tiles are user data).

### iOS (`Features/Person/PersonDetailView.swift`)

```
 ┌────────────────────────────┐
 │       (  portrait  )       │   circle, 160pt, person.fill placeholder
 │        Pedro Pascal        │   .largeTitle bold, centred
 │ Born 2 Apr 1975 · Santiago │   .subheadline secondary
 │ Bio text, four lines of it │   .body, 4 lines, "More" expands in place
 │ and then it cuts off… More │
 ├────────────────────────────┤
 │ Movies                     │   MediaRailView
 │ [▯][▯][▯][▯] →             │
 │ Shows                      │   MediaRailView (landscape tiles, as on Home)
 │ [▭][▭][▭] →                │
 └────────────────────────────┘
```

- Pushed on the current tab's stack; the navigation title is the name
  (inline, shown once half the big name has scrolled under the bar, so a
  short page that can't scroll the whole name away still gets it; Benjamin,
  2026-12-11). It is also the next page's back label.
- **Regular width** (iPad, the Duo's inner display): the header goes
  side by side, portrait leading, name/life line/bio trailing, capped at a
  readable width; rails full width below.
- **Duo held wide** (book pose, and open flat, as the detail spread): the
  portrait fills the leading page and the rest scrolls on the trailing page,
  following `DetailBookSpread`'s rule (whether by reusing it or a sibling is
  the builder's call). **A person with no portrait gets no spread** (my
  call): the plain regular-width layout, since there's no backdrop to fall
  back on. Tabletop and held tall: the plain layout, scrolling through the
  fold.
- **"More"** toggles the bio between four lines and all of it; shown only
  when the bio is actually truncated. VoiceOver reads the whole bio either way.
- Loading: the preloaded header and `LoadingView`-style placeholders where
  the rails go. A person with no credits the user can see (possible with
  parental controls) shows the header and "Nothing with Pedro Pascal in your
  library." in place of the rails.
- **Tiles** are `MediaRailView`'s cards with the second line replaced by
  "<year> · <role>" (either alone when the other is missing), one line,
  truncated at the tail; VoiceOver reads it in the card's label as well.
  The rail and card gain an optional per-item caption to make this
  possible; every other caller passes nothing and is unchanged.
- `CastCrewGridView`'s card becomes a `NavigationLink(value:
  AppRoute.person(...))` when `personID` is set, plain otherwise. Label stays
  "Name, Role"; it gains the button trait.

### Apple TV (`DionysusTV/Browse/Person/TVPersonPage.swift`)

- A pushed page on the shell's path (`TVMainView.open(.person…)` makes the
  view model, kept per path entry as detail models are), in `TVPageScaffold`
  with the plum glow and no backdrop.
- Header: portrait (circle, ~300pt) on the left, name (`.title`), life line,
  then the bio clipped to about five lines. **The text block is always one
  focusable button** (my call: focus is VoiceOver's only way to text on
  tvOS, and most people have no bio): label the name, value the life line
  and bio. With a bio, Select opens the whole text in a full-screen cover
  (`TVTextPageView`'s paragraphs), since a tvOS scroll view only moves with
  focus; without one, Select does nothing and the button draws only what
  exists (no empty bio area).
- Below: Movies and Shows as `TVRail`s of `TVShapedTile`s, each opening
  `.assetDetail`, captioned "<year> · <role>" as on iOS (the same optional
  caption added to `TVShapedTile`/`TVPosterTile`/`TVLandscapeTile`, spoken
  in the tile's label); ids `movie.<id>` / `show.<id>` for remembered focus.
- **Focus on arrival:** the header button, always. No credits the user can
  see: iOS's "Nothing with … in your library." below the header, as plain
  text (the header button keeps focus, so Menu always has something). Menu pops back to the detail page with its cast tile focused
  (existing remembered-focus behaviour). Menu-to-landing as on other pages
  (`tvMenuReturnsToLanding`).
- `TVCastRail`'s Button gets an action, `open(.person(personID:preloaded:))`,
  passed in by the detail view as `open` is for More Like This, and drops
  `.accessibilityRemoveTraits(.isButton)`.
- VoiceOver: each rail a named container ("Movies", "Shows"), as `TVRail`
  already does; the header's text is the bio button's label/value so
  VoiceOver reaches the name and life line (nothing else there takes focus).

### Deep link

`dionysus://person/<id>`: the person's page pushed on Home (as `item/<id>`).
The router doesn't fetch first (my call, as a title's link): an unknown id
pushes the page, which shows its not-found state. No parameters.
`DeepLink` parses it (the Top Shelf's links are unaffected);
`DeepLinkRouter` decides; both apps apply it.

### Identifiers

`A11yID.Person.{header, bio, bioMore, moviesRail, showsRail, empty}` (iOS)
and `A11yID.TV.Person.{…}`, tiles by item id; `A11yID.AssetDetail.castMember`
unchanged.

## Tests

- **Unit** (shared, so they run in `UnitTests` and `TVUnitTests`):
  `PersonViewModel` — split into Movies/Shows, episode roll-up (a show
  credited both directly and via an episode is listed once), ordering,
  roll-up fetch failure keeps the rest, 404 → `notFound`; `lifeLine` cases;
  role captions (character, no character, crew, several credits, episode
  roll-up with count, direct show plus episode roles);
  `DeepLink` parses `person/<id>`; `MediaItem.cast` carries `personID`.
- **Stub server** (`UITestStubURLProtocol`, `UITestFixtureLibrary`): the
  fixture people (`person-mara-ellis`, …) answer the item endpoint (one with
  a bio, birth/death and place, one with none) and `PersonIds=` /
  `IncludeItemTypes=Episode` filters return their titles.
- **iOS journeys:** tap a cast card → person page shows name and bio →
  a tile's caption carries the fixture's role ("as Character 1",
  "Director"), read by identifier, never by label; tap a movie → its detail
  page; a person with no bio shows no bio element;
  a downloaded title's cast card has no button trait and pushes nothing; the
  `person/<id>` link opens the page. Accessibility audit covers the page.
- **Apple TV journeys:** Select on a cast tile → person page with focus on
  the header → Select opens the full bio, Menu closes it → Down to a tile →
  Select opens its page → Menu, Menu lands back on the cast tile; the link.
  `TVAccessibilityAuditTests` covers the page.

## Docs to update in the same PR

`TESTING.md` (link table), root `CLAUDE.md` (a short "Person page" section:
the `personID` rule for downloads, the episode roll-up), `DionysusTV/CLAUDE.md`
("Cast tiles take focus though Select does nothing" and the `TVCastRail` doc
comment), `Localizable.xcstrings` (Xcode build), and `PRIVACY.md` ("People": the
IMDb and TMDB links, added with them).

## Left to the builder

- Reusing `DetailBookSpread` for the Duo or writing a sibling modifier.
- Exact paddings, the tvOS bio's line count, the portrait's request size
  (`maxWidth` for a 160pt / 300pt circle at screen scale).
- Whether the iOS header and the tvOS bio button share a small formatter
  beyond `lifeLine`.
- Rail `limit`: none planned (a person's credits on one server are few);
  cap at 100 per query if the builder sees a reason.
