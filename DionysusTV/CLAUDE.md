# The Apple TV app

Loaded when working in `DionysusTV/`. The root `CLAUDE.md` has the target's
shape (what it compiles, `#if DOWNLOADS`); `TESTING.md` has the tvOS suites
and CI. Design, decisions and milestones:
`docs/superpowers/specs/2026-09-29-tvos-app-design.md` (all six milestones
done, 2026-10-18). Facts marked with a tvOS version were measured there; tvOS
26 and 27 behave differently, and 26.0 is the floor.

**Reach a screen by `dionysus://` link, not by remote presses**: on the
Apple TV Simulator `Scripts/deeplink.sh '<link>' <udid>` chooses the
sidebar row as a press would and opens a page, a library's filtered grid, a
Profile page, a show's season or a section's first item focused, or
playback at a time with Playback Stats showing, in one step; a journey uses
`app.open(url)`. Every link is in `TESTING.md`, "Deep links for debugging
and tests"; what the Apple TV does with each is under "Top Shelf" below.
Downloads and chapters aren't on the Apple TV, and those links say so.

**The icon can't be `dionysus.icon`**: actool compiles no tvOS icon from an
Icon Composer file and wants an "App Icon & Top Shelf Image" brand-assets set.
`DionysusTV/Resources/TVAssets.xcassets` is rendered from `dionysus.icon`'s
gradient and glyph by `Scripts/render-tvos-app-icon.py` (ImageMagick); re-run
it and commit the result whenever the iOS icon changes.

## The shell: sidebar and pages

**The shell is a custom sidebar, not tvOS's `TabView` one** (`TVMainView`,
`TVSidebar`), since the system's looks nothing like the prototype (screens 5,
6, 6b). Collapsed, it's a glass icon rail on the left of every signed-in page
(not onboarding, not the player), except Search, where it slides off the left
edge. Open (whenever a row has focus) it's a 520pt glass panel of pill rows,
the page pushed right and dimmed. Profile is pinned at the top (avatar, name,
server; VoiceOver reads "Profile & Settings"), then Home, Search and the
libraries; above five they sit under one "Libraries" row that starts open and
closes in place (`TVSidebarLayout.rows(libraries:librariesExpanded:)`). A
library load that failed at launch is retried whenever the rail takes focus.
Library icons come from Jellyfin's `CollectionType` (the admin's "Content
type"), never the name.

**Every row but the Libraries group is a top-level page** (Benjamin,
2026-10-01). Left from a page's leftmost item, or Menu on a page, opens the
rail on that page's row; Menu with it open has no handler, so tvOS leaves the
app. Choosing a row opens its page, collapses the rail and focuses the page's
first item. Where the shell is and which rows can take focus is
`TVShellNavigation`, unit-tested.

**Every page sits in `TVPageScaffold`.** The shell draws the plum glow once
beneath every page (a page drawing its own faded in with it, showing black
for a frame). A page's own background fills the screen behind the rail; its
content starts right of the rail (`TVShellMetrics.contentInset`, a 56pt gap,
what a focused control's platter needs; at 40pt it was sliced off) and is
clipped there. Home is the exception (`layout: .besideRailScrollingUnder`,
Benjamin, 2026-10-05): its rails keep drawing under the glass when scrolled
right, while each rail's first tile still starts at the inset. Lifting the
clip wasn't enough (a rail's row ended at the inset, so the lazy stack tore
down tiles scrolled past it), and widening the row let tvOS scroll the
focused tile under the sidebar (content margins and safe-area padding both
tried). So Home's rows keep their bounds and build every tile at once
(`TVRail.buildsEveryTile`, an `HStack`). The clip is visual only; check it by
screenshot.

**Only the page on show is built, and the player is laid over it** (Benjamin,
2026-10-01, the app being image heavy). Choosing another page tears the old
one down, and **a page left from the sidebar starts fresh when it's next
chosen** (Benjamin, 2026-10-20; `TVShellNavigation.pageLeft(choosing:)`,
`TVMainView.startFresh`): Search with an empty field, a library with a new
view model (default sort, no filters, at its top; loaded as it's left, so
the grid, not a spinner, slides in as the sidebar closes, and reloaded in
place on return), Home on the hero's Play
with a hard refresh in place (new hero picks and dynamic rails, no spinner).
Choosing the page's own row isn't leaving it: from a page pushed over Home
it only drops the path, and Home, back on show, does a soft refresh (the
curated rails), as after Menu. On iOS a tab keeps its state across switches;
this is tvOS's own call.
`TVPlayerPresenter` presents the player over the page, which stays alive
beneath, so leaving it is immediate with scroll and focus intact. It refuses a
second player while one is anywhere in the presented chain
(`canPresent(over:)`): a second Select on the hero's Play stacked two. The
player used to tear the shell down (`TVPageStack`, removed): the rebuilt page
asked a lazy grid to focus a tile it hadn't built, and anything below the
first screen came back at the top.

### Focus: what cost a debugging session each

- **Collapsed, only the page's own row is enabled**
  (`TVShellNavigation.focusableRows`). The rail's focus section spans the
  screen's height, so Left from any height lands on that row. A folded
  library's row isn't drawn collapsed, so the Libraries row stands in, and
  focus moves on to the library once the panel opens.
- **Each page claims focus itself** (`tvClaimsFocus`): its first item on
  arrival and on each handoff from the sidebar, the remembered one when
  rebuilt. Never with `.defaultFocus`: on Profile it pulled every later move
  back to Switch User, so Change Server was unreachable.
- **Every claim holds the rail until it lands** (`tvPageClaimingFocus`). A
  page claims its spinner, then its first item when data arrives; on tvOS 26
  the spinner's removal makes tvOS pick focus itself before the claim lands,
  and with the rail free it went there and opened it after every sign-in,
  library and search (tvOS 27 honours the claim, so only a 26 Simulator shows
  it).
- **Handing focus from the sidebar to a page needs the focus system asked.**
  Choosing a row holds the rail disabled and calls
  `UIFocusSystem.requestFocusUpdate(to:)` on the window's root; disabling a
  SwiftUI view alone never moved focus. That is what reaches Search's
  keyboard, a UIKit control SwiftUI can't focus. The rail stays held until the
  page reports its claim (`tvPageClaimedFocus`), on a fresh shell too, and is
  released only once focus is in the page, asking again until it is: on a
  loaded CI machine Search's keyboard joined the window after the claim, and
  the freed rail opened over Search (2026-10-09). After three seconds with
  focus nowhere (an empty library) focus goes to the page's row, since Menu
  reaches nothing then; the same goes for focus pushed onto Profile's row
  while the rail is held.
- **Right out of the sidebar returns to the item the page last had**
  (`tvRailReturn`). tvOS picks whatever sits nearest the row it leaves (on
  Home, the hero's Play, however far down focus had been). The shell bumps it
  when focus leaves without a row chosen; the page takes what it had when the
  rail opened, since tvOS's own move lands first and is remembered.
- **The app is built with the tvOS 27 SDK: Xcode 27.1 in CI and the release
  archive, Xcode 27.2 on the Mac (since 2026-11-03).**
  Built with Xcode 26.6, as `release.yml` archived v1.2.0-alpha.4 and alpha.5,
  it ran on tvOS 27 with tvOS 26's focus rendering: a focused button's label
  was drawn light on its white platter, except where the label set `.primary`
  itself (Favorite's heart), which turned black. Nothing in the code or a
  Simulator showed it; a device build from the Mac didn't either.
- **Each page's content is a focus section**, so Right from any row enters it
  (Profile's buttons are level with no row). Left from Search's keyboard stays
  in the keyboard; Menu still opens the rail there.

### Pushed pages

**Detail pages and See All grids are pushed onto a path inside the shell**
(`TVShellNavigation.path`), beside the rail; every tile opens a detail page,
never playback. Menu pops before it opens the rail; choosing a row drops the
path. The root, the top page and the two beneath it stay built
(`TVPageKeepAlive`, Benjamin, 2026-10-01), hidden and disabled, so Menu
returns to a page exactly as it was; deeper ones are rebuilt from their view
model, which the shell keeps per path entry.

- **Pushing and popping hold the rail** (`holdRail()`): the focused tile is
  disabled as its page is covered, and tvOS otherwise hands focus to the rail
  and opens it.
- **A page coming back on show claims its item more than once.** As it's
  enabled tvOS focuses its first item and drops a claim made in the same
  pass, so `tvClaimsFocus` fixes the target when the page is covered and sets
  it until it holds (`tvPageIsOnShow`). Search does the same by hand.
- **A hidden page claims nothing and remembers nothing** (the `tvPageIsOnShow`
  guards), or it would answer for the page above it. A page refreshes its data
  when it comes back on show, without tearing down its views, **and when the
  app returns from the background** (#528: the Apple TV woken after progress
  made on another), unless a player is up or Who's Watching? takes over
  (`ForegroundRefreshBroadcaster`, root `CLAUDE.md`, "Features").
- **A page coming back on show ignores tvOS's focus on its header for a
  moment** (`TVDetailLanding.settling`): tvOS focuses Play before the page
  restores its tile, and taken at its word that scrolled to the top and cut
  off a Continue Watching tile (Benjamin, 2026-10-07). Where focus is once
  the moment ends counts: back on Home's hero by its sidebar row, the move
  to Play fell inside it, and the backdrop stayed hidden until focus moved
  again (2026-12-02).

**Away from its landing view, Menu first takes a page back to it**
(Benjamin, 2026-10-07; `tvMenuReturnsToLanding`): to the top with focus on
the item the page opens on; Menu again pops or opens the sidebar. "Away" is
focus below the header on Home, a movie's and a show's page; scrolled from
the top on a box set, a playlist, a grid and Profile; and focus in Search's
results or on Clear, where Menu goes back to the keyboard with the query kept
(through `tvFocusPageDefault`, the handoff choosing the row uses). At the
landing view the page's handler is `nil`, so the shell's runs. After a long
scroll the lazy stack may have torn the landing item down, so the page
scrolls up first and sets focus until it holds; the grid waits for its scroll
to land.

## Home

**`TVHomeView` runs on the shared `HomeViewModel`**: the hero over a
full-bleed backdrop, then the rails in iOS's order with See All tiles. No
Libraries rail (Benjamin, 2026-10-05): the sidebar lists them. Every tile's
caption always shows.

- **The hero's timer runs only when everything allows it**
  (`TVHeroPager.timerRuns`): more than one item, Auto Carousel on, no Reduce
  Motion, no VoiceOver, not under the UI-test harness, the hero focused, Home
  on show, and no page turned by hand this visit. It waits ten seconds
  (Benjamin, 2026-10-04; iOS uses five).
- **Paging by hand is forward only, and wraps** (Benjamin, 2026-10-04): an
  invisible focus guard right of More Info turns the page when it takes focus
  and hands focus back. Nothing is left of Play, so Left there opens the rail.
  Under VoiceOver the guard isn't focusable; the hero's buttons carry a "Next
  Item" accessibility action instead, which announces the item it turns to
  (focus stays on the button, whose label doesn't change), as iOS's does.
- **The current page dot fills over the interval while the timer runs**, and
  is solid white while stopped (Benjamin, 2026-10-04).
- **The hero holds only titles with a backdrop of their own**: the random
  fetch asks for `ImageTypes=Backdrop` (Benjamin, 2026-10-04), on iOS too,
  since the view model is shared. The logo crossfades with the backdrop
  (`TVHeldImage` keys each picture's view, so old and new overlap).
- **Play on a series plays an episode** (`TVHeroPlayTarget`): its Next Up, or
  the first episode of a show never started.
- **Leaving a player started from the hero lands on the title's detail page**
  (Benjamin, 2026-10-04), pushed over Home so Menu goes back to the hero
  (`tvOpenDetailBeneathPlayer`). It's pushed beneath the player and counts as
  not on show until the player closes, then claims Play as a page coming back
  does. Full-screen presentation takes the page out of the window, cancelling
  its `.task`, so `AssetDetailViewModel.loadIfNeeded()` loads in a task of its
  own (as `HomeViewModel` does); cancelled, a show's episode lookups failed
  quietly and it loaded with no Play.
- **More rails load for as long as the spinner below them is built**, in a
  loop, each batch in a task of its own (Benjamin saw it spin for good,
  2026-10-05): a batch whose candidates were all too thin, one that didn't
  move the spinner out of the lazy stack, or an appearance mid-load left
  nothing to ask for the next batch. (iOS's `ScrollBottomObserver` exists for
  the same reason: a row's appearance isn't a reliable trigger.)
- **Rails are keyed by title**, in focus ids and `ForEach`: a rail's id is new
  with every refresh, and Home refreshes when it comes back on show, so keyed
  by id the rails were rebuilt, scrolled back to their start, and focus
  couldn't return to a See All.
- **The hero sits outside the rails' `LazyVStack`**, so Menu-to-landing's
  focus write always names a built view (see "VoiceOver").
- The hero's height is the detail pages' (`TVDetailMetrics.headerHeight`), so
  Play lands without a nudge, and the page returns to its top when focus goes
  back up. The backdrop fades out once focus is below the hero, leaving the
  plum glow, and back in when focus returns (Benjamin, 2026-10-04).

## Detail pages

**On a detail page Down walks a row at a time** (Benjamin, 2026-10-02): the
actions, Cast & Crew, More Like This, Details. Select on a cast tile opens
the person's page (`TVPersonPage`, #18) when Jellyfin gave the credit an id. The action row's focus section
spans the page's width (`TVDetailActions`); hugging its buttons, Up from a
cast member right of Favorite found nothing. Details is a summary; Select
opens the full list over the page (`TVFullDetailsView`: iOS's Details rows and
every audio and subtitle track, per version, in focusable sections, since a
tvOS scroll view moves only with focus). The backdrop blurs and dims once
focus is below the header.

**While focus is in the header, the page sits at its top** (Benjamin,
2026-10-02; `TVMovieDetailView.restoreLanding`, shared as `tvDetailLanding`
with `TVDetailMetrics.headerHeight`):

- **The header's height is what makes the top the landing position.** Too
  tall and tvOS nudges the page down as Play takes focus: 60pt at 860, 16pt at
  800, 4pt at 784, none at 776 (measured frame by frame). Measure before
  changing `headerHeight`.
- **The header holds space for what arrives late.** A tile hands the page a
  lighter copy of the item; badges, credits and sometimes the overview come
  with the full fetch, seconds later from a cold server. Those rows keep their
  space and text rows reserve their full line count, so the logo doesn't
  jump.
- **tvOS's own focus scroll can start after ours and win**, at no fixed delay,
  so the page is also sent back whenever a scroll comes to rest
  (`onScrollPhaseChange`) with focus in the header.
- **`ScrollPosition` measures from the inset top**:
  `contentOffset.y + contentInsets.top` is zero at the top; scrolling to the
  raw offset sat 60pt high.

**Shows, box sets and playlists have their own pages** (`TVDetailPage`
chooses by kind), all on `AssetDetailViewModel`.

- **A show's episodes live in `TVSeasonEpisodesModel`**, a season at a time
  (iOS keeps them in a view; here the shell rebuilds pages).
- **Play is drawn before the show's episode is known**
  (`TVDetailActions.isResolving`), or focus lands on Watched and Play appears
  beside it. With nothing to play, Play goes and focus is sent to Watched
  (left alone, tvOS moved it up to the synopsis).
- **The season tabs follow focus** (Benjamin, 2026-10-02): the focused tab is
  the season on show, no Select. Into the tabs, focus goes to the season on
  show, not the tab nearest the control left (Season 2 from Play), as the
  row's default focus at `.userInitiated` priority: redirected after tvOS's
  own pick, that tab drew focused for a frame (Benjamin, on device,
  2026-10-05). The redirect stays as a fallback.
- **A show's format badges are the episode's that Play starts**, read from the
  season's episode list (fetched with `detailFields`), since a series has no
  media source. The row's space is always held.
- Below the episodes: Cast & Crew (`TVCastRail`; the episode's own people when
  on one), More Like This and Details (`TVDetailsPanel`): the episode the page
  is on, else the one Play starts, named beside the heading (Benjamin,
  2026-10-02), never the show, which has no file.
- **A show's page is on the series or on one of its episodes.** An episode
  tile from Home opens it on that episode; Select on an episode in the rail
  turns the page to it in place with focus on Play (Benjamin, 2026-10-02;
  `chosenEpisodeID`). On an episode, its name, overview, Details and Play are
  the episode's. Not a push: Menu leaves the show.
- **Watched and Favorite act on the episode Play starts, never the show**
  (Benjamin, 2026-10-25: Watched on the show marked every episode). The show
  is the target only when there's nothing to play. An episode chosen from
  the rail lives in `TVSeasonEpisodesModel`, which the view model's patch
  doesn't reach, so a successful write is laid over its lists
  (`applyStatus`) until a refetch agrees or a playback session ends. iOS
  differs: its heart and eye are Show/Season/Episode menus.
- **A show page's imagery follows what it's on** (`TVShowDetailView.artItem`):
  the episode; on the series, the episode Play starts (Benjamin, 2026-10-05),
  so per-season art shows the right season's; otherwise the show. A season
  tab taking focus changes nothing (browsing isn't choosing). That covers the
  backdrop, logo and side image. The episode→season→show fallback is
  Jellyfin's: it names the nearest ancestor with a backdrop or logo on every
  item (`MediaItem.backdropImageURL`/`logoImageURL`). What's on screen is held
  until the next image loads, then faded (`TVHeldImage`).
- **Box set tiles open detail pages; playlist rows play**, with the playlist
  as the queue. Over a backdrop neither has the tall header, so the backdrop
  blurs by scroll offset (`tvDetailDimsWhenScrolled`). Without one the header
  takes the first screen with the poster beside the title
  (`tvDetailHeaderFrameWhenNoBackdrop`, Benjamin, 2026-10-05); a playlist's
  Play sits at its foot.
- **An empty page shows a message that takes focus**
  (`TVDetailEmptyMessage`), **and a page still loading does the same with its
  spinner** (`TVDetailLoading`, on every detail page and on Home and a
  library): with nothing focused, Menu reaches nothing, and the shell's
  three-second fallback opened the sidebar, where Menu left the app.

**More Actions (`TVMoreActionsButton`, ⋯ after Favorite on a movie's and a
show's page) is iOS's Add to Playlist and Delete** (Benjamin, 2026-10-21),
offering the same targets in the same words (`AssetActionTargets`, shared
with iOS's `AssetActionsButton`) on the shared `AssetDetailViewModel` and
`AddToPlaylistViewModel`.

- **A system `Menu`, then the app's own pages**: Benjamin chose this hybrid
  over a full-screen list and over menus throughout. The menu has iOS's
  shape (one target a row, several a submenu naming each, Delete last below
  a divider). Add to Playlist opens `TVAddToPlaylistPage` and Delete its
  question (`TVConfirmation`), each a full-screen cover Menu closes onto ⋯.
- **The menu gives focus back about 1.3 s after it closes** (1.28 s on the
  tvOS 27 Simulator, against 0.61 s for a cover), nothing focused between;
  accepted for the native look. The UI-test harness turns animations off,
  which hides it (0.27 s for both): measure without
  `-UITestDisableAnimations`.
- **On a show the targets are built from the page's own item**, not
  `viewModel.item`: an episode chosen in place lives in `chosenEpisodeID`.
  Show, season on show, and the episode Play starts: Next Up on the series
  (`showPlaybackEpisode`, offered since Benjamin asked, 2026-10-26; it was
  held back as a destructive-safety rule), the page's own on an episode.
  Deleting an episode chosen in place, or Play's on the series, stays on
  the show (Play moves on) with focus on ⋯; deleting the season on
  show moves the tabs to one that's left. Deleting the page's own title pops
  it (`tvPopPage`), and deleting a show's last episode or season pops to the
  root (`tvPopToRoot`; Jellyfin drops the emptied show), as
  `DeletionOutcome` says.
- **All Watched (#437) is the Delete submenu's last row, below a divider**,
  as on iOS (root `CLAUDE.md`, "Deleting a season"). Its label is localized
  and tvOS 27 strips a submenu row's identifier, so
  `MoreActionsJourneyTests` takes it as the lowest row there.
- **Both pops are bound to the page that asked** (`TVMainView` sets them per
  pushed page): a slow delete (a folderless season goes episode by episode)
  can land after Menu has left the page, and popping whatever was on top
  then took the user off a page they'd since opened.
- **After a deletion the show page keeps only the seasons that still exist**
  (`TVSeasonEpisodesModel.retain`): the one on show and the chosen episode's,
  refetched. The chosen episode can sit in another tab's season, and a
  deleted season's cached list kept it found, so the page stayed on an
  episode that was gone.
- **Confirmed work runs from the question cover's `onDismiss`**, so nothing
  closes or pops a cover while the question's own is still going.
- **The toast is iOS's** (`ToastHost`, hosted by `TVMainView` above the
  pages), so "Added to …" outlives the cover it closes.
- **The picker's scroll view doesn't clip** (`.scrollClipDisabled()`): a
  focused row grows past the 900pt column, and clipped, its rounded ends were
  cut off (Benjamin, 2026-10-21).
- **In XCUITest a `Menu` reports focus on an unnamed child, and a menu row's
  focus on the `Cell` around it; on tvOS 27 a submenu's rows have no
  identifiers** (set on the Button or its Label alike; tvOS 26.5 keeps them),
  only their labels. `MoreActionsJourneyTests` reads focus through
  `isFocused` and finds submenu rows by identifier or the stub's titles.

**Versions (#289): "Choose a Version" is a page, not a dialog**
(`TVVersionPickerPage`): a full-screen cover in `TVConfirmation`'s shape,
the title beneath the heading and one wide button a version, the remembered
one marked "(Last Played)" and focused, else the first. A tvOS
`confirmationDialog` is a system sheet whose buttons can't be given
identifiers on tvOS 27 (as a `Menu`'s submenu rows can't), and which says
nothing about where focus starts. When it asks is iOS's rule, shared
(`MediaVersionChoice`).

- **Every user-started play asks through `tvVersionedPlayback`**: Play and
  Restart (`TVDetailActions`), a playlist's Play and rows, and the Home hero,
  which has no detail view model and decides through `MediaVersionResolver`
  directly (`TVHeroPlayTarget` returns the item, for its resume point). Menu
  plays nothing and returns focus to the button that asked; an answer plays
  from the cover's `onDismiss`. A decision that lands after the page was
  covered or torn down is dropped: nothing plays without a fresh press.
- **Auto-advance asks over the player** (`TVPlayerHostController
  .advanceToNextItem`): the player's own `nextItemVersionChoice`, else
  decided afresh (`decideNextVersion`; nil is never "play the default").
  To ask, the host pauses, drops the Next Up card and presents the page with
  UIKit over its top controller (a SwiftUI cover would take Menu); a choice
  plays in place, Menu closes the player.
- **The Top Shelf's Play carries `from=topshelf`** and follows the page's
  rule (`AssetDetailViewModel.linkVersionDecision`), asked over the title's
  page from `TVMainView`; every other play link never asks.

**A title with no backdrop shows its poster or thumb beside the title**
(Benjamin, 2026-10-02; `TVDetailHeaderArt`): a movie's, box set's or
playlist's poster; a show's or episode's thumb, failing that an episode's
still or a show's poster. It sits in the header and scrolls with it, and the
page draws no backdrop, leaving the glow. A poster stands at the header's
foot; a thumb or still is wide enough to reach the synopsis there, so it sits
top-right (Benjamin, 2026-10-07). A backdrop loading or failed draws nothing
(`AsyncRemoteImage.showsPlaceholder`). The art is an accessibility element
with a label, not hidden, or XCUITest can't see it.

The player reports where it stopped (`TVPlaybackSession.end()` returns the
outcome once, through `TVPlayerPresenter.present(_:queue:client:userID:onClose:)`),
so the page beneath shows the new resume point at once.

## Library and See All grids

**A library's page and a See All grid are `TVCollectionGridView`** on the
shared `CollectionGridViewModel`: a title and count, the five cascading
filter pills with iOS's symbols (filled or struck while set), Reset while any
is set, the sort pill at the right, and six columns of posters with captions
always shown (Benjamin, 2026-10-02).

- **The posters are a UIKit collection view** (`TVPosterCollection`), for the
  system's alphabet index, offered only while sorted by title
  (`indexTitles(for:)`, letters from `TVAlphabetIndex`, Z→A with "#" last when
  descending, so the bar runs the grid's way; Benjamin, 2026-10-05). SwiftUI's
  `sectionIndexLabel` is for `List` only.
- **Each cell is the system's `TVPosterView`, not the app's SwiftUI tile.**
  Hosted in a cell, the SwiftUI tile held focus UIKit couldn't see: Up from
  the top row went nowhere, and releasing the index left every button dead
  (Benjamin, 2026-10-03). Badges and the loading glyph are SwiftUI hosted in
  the artwork's `overlayContentView`, so they lift with it. The caption is the
  system's labels restyled (`TVCaptionedPosterView`): semibold over a
  secondary caption2, one line each, leading-aligned by a footer subclass
  (`TVLeadingCaptionFooter`), the style put back on every focus change.
- **A cached image is set a pass later, as a fetched one is**
  (`TVPosterCell.show`). Set while the cell was configured, the poster kept
  its artwork uninset and the focused poster ran over its caption, on every
  return to a cached grid. **Until artwork arrives, or with none, a clear
  stand-in image is set the same way** (`showStandIn`): with no image the
  system draws the artwork uninset, larger than its neighbours. The stand-in
  is drawn at 32 bits a pixel: left to choose, the renderer drew it at 16,
  which the poster's focus shadow reads past the end of (a crash, 2026-10-19).
- **The poster's size is chosen for the art's shape, not the tile's**
  (`TVTileMetrics.gridPoster`/`gridLandscape`). `contentSize`'s width is the
  focused artwork's, its height the unfocused artwork's; the artwork grows
  40pt on its longer side on focus, so at rest it's narrower than the width,
  and filled. At 382 × 215 a show's thumb drew 342 × 215 and its logo lost
  its ends (Benjamin, 2026-10-19), so landscape is 382 × 192 (342 × 192 at
  rest, 16:9) and posters 240 × 320 (about 213 × 320, 2:3). Measured,
  `TVPosterCellTests`. The captions sit 6pt below where the system puts them
  (`TVLeadingCaptionFooter.extraTopMargin`), since a focused poster tilted
  fully down touched its title, and rows are 30pt apart (about 58pt from a
  caption to the next row; Benjamin, 2026-10-19).
- **The posters follow ancestor focus, and SwiftUI focus counts as an
  ancestor's** (`TVPosterCollectionView.didUpdateFocus`, measured
  2026-10-12). While SwiftUI holds focus (the sidebar, the pills, a page
  pushed over the grid) the root hosting view reports `isFocused`, so a poster
  built or left under it takes the focused look, and UIKit tells only the
  posters on the focus chain when focus moves. On tvOS 26 that drew every
  poster of a freshly opened grid at its lifted size, over its caption; on 26
  and 27 the poster focus last left kept its caption lowered. So when focus
  enters the grid from outside, every other visible poster is made to look
  again: its `adjustsImageWhenAncestorFocused` turned off and on (the
  artwork), and that focus update handed to it (the caption). Turning the
  setting off for good draws the artwork flat, square and uninset, with no
  lift. **Known issue, tvOS 26 only** (Benjamin, 2026-10-12: every tvOS 26
  device can update to 27): while focus is outside the grid, the poster it
  left still looks focused, and posters reloaded from the header (a sort or
  filter) are drawn lifted until focus comes back down. tvOS 27 fixed the
  artwork; closing it on 26 would need a poster that draws its own lift.
- **Focus is put on a poster through SwiftUI, not UIKit.** A focus update
  requested of a cell while SwiftUI holds focus in the header was refused
  every time. So the grid is its scope's default (`prefersDefaultFocus`),
  `TVPosterCollectionView.preferredFocusEnvironments` names the target cell,
  and `resetFocus` asks, followed by a focus update from the window's root (the
  reset alone left focus on the rail one time in four): on arrival, a handoff
  from the sidebar, and back on show, held until it sticks. Focus inside the
  grid is remembered from the collection view's own updates.
- **The header (title, pills, open list) is SwiftUI drawn over the grid**,
  offset by its scroll; inside a cell it would be another SwiftUI hierarchy
  from the page's focus state. A pill taking focus scrolls the grid to its top.
- **The pills aren't SwiftUI `Menu`s** (`TVDropdownPill`, `TVDropdownList`). A
  tvOS `Menu` gives focus back about 1.3 seconds after a choice, with nothing
  focused between; ours closes with focus on the pill the next frame
  (Benjamin, 2026-10-02). The open list is laid over the page from the pill's
  bounds, not hung from it, since the pill row is a focus section that
  confines movement to its frame; focus is held on the pill a moment after a
  choice while the grid reloads. Menu closes an open list, as does focus
  leaving it. **Leaving is judged by UIKit's focus, not the page's focus
  state** (`TVScrollFocusWatcher`): holding Down on a long list (a Studio
  list runs to 500) hands focus to the system's fast-scrolling bar, which
  the focus state reads as nil, and taking that for leaving closed the list
  onto the grid (#475). The bar runs to the end and, let go, hands focus to
  a row on screen there. Hiding the index (`indexDisplayMode`) doesn't stop
  it taking focus. A pill's text is one line, cut with an ellipsis past 260pt
  (`TVDropdownPill.maxTitleWidth`).
- **Reset appears only while a filter is set** and clears all of them; focus
  then goes to the first pill.
- **A cell answers `canBecomeFocused` itself (false).** Left to UIKit, the
  collection view could reload its data to answer, and asked while a See All
  grid was popped with a poster focused, that reload reused the focused cell
  and UIKit's focus system aborted the app. A list change is reloaded at once
  (`reloadData`, then `layoutIfNeeded`).
- **The grid reloads when it comes back on show** and keeps its place. A title
  that drops out (marked watched in an Unwatched grid) hands focus to the
  tile that took its place. Focus placement looks its target up by id every
  attempt: an index path kept across that reload was past the end and
  `scrollToItem` aborted the app. A refresh keeps the scroll position; a
  change from the header (filter, sort) starts at the top.

## Tiles

- **Every rail and grid chooses one tile shape** (`TVTileShape`, Benjamin,
  2026-10-05): posters when every item is movie-like, landscape thumbs when
  any is a show or episode (`MediaItem.usesLandscapeRailTile`, as iOS's
  rails), so a mix is landscape. On Home, More Like This, box set members,
  playlist rows, Search's rails and the grids, where landscape is four 16:9
  columns (`TVTileMetrics.gridLandscape`). A grid's shape comes from every
  item, not the filtered ones. (iOS's own library grid is always posters.)
- **An episode tile carries its show's logo bottom-left**
  (`TVEpisodeLogoOverlay`, as iOS's `episodeLogoOverlay`; Benjamin,
  2026-10-05), over a bottom gradient, raised clear of the progress bar.
  Only episodes, only when Jellyfin names a logo up the chain
  (`TVEpisodeLogo`); no text stands in.
- **A tile's caption moves down with the artwork's lift while focused**
  (`TVTileCaptionText`, `TVTileMetrics.captionLift`; Benjamin, 2026-10-04):
  `.card` grows the focused artwork about 10% (a 375pt poster's bottom drops
  19pt), and the poster ran over a caption left in place. The grid's system
  posters do this themselves.
- Tiles speak their badges as an accessibility value ("Watched",
  "Favorite"), since the badges are drawn.

## Search

`.searchable` draws its field only inside a navigation container, so Search
sits in a `NavigationStack`. It lists every kind the server returns as rails
by type in a fixed order, Other last (`TVSearchGrouping`). While the field is
empty it shows Recent Searches: the results last opened (the history
`SearchViewModel` shares with iOS), grouped into the same rails under one
heading with Clear beside it (Benjamin, 2026-10-04); with none, iOS's "Search
Your Library" placeholder. **The recent rails are keyed apart from the
results'** (`recentKey`): sharing ids, the lazy stack kept a results rail on
screen once the field was emptied. Its tiles have no badges (search hints
carry no user data). **Choosing another page from the sidebar leaves Search,
which starts fresh** (Benjamin, 2026-10-04; every page does, see "The shell");
a detail page pushed from Search keeps the query.

**Limitation: the system search UI must be full screen** (Benjamin,
2026-10-04). `.searchable`'s field, keyboard and hint are laid out for the
window's width: beside the rail, every inset, width and scale tried (tvOS 27)
lost the first keys, ran the hint off screen or cut it at the container. Our
own field would lose dictation, Continuity Keyboard and suggestions. So Search
uses the system's full-screen layout (`TVPageScaffold(layout: .fullScreen)`),
and the shell slides the collapsed rail off the left edge
(`TVShellNavigation.hidesCollapsedRail`; 400pt, since at its frame's width
some glass still showed), with a chevron mid-left saying where it went
(`TVEdgeChevron`, `showsEdgeChevron`). Menu, or Left from a result in a rail's
first column, slides the sidebar in on Search's row; Right hands focus back
as choosing the row does (`handFocusToPage`), since tvOS finds nothing right
of the row by itself. A page pushed from Search has the rail as usual.

The Simulator's on-screen remote sends Select as a keyboard Return, which the
system keyboard takes as a typed Return, so Select types nothing there; a
Siri Remote press (and XCUITest's remote) does.

## Profile and settings

**Profile is the only way to settings** (`TVProfileView`, prototype screen
11): the avatar, name, server, address and both versions on the left; the
settings as rows on the right (`TVSettingsRow`), in iOS's sections minus
Downloads, Theme and 3D Depth Effects: Account (Switch User, Approve Quick
Connect Code while the server has it on, Sign Out, Change Server), Apple TV
Users, Appearance (Auto Carousel), Playback (Next Episode Countdown, Chapters
in Scrubber, Audio Offset, Advanced), Spatial Audio and About (License,
Privacy Policy), with iOS's footers.

- **Spatial Audio is a section of its own under Playback, as on iOS**
  (Benjamin, 2026-10-19): Dolby Atmos and DTS:X as Spatial Audio, each an
  on/off row, and while on a "Dolby Atmos Speaker Layout" / "DTS:X Speaker
  Layout" row (named apart, never two rows with one label) opening a
  `TVSettingsPicker` page of that format's layouts. Both pickers mark 7.1.4
  "(Default)" (`SpeakerLayout.optionLabel`; Benjamin, 2026-10-20). The
  section ends in an About Spatial Audio row opening a `TVTextPageView` of
  `SpatialAudioHelp` (iOS's Learn More sheet; Benjamin, 2026-10-23), then a
  one-sentence footer: the full text as a footer was also every row's spoken
  hint. Stored in the shared keychain like
  the audio offset. `Core/Playback/CLAUDE.md` has how it plays.

- **Audio Offset opens a page of its own** (`TVAudioOffsetPage`): the value
  large, − and +, Reset to 0 ms. **Holding Select on − or + repeats** (every
  0.1 s after 0.4 s, Benjamin, 2026-10-18): a tvOS button doesn't repeat by
  itself, so each sits under `onLongPressGesture(minimumDuration:perform:onPressingChanged:)`,
  and the press that ends a hold doesn't add a step of its own.

- **Night Mode opens a cover of its own** (`TVNightModePage`, after Audio
  Offset): the player's Night tab as settings rows (Night Mode and Night
  Audio on/off, Volume Limit and Brightness as `[0%] [−] value [+] [100%]`,
  each control a focus stop with Audio Offset's hold-to-repeat), then
  Schedule and, while it's on, Turn On and Turn Off as `[−] 22:00 [+]` in
  the same row (`TVNightStepperRow`; Benjamin, 2026-11-16, since tvOS has
  no `DatePicker`): 15 minutes a press, wrapping past midnight, so neither
  button is ever dimmed, and an off-grid time steps to the next or previous
  quarter hour (`NightModeTimeStep`); 12- or 24-hour per the locale. Up/Down
  keep the − or + column. Under VoiceOver each level and time is one
  adjustable element. Equal times show a note, plain text rather than a
  footer so VoiceOver reaches it. The schedule's rules are
  `NightModeController.setSchedule`'s, shared with iOS. Its settings live in
  the shared keychain, so launch arguments don't reach them here (they do on
  iOS).

- **Select on an on/off row flips it; a setting with more choices opens a page
  of them** (`TVSettingsPicker`, Benjamin, 2026-10-05): the countdown,
  Streaming and Max Streaming Bitrate. The current choice is ticked and
  focused; Select picks and closes, Menu closes unchanged. Not a SwiftUI
  `Menu`, for its late focus return. A row's value is its accessibility value,
  which is localized, so journeys compare it before and after, never to "On".
- **A row that opens a page shows a chevron** (Benjamin, 2026-10-05), beside
  its value when it has one. Advanced has none to preview.
- **Sign Out forgets the account on this Apple TV**
  (`AppState.signOutForgettingAccount()`); Switch User keeps it, one press
  away on Who's Watching? (Benjamin, 2026-10-01). Sign Out and Change Server
  ask first (`TVConfirmation`, Cancel focused; Benjamin, 2026-10-05), and both
  rows are red: a red title on the resting glass, a red platter with a white
  title in focus. **The rows draw their own platter**
  (`TVDestructiveRowStyle`, sized to the system row's, measured on 26.5).
  The system can't: its destructive role draws a red title on a red platter
  at rest on tvOS 26 (Benjamin, 2026-10-11), and a red tint does the same.
  Taking the role only while focused showed the grey platter for a frame as
  focus left the row, on 26 and 27 (Benjamin, 2026-10-13): SwiftUI's focus
  moves a frame before the system's platter does, so a look that mixes the
  system's platter with focus state races it. Check a change here by
  recording the Simulator and reading it frame by frame.
- **Each sub-screen is a full-screen cover** (Advanced, Quick Connect
  approval, the two text pages, the two questions), so Menu closes it onto its
  row; a push would put the sidebar beside it.
- **License and Privacy Policy are cut into focusable paragraphs**
  (`TVTextPageView`), since a tvOS scroll view moves only with focus; both
  files are bundled into `DionysusTV` (`project.yml`).
- **Every Playback setting works on tvOS.** The chapters and stats keys live
  in `PlayerPreferenceKeys.swift` with the carousel's, since tvOS doesn't
  compile the iOS player views; Show Playback Stats Button keeps iOS's
  default (on in debug builds, off in release).

## Top Shelf

`DionysusTVTopShelf` fills the shelf above the app's icon with an `.actions`
carousel: the **first 3 Continue Watching** items, then Next Up not already
shown, then Recently Added, 10 at most, a show once and nothing without a
backdrop up its chain (Benjamin, 2026-10-14; `TopShelfContentBuilder`). A
source that fails is left out and the rest shown.

- **A show once includes Latest's own entry for it**: Latest groups a TV
  library's new episodes into the Series, which has no `seriesId`, so the
  builder keys a show by the Series' id or an episode's `seriesId`.
- **Recently Added draws on Home's libraries**: the first Movies and the first
  TV Shows library, each asked for by its id, newest first across both
  (Benjamin, 2026-10-16), a grouped show dated by its newest episode
  (`DateLastMediaAdded`), not its own `DateCreated`. Unscoped,
  `/Items/Latest` draws on every library, music and books included, and on
  the demo server it once answered four music albums.
- **Its actions are deep links** (the shared `DeepLink` and `DeepLinkRouter`
  in `Core/DeepLinks/`, applied by `TVMainView.apply(_:)`): the display action (Select, More Info) opens the
  title's page (`dionysus://item/<id>?server=<id>`), the play action (Play,
  Play/Pause) plays over that page (`dionysus://play/…`), so Menu lands on
  the page. A play link plays what the page's Play would
  (`AssetDetailViewModel.linkPlaybackRequest`, shared with iOS: a playlist
  its Play target with the rest queued, a collection its first title), with
  the link's start, version, tracks and Playback Stats for that session
  (`PlaybackLinkOverrides`). A link waits while the session restores, is
  held through sign-in for up to 10 minutes, and is refused for another
  server or user. Applying one takes a few awaits, and
  after each it stops unless the same user is still signed in
  (`DeepLinkRouter.canFinish`): returning after a while, tvOS can hand the
  app the link before Who's Watching? signs out.
- **Links to places choose their sidebar row as a press would**
  (`TVMainView.applyPlace`), then fill the page: Search's query (run at
  once, as Search's page may not exist yet to see it change), a library's
  grid built from the link (`DeepLinkLibrary`) in place of the fresh one the
  row would start, and Profile's page as the cover its row opens
  (`TVProfileView.open`: Advanced, License, Privacy Policy, Quick Connect
  with the code filled, never approved). Profile's panes are all one page
  here, so `profile/playback` simply opens Profile. Downloads aren't on the
  Apple TV: those links land on Home and say so.
- **An item link's season and section focus the page's item**
  (`TVLinkedItemOptions`, held by the shell for the pushed page until the
  page has applied it): Season N's tab, or a section's first item, which
  scrolls the page there (`tvDetailLanding`). Set once, it lost to the
  page's default claim and the shell's focus handoff, so it's set again
  until it has held for half a second (three at most). **The link is
  cleared only after that hold**: it keys the applying task, and clearing
  it first cancelled the hold after one pass (#462). Chapters aren't on
  the Apple TV's pages, and a link to them says so.
- **`server?url=` (DEBUG builds only) is applied by `TVRootView`**, not the
  shell: it fills Find Your Server's address field (past the welcome) and
  focuses it, and only while no server is set up. With one, it's refused
  (said by a toast only when signed in), since it never forgets a server.

- **The text is drawn into the art.** tvOS 27 draws no text over a
  third-party carousel in either style (`.details` shows the bare image), so
  the extension composites the title's logo (or its name in bold), the
  context line and, for Continue Watching, "1h 45m remaining" (Benjamin,
  2026-10-14; not a bar) onto the backdrop: `TopShelfArtworkLayout`,
  `TopShelfArtworkRenderer`, `TopShelfArtworkComposer`. The block sits left,
  clear of full screen's left arrow and Play/More Info, and above the compact
  shelf's app dock. Art is cached in the App Group by `artworkKey`; bump
  `artworkVersion` when the drawing changes.
- **No UIKit in the renderer, and mind the memory.** On Bedroom the
  extension had about 21MB free, 17MB after a backdrop download, and a UIKit
  render (`UIGraphicsPushContext`, `UIImage.draw`, `NSString.draw`) died at
  its first draw every time while working on the Simulator. The renderer is
  Core Graphics and Core Text only, draws at **1280 wide** (1920 died on
  every render on Bedroom; 1600 left about a megabyte; Benjamin judged 1280
  sharp enough, 2026-10-14), decodes images straight to the size drawn, and
  draws one item at a time within a 6s budget; it draws nothing if even 1280
  won't fit what's free (`pixelWidth`). A render that kills the extension
  leaves a `.rendering` marker: the next load marks that item `.failed`
  (plain backdrop from then on) and draws nothing new, so a death costs one
  blank load, not one per item. **Loads run one at a time**
  (`TopShelfArtworkComposer`'s `Serial`): the app asks for a refresh on every
  return, and a second load during a render took its marker for a death. A
  load that found nothing leaves the cache alone.
- **It shows whoever last used Dionysus, not the current Apple TV profile.**
  On Bedroom with two profiles the extension read the *default* profile's
  keychain on either, with or without the user-management entitlement
  (spike, 2026-10-14), and `TVUserManager.currentUserIdentifier` is
  deprecated. So the app mirrors its session (server, user, token, device id
  and name) into the user-independent keychain whenever its phase settles or
  it becomes active (`TopShelfRefresh.appStateChanged`, from `TVRootView`),
  and deletes it when signed out. After a profile switch the shelf shows the
  previous person's rows until Dionysus is opened (Benjamin's call).
- **It presents the app's own device id with the token**
  (`DeviceIdentity.adopt`): `DeviceIdentity` lives in the app's
  `UserDefaults`, which the extension can't read, and a token sent with
  another device id risks Jellyfin revoking the session. It never signs in:
  no copy, a 401 or a slow server (8s, `TopShelfLoader.timeout`) shows the
  static Top Shelf image.
- **Refreshes**, besides tvOS's own schedule: a playback session ending
  (`TVPlaybackSession.end()`), a watched toggle, and every mirror write.
- **Build traps:** Xcode links a `tv-app-extension` with
  `-e _TVExtensionMain`; `TVTopShelfContentProvider` needs
  `OTHER_LDFLAGS: -e _NSExtensionMain` (as Sodalite), or the extension exits
  at launch and the shelf shows the static image. The `async`
  `loadTopShelfContent()` override doesn't compile under Swift 6, so the
  provider uses the completion-handler one. Art is set at `.screenScale2x`
  only, the scale Apple TV renders (Sodalite).
- **The provider only carries the reply**: the load and the carousel are
  `TopShelfCarousel`'s, in `DionysusTV/TopShelf` so the app's unit tests run
  it over the stub server (`TopShelfCarouselTests`, TQ-25). Put new shelf
  logic there, not in `ContentProvider`, which no test reaches.
- **Each target has its own privacy manifest** (root `CLAUDE.md`): the app's
  declares UserDefaults and system boot time (the player's `systemUptime`
  clocks), the extension's UserDefaults.
- **The extension stays UI-free:** it compiles `DionysusTV/TopShelf`,
  `Core/Networking` (less discovery and the image loader), `Core/Models`,
  `Chapter.swift` and the keychain and session files (`project.yml`). Code
  that needs SwiftUI or UIKit goes in `DionysusTV/Shell`.
- **Reading what it did on a device:** device logs aren't reachable over the
  network here, but `xcrun devicectl device copy from --domain-type
  appDataContainer --domain-identifier com.imbenjamin.dionysusplayer.topshelf`
  reads the extension's container, so a temporary step log written to
  `Library/Caches` (tvOS refuses writes to `Documents`) shows how far it got
  and `os_proc_available_memory()` at each step.
- **Checking it:** the Simulator has no Apple TV profiles and refuses extra
  ones, so per-profile behaviour is checked on Bedroom. A UI-test run leaves
  the Simulator signed in to the stub, so the shelf fails to load until it is
  re-pointed.

## Onboarding and accounts

**Launch runs from the launch screen to the splash without a cut**, as on
iOS (Benjamin, 2026-10-24): `Resources/LaunchScreen.storyboard` is iOS's
(`LaunchGlyph` on `LaunchBackground`) at TV size, and `TVSplashView`, shown
while the session restores, starts on the same burgundy with the glyph drawn
at the same 300pt in the same place, then fades the brand mesh in and
crossfades into what follows. The storyboard's 352pt frame and its 2pt/3pt
nudge come from the two SVGs' viewBoxes (`TVSplashView.glyphSize`); measure a
change there from the files, not from screenshots, which catch tvOS's zoom
from the icon mid-way. The `slowSignIn` UI-test scenario holds the splash.

**Find Your Server's Rescan** appears once a scan is over and scans again from
an empty list (`ServerSetupViewModel.rescan()`, Benjamin, 2026-10-05); iOS's
Scan Again keeps the old list until the first answer. Once the address field
is open, Enter Server Address heads it as text. **The field claims focus
until it holds**: the button it replaced goes, so tvOS hands focus to the
server list's default, which beat a claim made as the field appeared.

**A discovered HTTPS server whose certificate fails gets iOS's HTTP fallback**
(#429; the logic is the shared `ServerSetupViewModel`'s, `Core/Networking/CLAUDE.md`).
iOS's two alerts are covers here: `TVHTTPPortPage` when nothing answers on
8096 (the field focused; a silent port brings it back saying so), then a
`TVConfirmation` with Cancel focused. `TVServerSetupView` mirrors the view
model's `httpPortRequest`/`insecureFallbackOffer` into one cover and acts on
the answer from its `onDismiss`, so the confirmation never presents while
the port page is still closing; Cancel or Menu leaves the certificate error
on screen.

**Trusting the certificate is the first answer** (#466; the logic is the shared
`ServerSetupViewModel`'s and `AppState`'s, `Core/Networking/CLAUDE.md`). `TVCertificateTrustPage`
is a cover with the certificate's details, **Cancel focused** (a stray Select
trusts nothing), mirrored by `TVServerSetupView` as the HTTP pages are; Use
Unencrypted HTTP follows into the pages above. `TVCertificateWarningPage` is
the changed-certificate warning, shown by `TVRootView` over everything, **Not
Now (Stay Offline) focused**; Menu is Not Now, and trusting and Change Server (Profile's question) ask first
(`TVConfirmation`, Cancel focused). Each certificate is one focusable section,
since focus is the only way VoiceOver reaches text. **While the warning
stands no shell page is on show** (`TVMainView`'s `tvPageIsOnShow`), so none
claims focus from beneath it: Home's "Couldn't Load Home" claimed Try Again as
it appeared, after the warning, and won in 3 of 7 journeys of one combined run
(2026-11-24; a cover doesn't stop a page asking the focus system). Answered, the page
claims its item as a page coming back on show does. The page also takes focus
back to Not Now if it loses it anyway.
The warning waits while a player is up (`TVPlayerActivity`, set from the
presenter and the host's dismissal, since `isPlayerUp` reads UIKit's chain,
which nothing observes) and shows once it has gone. The decision covers every
Apple TV user, as the server address does (it lives in the household's shared
keychain). **Home reloads on coming back online after any outage**, not only
one it had noticed: a refused certificate leaves the app offline until the
restart's first answer, so Try Again goes through `retryLoadIfNeeded` and the
reload hands focus to the hero's Play. **The Top Shelf mirrors the trust with
the token** (`TopShelfSession.certificateTrust`), gives its session the trust
delegate, and skips the server-URL image fallback for a trusted server: tvOS
fetches that itself and would refuse it.

**Sign-in puts Quick Connect first** (`TVSignInRoute`): a user with a password
goes to a code, with "Use Password Instead" one press away; only a user the
server reports as passwordless signs in on Select.

**Each Apple TV user has their own session.** The target runs as the current
Apple TV user (`com.apple.developer.user-management` =
`runs-as-current-user-with-user-independent-keychain`), so `UserDefaults` and
the Keychain are per user, and tvOS terminates and relaunches the app on a
user switch: there is no in-app user-change event. The server configuration
is the household's: `ServerSessionStore.ServerLocation.platformDefault` puts
it in the keychain every user shares (`KeychainStore.Scope.allUsers`), where
it survives a reinstall. Credentials carry the server that issued them
(`StoredCredentials.serverID`) and are discarded at launch when another user
has changed it. **`DeviceIdentity.deviceID` must stay per user**: Jellyfin
revokes a user's older token on the same device id
(`SessionManager.GetAuthorizationToken`), so a shared id would sign one
person out whenever another signs in to the same account.

**Every account signed in is remembered, on tvOS only**
(`ServerSessionStore.RememberedAccounts`), as the fallback for the system bug
below, in the current user's keychain, not the shared one (which would hand
each person's session to everyone). Who's Watching? lists remembered accounts
for the configured server first, most recent first, five lockups to a row
("Other" included) before it scrolls (`TVWhosWatchingLayout`); one press signs
one in the way launch restores a session
(`AppState.signIn(rememberedAccount:)`: stored password, or a validated Quick
Connect token). Switch User keeps the list; Change Server clears it; holding
Select offers Forget This Account. An account the server now refuses goes to
its password screen with the reason (or a new code) and stays remembered; an
unreachable server says nothing about the account.

**Profile's "Follow Apple TV Users" can turn per-user sessions off**
(`SessionScopeSetting`, on by default), stored in the shared keychain, since a
per-container value would flip with the very bug it exists for: one setting
for the whole Apple TV. Changing it moves the session between the per-user
and shared keychains (`ServerSessionStore.moveSession(to:)`), written to the
destination before it's deleted from the source and merged, never
overwritten. Off, every remembered account moves and every user shares one
sign-in and list (PRIVACY.md says so). Back on, only the account in use moves,
ahead of that user's own; the rest of the shared list is deleted, since other
people's passwords don't belong in one person's keychain. It can't change
which container tvOS launches into; preferences and the device id stay per
container. Another user's per-user session left while it was off is untouched.
The UI-test reset clears the settings and the shared session too.

**With Follow off, "Select a User Every Relaunch" starts each launch at Who's
Watching?** (Benjamin, 2026-10-01; `WhoIsWatchingPolicy`, on by default,
shown only while Follow is off, stored beside it). `AppState.start()` signs
out the way Switch User does, with no request. With exactly one remembered
account it signs straight in; and since tvOS suspends the app through sleep,
returning to the foreground after 30 minutes counts as a relaunch
(`TVRootView` watches `scenePhase`, closes the player, signs out). Off, the
app stays on whoever was signed in. An unreachable server leaves the person on
Who's Watching?, where a launch otherwise resumes from cache.

**tvOS's user switching is unreliable, and no app can fix it.** On the
Bedroom Apple TV (tvOS 27.0, 2026-09-30) the per-user split worked (a
secondary user in `/var/PersonaVolumes/<id>/…`, the primary in
`/var/mobile/…`), but cold launches repeatedly ran in the *other* user's
container, and installing from the Mac made it worse. It's the system bug in
Firecore's "User Switching Broken (tvOS 26.4)" thread (fixed in 26.6, reported
recurring on 27). Don't debug it as an app bug or design anything that
assumes the container matches the Apple TV user. To check which container a
launch got, print `NSHomeDirectory()`.

## Accessibility

**A page's `.accessibilityHidden(false)` overrides every
`.accessibilityHidden(true)` inside it.** `TVMainView` once set
`.accessibilityHidden(!onShow)` on each page, which put the avatar and every
backdrop in the tree (found by the audit). Hidden pages stay out of the tree
without it; set a hidden modifier only where it is always `true`.

### Display settings

Checked by screenshot on the tvOS 26.5 Simulator, each setting alone (M5).

- **Under Reduce Transparency tvOS draws a default-style button's resting
  platter opaque light grey** under the label's white (about 2:1): every
  Profile row, filter pill and hero button. Forcing dark changed nothing.
  `TVOpaqueAtRestButtonStyle`, set once at the root, tints it to the grey
  Apple's Settings rows rest on and makes the label primary, since the tint
  colours it too; focus is the system's as before, and a button with a style
  of its own is untouched. It's a button style, not a root tint, because
  spinners follow the tint. Glass and materials go opaque by themselves.
- **Under Reduce Motion nothing slides** (`TVMotion.moving`): the sidebar
  opening, sliding off on Search and its Libraries group, Menu's scroll back
  to the top, the player's panel rising and the subtitles' lift land at once.
  Fades stay, the hero's page turn included.
- **Under Increase Contrast, translucent white over artwork is drawn solid**
  (`TVContrast.opacity`: the hero's, a box set's and a playlist's overview,
  the sidebar's server name, a grid poster's caption, Search's edge chevron,
  Full Details' unselected version tabs);
  `.secondary` brightens by itself. Hand-made translucency doesn't, so new
  text drawn that way goes through `TVContrast` too.
- Bold Text clipped nothing.

### VoiceOver

Measured on the tvOS 26.5 Simulator, VoiceOver's speech read from its log
(`category == "VOTSpeech"`; `TESTING.md` has how). None of this is guessable:

- **Menu arrives as VoiceOver's escape command**, which SwiftUI still hands to
  `onExitCommand`. What broke was Menu-to-landing: a focus write naming a view
  the lazy stack tore down is refused, and under VoiceOver a `ScrollPosition`
  scroll never starts while focus stays put (20 refused writes; Benjamin,
  2026-10-10). So **a landing item must stay built**: Home's hero sits outside
  its `LazyVStack`. Asking the focus system as well only reached the nearest
  built tile.
- **VoiceOver reads what sits beside the focused button but skips an element
  with the header trait**, so `TVDetailHeader`'s title has none (the hero's
  and every detail title went unread). A grid's title is still never read:
  focus lands on a poster or a pill, and neither dropping the trait nor
  naming the grid a container for it changed that (M5 review, 26.5). It
  passes over a header-trait heading however it sits, so Profile's sections, its pickers, Advanced and Recent
  Searches are containers named for their headings, which also keeps the
  read-ahead inside them. (It still runs on into the collapsed rail after a
  section's last row and on arrival; sorting the rail first and making the
  page a container changed nothing.)
- **A disabled button is read as content** ("dimmed") after each move, so the
  collapsed rail hides the rows it can't focus
  (`TVSidebarLayout.isHiddenFromAccessibility`, unit-tested since XCUITest
  still lists them, as disabled). Neither that row's frame nor the
  container's says whether the rail is open (on tvOS 27.2 the container keeps
  its open width once closed), so journeys count the rail's enabled rows
  (`TVShellJourney.isCollapsed`).
- **A container's label is spoken as focus enters it** with
  `.accessibilityElement(children: .contain)`: the sidebar ("Sidebar") and each
  rail. Without `.contain` the label and identifier land on every child.
- **VoiceOver names only the innermost container focus enters, and a lazy
  stack or a scroll view is a container of its own.** So `TVRail`,
  `TVCastRail` and a long dropdown list name their lazy or scrolled rows as
  well; the two names are said once.
- **The open sidebar is modal** (`.isModal`), or VoiceOver read the dimmed
  page behind it.
- **VoiceOver's read-ahead passes over a tile that holds an image, and reads
  one without**: past a rail's end it spoke the tile whose artwork had failed.
  So on tvOS `AsyncRemoteImage`'s placeholder sits over an empty `Image` (an
  image trait instead made it read "Image" and an identifier).
- **A button's label joins every text inside it**, so a settings row read its
  value twice: `TVSettingsRow` labels itself with its title alone.
- **A footer is never reached** (focus moves only between buttons), so each
  settings footer is also its row's hint, and hidden itself.
- **Results and outcomes are announced** (`TVSearchGrouping.announcement`,
  a failed search's reason, Quick Connect's approval), since focus stays in
  the keyboard or on the button.
- **Compact text needs a spoken form** (Bedroom device pass, M5): on tvOS 27
  "1h 48m" was read "1 H 48 meters" (26.5 happens to expand it, so the
  Simulator hides this). Runtimes use `MediaItem.durationAccessibilityText`
  (`TVDetailFormat.metadata` carries both forms), and format abbreviations
  in track text go through `MediaItem.spokenFormats(in:)` ("DD+" → "Dolby
  Digital Plus", DTS-HD "MA"), shared with iOS's track rows. The player
  speaks its times and chapter starts in words (`TVPlaybackTimeFormat.spoken`)
  and "S1:E4" as "season 1 episode 4"
  (`MediaItem.numberedEpisodeNameAccessibilityText`).
- **A grid poster is read from its footer's labels**, not the poster's own
  label, so the spoken subtitle is set on the footer's subtitle label
  (`TVCaptionedPosterView.spokenSubtitle`).
- **A focusable `.contain` section read only its last line**, so each Full
  Details section is one element: its heading as label, every row as value.
- **In the accessible transport the player's title block is hidden**: never
  focused, it was read ahead after every move and state change. The times
  carry iOS's lead-ins ("Current position: …", "Remaining time: …"), and the
  scrubber is iOS's "Playback position".
- **Limitation: a focus move made by Menu isn't spoken properly.** Back to the
  landing item VoiceOver says "Button" and the read-ahead, not the label,
  though its cursor is right; Up speaks it. Layout- and screen-changed
  notifications, `@AccessibilityFocusState` and a delayed write all failed
  (Benjamin left it, 2026-10-11); announcing the item after each Menu move is
  the fallback if revisited.

**Onboarding with VoiceOver**: nothing that only shows text is reached by
focus, so what changes is announced (`TVOnboardingSpeech`): a found server
(once, as the list stops being empty), a scan ending with none, the Quick
Connect code's expiry (focus then goes to Get New Code) and every sign-in
error. Each Quick Connect code is announced with the screen's title and
instructions (only its buttons take focus, so landing read "Use Password
Instead" alone; Benjamin, on device), the code a digit at a time. Who's Watching?'s Change Server sits in a
full-width focus section (or Down reached it only from a lockup above
it). Under VoiceOver it isn't focusable while users load (or it was read
first); otherwise it is, as the way off a slow server. A
remembered lockup's value is "Signed in", and Forget This Account is also a
named action, since holding Select may not reach the menu. "Signing in to …"
carries one label: its bold server name was a run VoiceOver read after a
pause, though XCUITest reports one label.

## The player

**The host has three rules from AetherEngine's README and Sodalite**
(`DionysusTV/Player/`). It's presented with UIKit `present`, never
`fullScreenCover`, which takes Menu for itself. The engine's own
`AetherPlayerView` is hidden whenever `currentAVPlayer` is non-nil, because
AVKit draws the native route and the software route has no AVPlayer
(`TVPlayerSurfacePolicy`). And the engine is made with
`ownsNowPlayingSession: false`: AVKit runs Now Playing, from the item's
`externalMetadata`, which `setNowPlayingInfo` stages through the engine before
`load()` (`NowPlayingMetadata`, after Sodalite). **An `AetherStillView` sits
over the video in `contentOverlayView`**, bound with `bindStillView` (2026-10-30):
an audio switch swaps the `AVPlayer`'s item, and AVKit drew black until the
new item's first frame, where the engine now holds the outgoing picture. It
draws nothing otherwise and takes no input; its `videoGravity` is the
player's. AVKit publishes only with
`showsPlaybackControls` on, so the chrome is hidden, not switched off; an
`MPNowPlayingSession` of the app's own conflicts with AVKit's (Sodalite:
CoreMediaErrorDomain -16046), and `updatesNowPlayingInfoCenter` doesn't exist
on tvOS. **tvOS 27's Control Center shows no Now Playing tile for a video
app**, Infuse included (Bedroom, 2026-10-14); it surfaces on a paired iPhone
(Lock Screen card, Apple TV Remote) with title, second line, artwork and
working play/pause, ±10s and scrubbing. AVKit publishes while the player is
still waiting to play and not again once it plays, so the iPhone's bar stood
still: `AVKitNowPlayingRepublisher` stages the metadata again each time
playback settles into `.playing`. The software route has no AVPlayer, so
AVKit publishes nothing there; the engine runs that card itself
(`ownsSoftwareNowPlaying`, `Core/Playback/CLAUDE.md`'s "Now Playing").
On Bedroom (Ocean's Thirteen, 2026-10-30) the iPhone card and its controls
work, and the remote's Play/Pause toggles once, playing or paused.
AVKit's chrome is hidden and the transport is ours (`TVTransportOverlay`),
inset by the safe area alone. The host keeps Select and Play/Pause away from
`AVPlayerViewController`'s own `pressesBegan`: passed up, AVKit toggled
playback before our recognizer fired, so a pause flashed Play (Benjamin, on
device). **While a title plays, the remote's Play/Pause never reaches the
app**: tvOS gives it to AVKit, the Now Playing app, which pauses the player
itself (measured on Bedroom, 2026-10-16; presses while paused do arrive).
So the reducer flashes the pause glyph and brings the transport up on any
playing-to-paused change it didn't cause (`TVPlayerInputModel.tick`), and
skips it for its own Play/Pause and a scan.

**A stall shows a spinner** (`TVTransportOverlay.spinnerDelay`): at once
while loading, and after half a second of a mid-play rebuffer, a dropped
connection or a seek still landing (a chapter jump; Benjamin, 2026-10-23),
with or without the transport, so a catch or a 10s skip shorter than that
doesn't flash it. It used to show nothing at all (Benjamin, 2026-10-21, a 4K
remux over powerline and Wi-Fi). A scrub isn't a seek until it's committed:
the picture stays paused under its preview. It's UIKit's white indicator on a dark
plate: SwiftUI's `ProgressView` draws grey on tvOS and ignores `tint`.
`TVPlayerContext` still maps `.buffering` to `.playing`, which is about the
input the player accepts, not what it draws.

**The player doesn't use the focus engine** (Benjamin, 2026-10-06, as
Sodalite does). The host's recognizers take every press and swipe and hand
them to `TVPlayerInputModel`, a pure reducer over `TVPlayerInputState` that
returns commands for `TVPlayerCommandRunner`, the only code that acts on
`PlayerViewModel`. The overlay takes no interaction and draws focus from the
state, so XCUITest reads it from a test-only marker
(`A11yID.TV.Player.focus`), not `hasFocus`.

- **Left/Right report down and up** (a long-press recognizer with no
  minimum), so the model tells a press (a 10s skip, on release) from a hold
  past 0.4s. `TVSwipeGate` turns a pan into a free scrub (paused only, after
  40pt at 200pt/s, so a resting thumb does nothing), one step per swipe
  elsewhere, or Up/Down.
- **Scanning mimics the native player** (Benjamin, 2026-10-06): playing, a
  hold or swipe pauses and scans at level 1; each further press or swipe steps
  -4…-1/stop/+1…+4 (8×, 32×, 64×, 128×, matched to Infuse on device), the
  opposite way slowing through a stop, and releasing a hold keeps scanning.
  Paused, a swipe scrubs freely and a press steps 10s. **The picture stays
  paused and only the trickplay preview moves**: AetherEngine's `setRate`
  caps video at 2× forward with no reverse (AetherEngine#39). Select or
  Play/Pause plays from the preview; Menu returns to where it started and
  resumes. Play, pause and each skip flash a glyph (`TVActionFlash`); the scan
  shows one more triangle per level (`TVScanIndicator`); a focused scrubber
  shows a knob at the playhead.
- **The transport fades 4s after the last press**, never while paused,
  loading or scrubbing, timed in the reducer from playback starting.
- **Back takes away one thing at a time**: an icon's focus back to the
  scrubber, then the transport, then a Skip button left showing, then the
  player (Benjamin, 2026-10-16). Hidden by Back, the transport stays hidden
  while paused too.
- **The HDR chip shows only while the engine reports HDR**
  (`videoFormatDescription`, nil for SDR); see "HDR and audio" below.
- **Subtitles are iOS's `SubtitleOverlayView`**, with `SubtitleOverlayMetrics.tv`
  (54pt text, matched to Infuse; a title-safe resting inset), libass
  included. Cues clear the transport's bar through `BottomChromeTopKey`. AVKit
  draws no copy of its own (checked with a forced SubRip track). Subtitle
  Appearance applies here too, from tvOS's Settings › Accessibility ›
  Subtitles and Captioning (`Core/Playback/CLAUDE.md`, "Subtitle Style").
- **The swipe-down panel** (Info, Chapters, Audio, Subtitles, Episodes, Night;
  Chapters only when the title has them, Episodes only for an episode played
  on its own, `Core/Playback/CLAUDE.md`, "Episodes (#33)") opens with Down or
  an icon and lifts the scrubber to mid-screen. Tabs follow focus. Restart, a
  chapter and an episode play and close it (an episode in the same player);
  a track switch keeps it open. Chapter and episode tiles are both 320×180
  (Benjamin, 2026-12-17); Episodes puts season capsules above its rail when
  there are two or more seasons, rows `0..<seasons` then the episodes. It closes on Menu, Up from the tabs, or 10s
  without a press; Menu closes it even while an audio switch reloads, when
  every other press is ignored. Info's art is a movie's poster, else an
  episode's thumb or still, else the nearest ancestor's Thumb
  (`MediaItem.parentThumbImageURL`: Jellyfin 10.11 sends `ParentThumbItemId`/
  `ParentThumbImageTag` on an episode, never `SeriesThumbImageTag`).
  **The Audio tab has two columns while the audio offset can apply**
  (Benjamin, 2026-10-18): the tracks under "Audio Tracks" on the left; on the
  right This Title | All Titles, the Offset row (Left/Right step 10 ms,
  holding repeats) and Reset to Global (This Title only, skipped by focus
  with no title offset). Up/Down stay in a column, Right from a track goes to
  the Offset row, and Left from the scope or Reset returns to the chosen
  track. `TVPlayerInputModel.audioRow(at:_:)` numbers the right column's rows
  on from the tracks; in the accessible transport the Offset row is one
  adjustable element. `Core/Playback/CLAUDE.md` has the rest.
  **The Night tab** (after Subtitles) has four rows: Night Mode, Night
  Audio (its note, "Limits dynamic range. Turns off passthrough while
  on.", beside the name while it fits whole, else under it, never cut
  short, and read as part of the row's label), then Volume Limit and
  Brightness, each `[0%] [−] value [+] [100%]` (Benjamin, 2026-11-16; what
  the settings do is `Core/Playback/CLAUDE.md`, "Night Mode"). Each control
  is a focus stop (`TVNightPanelRow.all` numbers them on from the switches,
  as the Audio tab numbers its offset rows); the value isn't. Left/Right
  move among a level's controls, Up/Down keep the control between the two
  levels, and from Night Audio Down lands on Volume's −, since both levels
  start at 100% where + does nothing. Select presses; **holding Select on −
  or + repeats** (every 0.1 s after 0.4 s, as `TVAudioOffsetPage`): a second
  Select recognizer (a long press, recognized alongside the tap) reports the
  hold, and the model swallows the tap that ends it, for a moment only,
  since a tap may not follow a long press at all. A control that would do
  nothing is dimmed but stays a stop, so focus never jumps as a level hits
  its end; focused, its glyph is solid black like any other's. The levels
  can be set while Night Mode is off, and show greyed. In the accessible
  transport each level is one adjustable element (5% a swipe) with "Set to
  0%" and "Set to 100%" as named actions. While Night Mode is on the
  elapsed time shows a moon (the tab's title carries none). **The dimming
  is a black layer in `TVPlayerOverlay`**, above the subtitles and below
  the controls: it covers the picture, the `AetherStillView` (in
  `contentOverlayView`, under the overlay) and the cues, while the
  transport and panel stay at full brightness. Only the player's own
  overlay draws it, never the accessible transport's layer, which sits
  above everything. It has no identifier: journeys read the level from
  Playback Stats' "Night Mode" row. A switch the schedule makes mid-play
  fades it and shows iOS's notice, top centre with the controls (so over
  the accessible transport's layer too; `Core/Playback/CLAUDE.md`, "Night
  Mode").
  **The panel is laid out in screen coordinates** (title at 60, scrubber at
  440, tabs at 560) in an overlay of a screen-sized view: inside the safe area
  that layer started at the screen's top, and the chrome's gradients must
  never total more than 1080pt, or the layer outgrows the screen and is
  re-centred.
- **Skip and Next Up share the bottom-right slot**, lifting above the
  transport when it's up. With the transport hidden Select skips; with it up,
  Skip is its own focus stop above the icon row (Benjamin, 2026-10-07).
  Neither is offered until the session's start has landed
  (`PlayerViewModel.isAwaitingStart`, shared with iOS): a resume reads 0:00
  through its load and seek, so an intro from 0:00 put a Skip under a stray
  Select (Benjamin, 2026-10-30). Menu
  with nothing else up hides the button until the transport returns. The Next
  Up card has focus while the transport is hidden, where Menu means Close and a
  swipe or hold moves along the card, never scans (`scrubCanOpen`); with the
  transport up it's the stop above the icons, and Menu returns to the
  scrubber. **The next item plays in the same player**
  (`TVPlayerHostController.advanceToNextItem()`): the session ends and is
  reported, and a new view model takes over **the same engine**, whose next
  `load()` keeps its `AVPlayer` and the TV's mode; nothing is dismissed.
  Never a new engine: AVKit handed a new `AVPlayer` loses its Now Playing
  registration (AetherEngine #15, `Code=14` in the console), and on the
  Bedroom Apple TV the remote's Play/Pause then never reached the app, while a
  stop between the two items flashed the TV through its default mode
  (Benjamin, 2026-10-16). Never under an open scrub. The countdown reads 0
  for a second before it advances, so its bar runs out
  (`TVPlayerTiming.nextUpFinalSecond`).
- **Playback stats is a toggle on its icon**, never a tab or modal: one glass
  page top-right with every row of iOS's three pages (`PlaybackStatsReport`,
  shared), named and defaulted as iOS's ("Show/Hide playback stats", on in
  debug builds, off in release). It gives way while the panel or the Next Up
  card is up (`statsPanelShows`; Benjamin, 2026-10-08). Each row is one
  element, name as label and reading as value (a reading alone fails the
  audit as not human-readable).
- **The two players share their glyphs and skips** (Benjamin, 2026-10-07):
  stats `chart.bar.xaxis`, 10s skips each way (`gobackward.10`/`goforward.10`,
  iOS's Now Playing too), Skip with a trailing `forward.fill`, Play Now a
  `play.fill`, Next Up's placeholder `play.tv`. Change one platform's, change
  the other.
- **The space bar is Play/Pause too** (`TVKeyboardCommand`): a keyboard and the
  Simulator's on-screen remote send it as a key press (type 2044, HID usage
  0x2C), never `.playPause`. XCUITest can't type into the player; check it
  with `idb ui key <udid> 44`.

### The accessible transport

While VoiceOver or Switch Control runs (`TVAccessibleTransport`;
`-UITestAccessibleTransport YES` forces it, since XCUITest can run neither),
the player is driven by the focus engine instead of the model's own focus.
Nothing hides the transport by itself and the panel never times out. Menu
closes the panel, then hides the controls (leaving one invisible "Show Player
Controls" button: Select, Up or Down bring the controls back on Play/Pause,
Left and Right skip 10s), then leaves (Benjamin, 2026-10-08). Up from the
scrubber lands on Play/Pause (the icon row's default focus at `.userInitiated`
priority). The icon row gains back 10s, Play/Pause, forward 10s and Info; the
scrubber is one adjustable element (10s a step, its spoken position as its
value); panel tabs and rows, Skip and Next Up are buttons, each sending a
`TVPlayerControl` through the same reducer, so `PlayerViewModel` doesn't
change. Play/pause, skips, track changes and Skip and Next Up arriving are
announced once each.

- **With VoiceOver on, every press still reaches the host's recognizers**, so
  in this mode all but Menu and Play/Pause stand down, or Select would act
  twice.
- **The controls are a layer presented over the player**
  (`TVAccessibleTransportLayer`), not part of its overlay: AVKit's container
  can take focus, and UIKit doesn't search inside a focusable view, so buttons
  in the overlay took focus once and never moved it. The player's overlay
  keeps the subtitles (`TVPlayerOverlay.Role`), so libass runs once; the
  transport's top reaches them through `TVPlayerInput.chromeTop`. The layer is
  dismissed with the player. It sits above the player, so code looking for
  the player searches the presented chain (`TVPlayerPresenter.player(in:)`),
  never its top: closing it on a return after 30 minutes once missed it.
- **VoiceOver turned on mid-scrub or mid-hold** ends the scrub the way Menu
  would and drops the held arrow on the next tick: nothing in this mode
  could end either.
- **Menu in the layer must be the overlay's** (`onExitCommand`): left to UIKit
  it dismissed the layer, leaving no controls. A bare `.focusable()` view was
  never reached by Down, so the scrubber is a button too (Select plays and
  pauses).

XCUITest reports an adjustable SwiftUI element as Other, so the scrubber's
swipe steps are checked by hand with VoiceOver on.

## HDR and audio on the Apple TV

**HDR plays through the HDR master as of AetherEngine 7.22.2** (Apple TV 4K
3rd gen, tvOS 27.0, HDR10-only TV, 2026-09-30). The engine requests the HDR10
mode and frame rate, and the TV takes about 2.9s to switch, longer than the
engine's 2s gate. Up to 7.22.1 the engine served the master mid-switch,
AVPlayer refused it (`-11868`) and the refusal latched until the app was
backgrounded (AetherEngine#588), so every HDR title fell back to the media
playlist: still HDR10 on screen, but with no subtitle or audio renditions.
7.22.2 waits for the switch (AetherEngine#667, filed and retested by this
app).

**The HDR label is one-sided**: AetherEngine claims HDR only on evidence
(AE#459, since 6.82.0): AVPlayer still playing an HDR master 500ms after it
was served, or EDR headroom above 1.00, which reads a flat 1.00 here. So it
can read SDR on an HDR picture for the first half second, after a fallback to
the media playlist, on the software route, and on a server transcode. **Trust
the TV's own info banner**, not `displayColorFormat` or EDR headroom. The
chip and Displayed Color read `dynamicRangeState` (AetherEngine 7.80.0,
AE#1227), the mounted route's range, since `videoFormat` is the load's clamp
and named Dolby Vision for a Profile 8.2 served as its SDR base or a fallback
to the HDR10 base layer. The chip shows only a `.confirmed` HDR range and says
nothing rather than SDR; Stats shows an `.unconfirmedSent` one as
"(unconfirmed)". `DisplayContext` passes the real Match Content setting and asserts
nothing about the panel's HDR state.

Measured on the Bedroom Apple TV (HDR10-only Hisense, AetherEngine 7.27.2,
2026-10-08), logging the display manager, the engine's formats and the decoded
picture's transfer function once a second:

- Direct play reads right once the master is taken, about 4s in: HDR10 (1917)
  and Dolby Vision on an HDR10 base (Cape Fear S1:E1) both said HDR10, as the
  TV did.
- **HDR10+ reads HDR10+ while the TV says HDR10** (The End of Oak Street; DV on
  an HDR10+ base): right, since the chip names the signal and the panel
  ignores HDR10+ metadata.
- **HLG reads HLG while the TV says HDR10** (Saving Private Ryan, DV on an HLG
  base): the Apple TV converts HLG to HDR10 for the panel, which nothing the
  app can read sees (AetherEngine#535's class); left as is.
- A server transcode is really SDR (Jellyfin tone-maps it to BT.709), so the
  chip's silence is right.
- Not checked: the software route with HDR (no AV1 or VP9 HDR title).
- Audio: DD+ Atmos is stream-copied with JOC intact; TrueHD is decoded and
  re-encoded to 5.1 E-AC-3, losing Atmos. End-to-end Atmos wasn't confirmed
  (the TV said "Dolby Audio" for both). With Profile → Spatial Audio on
  (2026-10-19), TrueHD Atmos and DTS:X instead play as APAC with their
  heights, sent to the receiver as Dolby MAT. Confirmed on Living Room
  (2026-10-20): Gravity (TrueHD Atmos) and Apollo 13 (DTS:X) both rendered
  to APAC 7.1.4, and the receiver showed Dolby Atmos for each, DTS:X too.
  Since AetherEngine 7.52.0 the bed goes out as lossless PCM instead
  (`.render`, APAC only over AirPlay; `Core/Playback/CLAUDE.md`, "Spatial
  Audio"). Checked on Living Room (2026-10-30): both render to PCM 7.1.4;
  the receiver shows Dolby Atmos for Gravity and "Multi In" (multichannel
  PCM) for Apollo 13, since the silent Atmos stream runs only for TrueHD.
