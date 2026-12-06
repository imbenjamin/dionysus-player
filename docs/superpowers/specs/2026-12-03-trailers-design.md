# Trailers on detail pages (#34)

Agreed with Benjamin on 2026-12-03. iOS and Apple TV.

## Goal

A title that has a trailer gets a Trailer button on its detail page. Trailers
are a way to decide what to watch, so the button sits with the page's other
actions and takes one press.

## Decisions (Benjamin, 2026-12-03)

- **YouTube trailers open in the YouTube app**, never inside Dionysus. Playing
  YouTube in the app without ads (stream extraction, as Moonfin does) was
  considered and turned down: it breaks YouTube's API terms (no blocking
  ads, no separating a video from YouTube's player), risks App Review 5.2.3
  (the app has had a 5.2.3 rejection before), and breaks whenever YouTube
  changes (see Research).
- **Before opening YouTube, the app asks**, with a confirmation that says the
  trailer opens in YouTube: one wording, whether the YouTube app or Safari
  ends up opening it (2026-12-04).
- **On iOS the link opens wherever iOS sends it**: the YouTube app when it's
  installed, Safari when it isn't. No check, no extra copy.
- **On Apple TV without the YouTube app, a page asks the viewer to install
  it**, with a button to the YouTube app's App Store page if a device check
  proves a link that opens it (see 4).
- **Trailer files on the server play inside the app**, in the normal player.
- **The common shape other clients share**: one Trailer button; the server's
  own trailer files win over YouTube links; otherwise the first YouTube link,
  which Jellyfin already orders best-first.

## Research (2026-12-03)

### What Jellyfin gives a client

- **`RemoteTrailers`**: `[{ Url, Name }]` on a movie or series, returned by
  the detail fetch without asking for a field. In practice always YouTube:
  Jellyfin's TMDB provider keeps only YouTube videos TMDB types *Trailer* or
  *Teaser*, ordered Trailer-first (`TmdbMovieProvider.cs`,
  `TmdbUtils.IsTrailerType`); NFO `<trailer>` values are converted to
  `youtube.com/watch?v=` URLs or dropped (`BaseNfoParser.cs`). A metadata
  refresh **merges** new links in (`MetadataService.cs`, `Concat…DistinctBy`),
  so lists grow: SavareseHillFlix has 1–77 per title; 352 of 370 movies
  start with a link named "…Trailer…".
- **`LocalTrailerCount`** and **`GET /Items/{id}/LocalTrailers?userId=`**: the
  title's trailer files (extras of type Trailer: a `trailers/` folder or a
  `-trailer` suffix), as ordinary `BaseItemDto` video items. Both are in the
  detail payload and endpoint on 12.4 (checked: 200, `[]`).
- **Which items can have their own trailers** (Jellyfin source, then tested
  on SavareseHillFlix 12.4, 2026-12-04):

  | | YouTube links | Trailer files |
  |---|---|---|
  | Movie, show | TMDB, NFO | `trailers/` or `-trailer` in its folder |
  | Season | NFO only (`season.nfo` `<trailer>`) | Only with its own folder: `Season 01/trailers/` (or any `-trailer` file in it) |
  | Episode | NFO only | **None in practice**: with season folders the season claims them, in a flat show the show does |

  Tested: "An MG Is Born" (with `Season 01/`) claimed `trailers/` as the
  show's and `Season 01/trailers/` as the season's, episodes none. "The
  Witness for the Prosecution" (flat, virtual season) gave the show both
  its `trailers/` clip and a file named `…S01E01-trailer.mp4`; the virtual
  season and the episodes, even refreshed directly, none. Season isn't
  `IHasTrailers`, but `DtoService` counts its Trailer extras generically.
  An episode with a folder of its own could in principle own files (it
  searches only when its folder isn't its season's), but that layout is
  rare and untested. So the episode level of the fallback (2) costs nothing
  and mostly falls through; the season level is real.
- On SavareseHillFlix (12.4): 370/372 movies and 26/35 series have YouTube
  trailers; no title has a trailer file. Trailer files appear only when an
  admin adds them (by hand, or with a tool such as Trailarr, which downloads
  them with yt-dlp).

### What other clients do (read from source)

| Client | Trailer files | YouTube links |
|---|---|---|
| jellyfin-web | Plays them; they win | Queues every link; YouTube's iframe player (YouTube's ads) |
| Jellyfin Android TV | Plays them; a Trailers row when several | First link opened in the YouTube app; button hidden if nothing can open it |
| Jellyfin Roku | Plays them | Ignored |
| Swiftfin (App Store) | Plays them | Menu of every link; opens YouTube (tvOS `youtube://<full url>`), error if it can't |
| Streamyfin (App Store) | – | First link, opened outside the app |
| Findroid | – | First link, opened outside the app |
| JellyCon (Kodi) | Plays them | Kodi's YouTube add-on |
| Moonfin (App Store) | Plays them | Extracts the stream itself, plays in-app ad-free |

Jellyfin's own server-side TMDb Trailers plugin, which extracted YouTube
streams, "no longer functions" because of YouTube changes.

## Approaches considered

1. **Open YouTube in its app, play trailer files in the app** (chosen). No
   dependency, nothing for App Review or YouTube's terms, no upkeep. The
   viewer leaves the app for a YouTube trailer and sees YouTube's ads.
2. **YouTube's official embedded player in the app.** iOS only (tvOS has no
   web view), YouTube's ads still play, some studio trailers refuse to play
   embedded, and it adds Google as a network destination in the app.
3. **Extract the YouTube stream (YouTubeKit) and play it in our player.**
   In-app and ad-free on both platforms, but against YouTube's terms, a 5.2.3
   risk, and broken for days or weeks after each YouTube change until an
   update clears review (YouTubeKit shipped five such fixes in about nine
   months).

## Design

### 1. Data (shared)

- `BaseItemDto` decodes `RemoteTrailers` (`[MediaUrl]?`, `MediaUrl { url:
  String?, name: String? }`) and `LocalTrailerCount` (`Int?`). `MediaItem`'s
  equality compares the whole DTO, so both are covered by it with no change.
- Both already arrive on the app's own detail route (`/Users/{u}/Items/{id}`
  with today's `detailFields`), for a movie and a series: checked on 12.4,
  2026-12-03. `detailFields` doesn't change. That's because a single-item
  fetch fills every field; **list queries fill them only when `Fields` names
  them** (`DtoService.cs`: `ItemFields.RemoteTrailers`,
  `ItemFields.LocalTrailerCount`). So the seasons request behind a show's
  season picker (`client.seasons(seriesID:userID:)`) asks for
  `LocalTrailerCount,RemoteTrailers` as well, for the fallback below.
- `JellyfinAPIClient.localTrailers(userID:itemID:) -> [BaseItemDto]`
  (`/Items/{id}/LocalTrailers`).

### 2. Which trailer (shared, pure)

A pure value in `Core/Models/`, e.g. `TrailerChoice`, decided from the item:

- `LocalTrailerCount > 0` → **play the server's trailer** (fetched when the
  button is pressed, the first one played).
- otherwise the **first `RemoteTrailers` entry that is a YouTube watch link**
  (`youtube.com/watch?v=…`, `m.youtube.com`, `youtu.be/…`, with an 11-character
  video id) → **YouTube**, keeping the video id.
- otherwise none, and no button. Non-YouTube URLs are skipped: Jellyfin
  produces none today, and a link the app can't open safely is not offered.

**Which item's trailers** (Benjamin, 2026-12-04): the usual episode
fallback, as logos and backdrops already do (`MediaItem.logoImageURL`):

- a movie: its own;
- a show's page with a season picked (a season tap lands here too; there is
  no separate season page): the picked season's, else the show's;
- an episode's page: the episode's, else its season's, else the show's.

The nearest item with any trailer wins; within it, a trailer file beats a
YouTube link (my call: the nearest level is the most specific trailer, so a
show's file doesn't beat an episode's link). In practice TMDB gives seasons
and episodes none, so they fall through to the show's YouTube link unless
the admin added a file. The episode page already holds the episode and the
show (`seriesItem`, a full fetch), and the season from the season list
(see 1); no extra request is needed. On a show's page the button follows
the season picker.

### 3. Playing a trailer file

The first item from `localTrailers` plays through the existing playback path
(`PlaybackRequest(itemID:)` with the trailer's id), from the start, with no
version question (a trailer has one source; `MediaVersionChoice` asks only
for two or more). It must not resume, offer Next Up or auto-advance into
anything. Progress reporting stays as for any item (jellyfin-web does the
same): Jellyfin gives no resume point to anything shorter than its minimum
resume length (300 s by default) and marks it played instead, so a trailer
never reaches Continue Watching (checked on 12.4, 2026-12-04). If the
fetch fails or returns nothing, the page says it couldn't load the trailer
(iOS alert, tvOS `TVConfirmation`-style page or toast; builder's call within
each platform's existing error pattern).

Checked on SavareseHillFlix (12.4, 2026-12-04) with a 40 s clip added at
`A Grand Day Out (1990)/trailers/` (id `7b926f743c22f54c7159f2f4084e5f10`,
kept as a fixture for device and manual checks): the movie reports
`LocalTrailerCount: 1`; `/LocalTrailers` returns one item of `Type:
"Trailer"` (the app's `BaseItemKind` decodes that as `.unknown`), **named
after the movie, not the file**, with a Primary image and
`ParentBackdropItemId` set to the movie; the app's detail route, `/PlaybackInfo`
(Direct Play allowed) and `Static=true` streaming all work with its id. The
player would title it with that name, so it reads as the film itself.

**The player's title for a trailer file** (Benjamin, 2026-12-04) is
"Trailer - {title}", built from the item the trailer belongs to (after the
fallback: an episode page playing its show's trailer says "Trailer - The
Last of Us"), never the trailer item's own name:

| Trailer of | Title | Example |
|---|---|---|
| a movie | its name | Trailer - A Grand Day Out |
| a show | its name | Trailer - The Last of Us |
| a season | the show's name and "S{season number}" | Trailer - The Last of Us S3 |
| an episode | the episode's name | Trailer - Long, Long Time |

"Trailer - %@" goes through the String Catalog; "S3" stays plain, like
"S1:E4". A season with no number uses its own name. Now Playing shows the
same title (my call), so the lock screen and Control Center match the
player. A unit test covers each row.

### 4. Opening a YouTube trailer

Press Trailer → a confirmation → open YouTube.

- **Copy** (draft, to sign off with the screenshots): title "Watch Trailer",
  message "This trailer opens in YouTube.", buttons "Open YouTube" and
  "Cancel". The same words on both platforms and both iOS routes. No title
  name is needed; it's on the page.
- **iOS**: `.alert` with the two buttons (the house pattern for a yes/no; see
  `AddToPlaylistSheet`). Opens `https://www.youtube.com/watch?v=<id>` through
  SwiftUI's `openURL` (as `ServerSetupView` does): the YouTube app claims it
  as a universal link when installed, Safari opens it otherwise. No
  `canOpenURL`, no Info.plist entry.
- **Apple TV**: a `TVConfirmation` cover (`isDestructive: false`, Cancel
  focused, the house rule), never a system dialog (tvOS 27 can't identify its
  buttons: `DionysusTV/CLAUDE.md`). Opens `youtube://www.youtube.com/watch?v=<id>`,
  the form Swiftfin ships on tvOS. Unverified on a real Apple TV, and the
  Simulator has no YouTube app, so **the PR waits on one device check before
  merging** (my call): a Release dev-signed build on an Apple TV, asked for
  at that step, naming the box. If `youtube://` doesn't open the video there,
  try the plain `https://` link before anything else.
- **Apple TV without the YouTube app**: Trailer checks
  `canOpenURL(youtube://…)` when pressed (the tvOS target lists `youtube`
  under `LSApplicationQueriesSchemes`). Installed, it asks as above. Not
  installed, it shows a `TVConfirmation`-style page instead (draft: "Get
  YouTube" / "To watch this trailer, install the YouTube app from the App
  Store." / "Open App Store" and "Cancel", Cancel focused, isDestructive
  false). The confirmation isn't shown first: there's nothing to confirm.
- **The App Store link is unproven.** tvOS has no App Store sheet
  (`SKStoreProductViewController` is `__TVOS_PROHIBITED` in the 27.2 SDK)
  and no browser, so the only way is a URL the App Store app claims, and
  none is documented. Candidates, tried in the device check:
  `itms-apps://apps.apple.com/app/id544007664` and
  `com.apple.TVAppStore://itunes.apple.com/app/id544007664` (YouTube's App
  Store id, Google LLC, checked). The Simulator has no App Store app, so it
  can't settle this. The button is shown only when `canOpenURL` accepts the
  form that worked (its scheme listed too); if neither works, the page keeps
  the message with a single "OK".

### 5. Where the button goes

- **iOS** (revised in the build, Benjamin, 2026-12-04): **a compact card
  below the tabs** (`TrailerCard`), headed "Trailer": a 160×90 still with a
  play glyph beside the trailer's name and, for YouTube, a "YouTube" line.
  The row button first planned left the play row crowded beside Resume,
  Restart and Download, even icon-only. A YouTube trailer's still is
  YouTube's own (`i.ytimg.com/vi/<id>/hqdefault.jpg`), which `PRIVACY.md`
  now discloses; a file's is its owner's thumb or backdrop.
- **Apple TV**: a Trailer button in `TVDetailActions` after Play/Restart,
  before Watched, focus id `action.trailer` in `TVDetailFocus` and
  `focusIDs(...)`.
- **Shown even when there's nothing to play** (my call): a show with no
  playable episode still offers its trailer. On iOS, `ShowDetailView` hides
  `PlayResumeButtonRow` under `isShowWithoutPlayableEpisode`, so the row
  shows Trailer alone there; on Apple TV, `TVDetailActions` draws Trailer
  even when `playTarget` is nil (and `focusIDs` includes it).
- **Not on a downloaded title's page** (`DownloadedAssetDetailView`; my
  call): it's often open offline, and the trailer isn't downloaded.
- Per the working rule, screenshot both before writing tests and wait for a
  look sign-off.

### 6. Testing

- **Unit (shared, both test targets)**: `TrailerChoice` (the fallback chain:
  episode, then season, then show, nearest level winning; local wins within
  a level; first YouTube link; youtu.be / m.youtube.com / extra query items; malformed and
  non-YouTube links skipped; empty list; nil fields); DTO decoding of both
  fields; the URL each platform builds.
- **Stub server fixtures**: a movie with a trailer file (`LocalTrailerCount: 1`
  and a `/Items/{id}/LocalTrailers` answer whose item the fake engine plays),
  a movie and a series with YouTube links only, and a movie with none.
- **UI journeys (full plans, not smoke)**, iOS and Apple TV: the button is
  absent with no trailer; a trailer file plays in the player; a YouTube
  trailer shows the confirmation, Cancel leaves the page as it was, Open
  hands the right URL to the opener; on Apple TV, the not-installed page
  and its buttons. The opener is a seam the harness replaces with a
  recorder (iOS: an `openURL` environment override; tvOS: an injected
  opener that also fakes whether YouTube and the App Store link can open),
  since a test must never leave the app and neither Simulator has YouTube.
- **Accessibility audit**: the new button and both confirmations are covered
  by `AccessibilityAuditTests` on the pages they appear on.

### 7. Documentation

- `CLAUDE.md`: a short "Trailers" section (the decision rule, YouTube only
  through its app, why, and the tvOS URL form).
- `TESTING.md`: the new fixtures and journeys.
- `PRIVACY.md`: a line that a YouTube trailer opens in YouTube (the app,
  or Safari on iOS) at the viewer's request, the app sends YouTube nothing itself, and YouTube's
  own privacy policy applies there. No new SDK, identifier or
  required-reason API.
- `README.md` features list; `Localizable.xcstrings` synced in the same PR.

## Later decision (Benjamin, 2026-12-04)

After testing on device: **a page lists every level's trailer, broadest
first** (the show's, the season's, then an episode's), rather than only the
nearest. On iOS several make a horizontal rail of the same cards, headed
"Trailers", each led by whose it is, then the link's own name; on the Apple TV the film icon becomes a system menu naming each,
as More Actions' Delete does. One trailer keeps the single card or button.
Covered by `AssetDetailViewModelTests`' `trailerChoices` tests and, under
the `showTrailers` UI-test scenario, a journey per platform.

## Left to the builder

- Names and file placement of the new types, within the existing layering.
- The trailer-file error presentation, within each platform's existing
  pattern.

## Out of scope

- Playing YouTube inside the app (approaches 2 and 3).
- A choice among several trailers on one item, or playing every trailer in
  sequence. (Trailers at several levels of a show are listed: see "Later
  decision" below.)
- Trailers on Home, in the Top Shelf, as intros before a film (cinema mode),
  or in downloads.
- A `dionysus://` link for trailers (journeys open the page with the existing
  item link).
- Searching YouTube for titles the server has no trailer for.
