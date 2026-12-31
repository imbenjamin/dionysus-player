#if DEBUG
import Foundation

/// Which fixture set `UITestStubURLProtocol` serves for this launch.
///
/// Chosen once at launch and never changed mid-run: flipping it while running
/// would race `MainTabView`'s `onChange(of: ConnectivityMonitor.shared.isOffline)`,
/// which silently re-signs-in when connectivity returns.
enum UITestScenario: String {
    /// A small complete catalogue: two libraries, movies, a two-season show, a
    /// box set and a playlist. What almost every test wants.
    case standard

    /// Every list endpoint returns zero items, for empty-state coverage.
    case emptyLibrary

    /// Browse endpoints return 500. Auth still succeeds, so the test reaches
    /// a signed-in error state rather than being stuck on login.
    case serverError

    /// Browse endpoints return 401 once per path, then succeed, exercising
    /// `JellyfinAPIClient.sendRaw`'s silent re-authentication.
    case unauthorized

    /// Every request fails as if the network were unreachable, driving
    /// `ConnectivityMonitor.isOffline` and the `OfflineStateView` branches.
    case offline

    /// `.standard`'s catalogue with `CanDelete: false` on every item and any
    /// `DELETE` refused: a signed-in user not allowed to delete. Covers
    /// `AssetActionsButton`'s permission gate, which drops the affordance rather
    /// than disabling it, and — via a forced request — the
    /// 401-means-not-permitted path in `JellyfinAPIClient.deleteItem`.
    ///
    /// The toolbar item remains: `AssetActionsButton` always draws its
    /// `ellipsis` overflow, holding "Add to Playlist", which is always
    /// available. A journey asserting the gate therefore opens the overflow and
    /// asserts the absence of `deleteButton`, not of the toolbar item.
    case noDeletePermission

    /// `.standard`'s catalogue with the show's seasons made up by the server
    /// (`LocationType: Virtual`, `CanDelete: false`), as for a show whose
    /// episodes sit loose in its folder, and a `DELETE` of a season refused as
    /// Jellyfin refuses it. Delete Season then goes episode by episode.
    case folderlessSeasons

    /// `.standard`'s catalogue with every Season 1 episode watched (played,
    /// no resume point), so Delete offers All Watched (#437): 3 of the
    /// show's 6 episodes.
    case watchedEpisodes

    /// `.watchedEpisodes`, with the deletion of Season 1's last episode
    /// refused (500), so All Watched stops after two of three (#491).
    case watchedEpisodesPartialFailure

    /// `.standard`'s catalogue with several versions of some titles, as a
    /// library holds when a title exists in more than one file: the first
    /// movie in 4K HDR10 and 1080p, the second as the original and a Director's
    /// Cut, every episode of Season 1 in 4K and 1080p, and Season 2 mixed (one
    /// of each, an Original/Extended Edition pair, one single). `/PlaybackInfo`
    /// answers every source, or only the one `MediaSourceId` names, as Jellyfin
    /// does.
    case multipleVersions

    /// `.standard`'s catalogue with every playlist's permissions lookup
    /// answering 404 — Jellyfin's "permissions not found" for a user who neither
    /// owns the playlist nor is shared on it — and any add or removal refused
    /// with 403.
    ///
    /// Covers two gates reading the same server answer: `PlaylistItemList`'s
    /// remove affordance, which renders no `.contextMenu` item, and
    /// `AddToPlaylistSheet`'s destination list, which comes back empty so the
    /// picker offers only "New Playlist". Creating one still works, needing no
    /// server permission.
    ///
    /// `.standard` is not a blanket "everything is editable": `readOnlyPlaylist`
    /// answers 404 there too, so the picker's filter has something to reject in
    /// the normal case.
    case noPlaylistEditPermission

    /// `.standard`'s catalogue with every `Logo` request held past
    /// `LogoImageView`'s fallback-reveal delay, each from its own start and
    /// never cached or shared by `RemoteImageLoader`, every other image
    /// resolving as usual. Lets a test observe the timeout-triggered
    /// fallback-text reveal without depending on real network timing.
    case slowLogoImage

    /// `.transcode`, with the font-attachment route held open long past any
    /// assertion's budget, every other endpoint answering as usual. A
    /// transcode because direct play never fetches fonts: the engine reads
    /// them from the file itself (#511).
    ///
    /// Lets a test observe that an authored-ASS script is rendered while its
    /// faces are still downloading. The fonts deliberately do not gate the
    /// script (see `PlayerViewModel.handleSubtitleTrackChange`), and nothing
    /// else can catch a change that makes them: on every other scenario the
    /// stub answers instantly, so a version that waited would still look fine.
    case slowSubtitleFonts

    /// `.standard`'s catalogue with the series' seasons still listed but every
    /// episode gone, and nothing in Next Up — a show the server lists ahead of
    /// any episode arriving. Lets a test observe the show page's empty state.
    case showWithoutEpisodes

    /// `.standard`, but nothing answers on Jellyfin's default HTTP port (8096),
    /// as for a server whose HTTP port was changed. A discovered HTTPS server's
    /// plain-HTTP fallback then has to ask the user for the port (see
    /// `ServerSetupViewModel.httpPortRequest`), which any other port satisfies.
    case customHTTPPort

    /// `.standard`, but `/QuickConnect/Enabled` answers `false`, so Login
    /// offers no Quick Connect button.
    case quickConnectDisabled

    /// `.standard`, but the first Quick Connect code expires on its first poll
    /// (404, as Jellyfin answers once the code is 10 minutes old). A second
    /// code is approved as usual, so "Get New Code" can recover.
    case quickConnectExpiring

    /// `.standard`, but `/Users/Public` lists nobody — every user hidden from
    /// the login screen — so sign-in falls back to the plain username and
    /// password form.
    case hiddenUsers

    /// `.standard`, but a server scan finds the stub server and then keeps
    /// running for two minutes before finding the second — long enough to see
    /// Find Your Server list a result while still searching.
    case slowScan

    /// `.standard`, with a download's video stream held for
    /// `UITestStubURLProtocol.slowVideoDownloadDelay` — long enough to open
    /// the Downloads tab while the download is still in flight and watch its
    /// row finish there. On every other scenario the stub answers instantly,
    /// so the download is done before the tab can be reached.
    case slowVideoDownload

    /// `.standard`, but no Quick Connect code is ever approved, so the sheet
    /// holds still on its code for as long as a test needs — an audit of it
    /// would otherwise race the approval that closes it.
    case quickConnectPending

    /// `.standard`, with `/PlaybackInfo` held for
    /// `UITestStubURLProtocol.slowPlaybackInfoDelay`, so the player stays in
    /// `.loading` for as long as a test needs: the Apple TV journey that
    /// presses Menu before the item has loaded.
    case slowPlaybackInfo

    /// `.standard`, but fetching one movie's own item (`movie-03`) answers
    /// 500, so its detail page fails to load: the Apple TV journey that
    /// checks the page offers Retry and Menu still pops it.
    case failingDetail

    /// `.standard`, but every request naming the box set (its own item, its
    /// members) is held for `UITestStubURLProtocol.slowBoxSetDelay`, so its
    /// Apple TV detail page stays loading: the journey that presses Menu
    /// before anything on the page could take focus.
    case slowBoxSet

    /// `.standard`, but the box set lists no movies: the Apple TV journey that
    /// checks an empty box set says so and Menu still pops it.
    case emptyBoxSet

    /// `.standard`, but every list of items (Home's rails, a library's
    /// titles) is held for `UITestStubURLProtocol.slowBoxSetDelay`: the
    /// Apple TV journeys that check Home and a library keep focus on their
    /// loading indicator, so the sidebar doesn't open over them.
    case slowItems

    /// `.standard`, but a movie's own item lists ten people, so its Cast &
    /// Crew rail runs well past the right edge of the action row above it:
    /// the Apple TV journey that presses Up from a person far along it.
    case largeCast

    /// `.standard`, but an item fetched on its own has no backdrop, so its
    /// Apple TV detail page shows its poster beside the title instead.
    case noBackdrop

    /// `.standard`, but the part-watched movie's artwork answers 404, so its
    /// tile shows the placeholder: the Apple TV journey that checks such a
    /// tile reads as one with artwork does (M5).
    case missingTileArtwork

    /// `.standard`, but every movie has ten genres of its own, 120 in all,
    /// so the Apple TV library's Genre list scrolls (M5), for long enough
    /// that holding Down brings up the system's fast-scrolling bar (#475).
    case manyGenres

    /// `.standard`, but listing the Movies library's items answers 500, so
    /// its Apple TV page fails to load and offers Retry.
    case failingLibrary

    /// `.standard`, but listing a whole show's episodes (`/Shows/{id}/Episodes`
    /// with no season) answers 500, so the player's episode list (#33) fails
    /// and offers Retry. A season's listing, which the show page uses, works.
    case failingPlayerEpisodes

    /// `.standard`, but Home's hero query (`/Users/{id}/Items` sorted at
    /// random) answers 500, which fails Home's whole first load, so its Apple
    /// TV page offers Retry. The libraries still load, so the sidebar works.
    case failingHome

    /// `.standard`, but `/Views` lists seven libraries (the four standard ones,
    /// two more video libraries, and a Music one), so the Apple TV sidebar
    /// folds them into its "Libraries" entry. Six are shown after the Music one
    /// is suppressed, one over the fold threshold.
    case manyLibraries

    /// `.standard`, but `/Users/Public` lists six users, more than Who's
    /// Watching? on Apple TV shows in one row.
    case manyUsers

    /// `.standard`, but `/Users/Public` is held for
    /// `UITestStubURLProtocol.slowPublicUsersDelay`: the Apple TV journey
    /// that checks Change Server works while Who's Watching? loads.
    case slowPublicUsers

    /// `.standard`, but signing in (`/Users/AuthenticateByName`, and
    /// `/Users/Me` for a Quick Connect session) is held for
    /// `UITestStubURLProtocol.slowSignInDelay`: a seeded session's launch
    /// stays on the Apple TV splash past its spinner's delay.
    case slowSignIn

    /// `.standard`, but the server refuses every stored session: a password
    /// sign-in (`/Users/AuthenticateByName`) and a Quick Connect token's
    /// check (`/Users/Me`) both answer 401, as after a password change or a
    /// revoked device. Quick Connect itself still signs in, so a refused
    /// remembered account on the Apple TV can recover with a new code.
    case revokedSessions

    /// `.standard`, but the show has trailers at three levels (#34): a
    /// YouTube link on the series, a trailer file on Season 1 and a YouTube
    /// link on S1:E2, the episode Play starts. iOS's show page lists the
    /// first two; the Apple TV's Trailer menu all three, broadest first.
    case showTrailers

    /// `.standard`, but the box set holds the show as well as its movies, so
    /// the show's page has an "Included In" rail.
    case showInCollection

    /// `.standard`, but `/Views` answers 500 for five seconds after it is
    /// first asked, as a server still starting up does: whatever loads the
    /// libraries at launch fails, and a later retry succeeds.
    case librariesFailAtFirst

    /// `.standard`, but Home's dynamic rails are almost all too thin to show:
    /// `/Persons` names a hundred people with no titles, `/Studios` names
    /// none, and `/Genres` names one, Drama, whose five movies make the one
    /// rail ("Drama Movies"). The first batches come up empty, so Home has to
    /// keep loading while its spinner is on screen.
    case thinDynamicRails

    /// `.standard`, but `/Genres`, `/Studios` and `/Persons` name nothing, so
    /// the only dynamic rails are decades (#169), and only one clears the
    /// five-title minimum: the fixture's five 2010s movies, "2010s Movies".
    case decadeRails

    /// Every item has an intro from 0:00 to 83:20, long enough that a
    /// resumed title starts inside it: Skip Intro shows at once. It is
    /// listed twice, a copy ending 20s sooner first, as a server with two
    /// segment providers lists it.
    case skipIntro
    /// Every episode's credits start at 0:05, and every playlist member's,
    /// so Next Up shows as soon as one plays with something after it (the
    /// next episode, or the playlist's next member) and counts down 10s.
    case earlyCredits
    /// `.standard`, but the fake engine reports the audio offset unavailable,
    /// standing in for a server transcode (AetherEngine's `.remoteBypass`),
    /// so the player's offset controls are hidden.
    case audioOffsetUnavailable
    /// `.standard`, but `/PlaybackInfo` answers every source with a
    /// `TranscodingUrl`, so the player takes the server-transcode route
    /// (`isRemoteHLS`) and the fake engine reports Night Audio unavailable,
    /// as AetherEngine does on `.remoteBypass`.
    case transcode
    /// `.standard`, but the fake engine stalls 2 s into playback, reporting
    /// `.buffering` for 3 s before playing on: a mid-play rebuffer, as a
    /// remux on a slow link has.
    case rebuffering
    /// `.standard`, but the fake engine holds every seek in `.seeking` for
    /// 3 s before it lands: a long jump (a chapter) on a slow link.
    case slowSeek
    /// Every item has an intro from 0:00 to 1:00, and every seek is held 3 s
    /// as in `slowSeek`; a resume (the part-watched movie, at 20:00) is held
    /// 3 s in the load, so it sits at 0:00 over an intro it never plays until
    /// it lands.
    case introBeforeResume
    /// `.standard`, but the fake engine loses its source 2 s into playback,
    /// reporting `.reconnecting` for 4 s before playing on: "Reconnecting…".
    case reconnecting
    /// `.standard`, but the fake engine reports Picture in Picture possible,
    /// so the player shows its button. Starting it reports PiP active, and
    /// 3 s later inactive, as when the user returns to the app from the
    /// system's window.
    case pictureInPicture
    /// `.standard`, but every movie and episode carries a trickplay track
    /// (when `Fields` names `Trickplay`, as Jellyfin does) and
    /// `/Videos/{id}/Trickplay/{width}/{n}.jpg` serves its sheet:
    /// `UITestTrickplay`.
    case scrubThumbnails
    /// `.standard`, but the fake engine's video is anamorphic, 720×576 coded
    /// and shown at 16:9 (`UITestFixtureIdentity.anamorphicVideoCodedSize`),
    /// and its PGS cue's canvas is that coded frame, as AetherEngine reports a
    /// DVB or DVD plane: the overlay must place cues against the displayed
    /// picture, not the coded one.
    case anamorphicVideo

    /// `.standard`'s `https://` behaviour, named for the journeys about it
    /// (#466): every `https://` request the stub has no trust for fails as
    /// a self-signed certificate does, carrying `selfSignedA` as the peer
    /// trust, so server setup offers to trust it (or, for a discovered
    /// server, to fall back to HTTP). Every scenario but
    /// `.nameMismatchCertificate` behaves this way.
    case selfSignedCertificate

    /// As `.selfSignedCertificate`, but the certificate presented is
    /// `nameLeaf`, issued by `testCA` (anchored) for `media.dionysus.test`
    /// and `*.wild.dionysus.test`: the name case, valid except for the host.
    case nameMismatchCertificate

    /// The changed-certificate warning (#466): a seeded session's server is
    /// `https://` with `selfSignedA` trusted, and the stub presents
    /// `selfSignedB`, so the launch's sign-in is refused and the warning
    /// shows `changed`, both fingerprints. Once B is trusted the stub serves
    /// as usual.
    case changedCertificate

    /// The warning's `untrusted` kind: a seeded session's server is
    /// `https://` with no trust stored, and the stub presents `selfSignedA`,
    /// as a lapsed renewal or a removed CA profile would.
    case untrustedCertificate

    /// As `.changedCertificate`, but the stub presents `selfSignedA` until
    /// the first request whose path ends in
    /// `UITestConfiguration.certificateSwitchPath`, and `selfSignedB` from
    /// that request on: the warning raised mid-session, over whatever is on
    /// screen then.
    case certificateChangesMidSession

    /// The warning for a trust kept by name that lapsed: a seeded session's
    /// server is `https://`, trusting `media.dionysus.test` and
    /// `*.wild.dionysus.test` by name, and the stub presents `nameLeaf` (for
    /// those names) with no anchor, so its chain no longer verifies, as when
    /// it expires or its CA is removed.
    case lapsedNameCertificate

    /// Whether a seeded session's server is `https://`.
    var seededServerIsHTTPS: Bool {
        self == .changedCertificate || self == .untrustedCertificate || self == .certificateChangesMidSession
            || self == .lapsedNameCertificate
    }
}

/// Launch-argument switches the UI test runner uses to put the app into a
/// deterministic state.
///
/// Read through `UserDefaults` rather than by parsing `ProcessInfo.arguments`:
/// `NSArgumentDomain` already turns `-Key value` pairs into defaults, it is
/// volatile so `ServerSessionStore.clearAll()` can't collide with it, and it is
/// the same mechanism the tests use for the app's own `@AppStorage` keys.
///
/// Every flag therefore needs an explicit `YES`/`NO`: a bare `-Flag` would
/// consume the next argument as its value and shift every pair after it.
enum UITestConfiguration {
    private static func flag(_ key: String) -> Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    /// Master switch: nothing else here has effect without it, so a stray
    /// `-UITestScenario` in a normal debug run is inert.
    static var isActive: Bool { flag("UITestMode") }

    static var scenario: UITestScenario {
        guard let raw = UserDefaults.standard.string(forKey: "UITestScenario"),
              let scenario = UITestScenario(rawValue: raw) else { return .standard }
        return scenario
    }

    /// Wipe persisted state before `AppState` reads any of it.
    static var resetsState: Bool { flag("UITestResetState") }

    /// Plant a server configuration and credentials so a test starts at `.main`
    /// rather than replaying setup and login. In-process because the credentials
    /// live in the Keychain, which the runner can't write into this app's access
    /// group from outside.
    static var seedsSession: Bool { flag("UITestSeedSession") }

    /// Fill the signed-in user's search history to `SearchHistoryStore`'s cap,
    /// so the Search landing page is taller than the screen. Selecting results
    /// one by one to get there would take a test twenty round trips through a
    /// detail page.
    static var seedsLongSearchHistory: Bool { flag("UITestSeedLongSearchHistory") }

    /// Seed one recent search for `UITestFixtureIdentity.missingItemID`, an
    /// item the stub answers 404 for, as one deleted since it was opened.
    static var seedsMissingSearchHistory: Bool { flag("UITestSeedMissingSearchHistory") }

    static var disablesAnimations: Bool { flag("UITestDisableAnimations") }

    /// `PlayerControlsOverlay` hides 3s after the last interaction except under
    /// VoiceOver, which XCUITest doesn't enable, so every player assertion would
    /// otherwise race that timer.
    static var disablesControlAutoHide: Bool { flag("UITestDisableControlAutoHide") }

    /// Act as if VoiceOver were running (`VoiceOverEnabled`), for the iOS
    /// views that change under it: XCUITest can't turn VoiceOver on.
    static var simulatesVoiceOver: Bool { flag("UITestSimulateVoiceOver") }

    /// Shortens the player timers a journey sits through to prove something
    /// does *not* happen: the Apple TV transport's fade
    /// (`TVPlayerTiming.chromeFade`, 4 s → 1.5 s) and the end-credits Next Up
    /// countdown (`PlayerViewModel.endCreditsCountdownSeconds`, 10 s → 5 s).
    /// Opt-in per journey, since a shorter fade or countdown races any
    /// journey that presses its way around the transport or the card.
    static var shortensPlayerTimers: Bool { isActive && flag("UITestShortPlayerTimers") }

    /// One item given `.earlyCredits`' end credits (from 0:05) on top of
    /// another scenario's catalogue, so a journey reaches Next Up's advance
    /// from it within seconds under, say, `.multipleVersions` (#289): the
    /// fake engine's 1:30:00 is longer than an episode's runtime, so a link
    /// can't start near its end. One item only, so the item advanced to
    /// doesn't advance again mid-assertion.
    static var earlyCreditsItemID: String? {
        isActive ? UserDefaults.standard.string(forKey: "UITestEarlyCreditsItem") : nil
    }

    /// An item the stub marks watched as the app goes to the background, as
    /// another device would while the app is away (#528,
    /// `ForegroundRefreshBroadcaster`). Nil unless asked.
    static var watchedWhileAwayItemID: String? {
        isActive ? UserDefaults.standard.string(forKey: "UITestWatchedWhileAway") : nil
    }

    /// Seconds after a player first opens at which the harness stands in for
    /// a schedule boundary, switching Night Mode the other way as the
    /// schedule would (`UITestHarness.scheduleNightModeSwitchIfAsked`): a
    /// journey can't wait for a time of day. Nil unless asked.
    static var nightModeScheduledSwitchDelay: Double? {
        guard isActive, UserDefaults.standard.object(forKey: "UITestNightModeScheduledSwitchAfter") != nil else { return nil }
        return UserDefaults.standard.double(forKey: "UITestNightModeScheduledSwitchAfter")
    }

    /// `.certificateChangesMidSession`'s trigger: the path suffix of the
    /// request from which the stub presents `selfSignedB`
    /// (`/QuickConnect/Authorize`, `/Sessions/Playing`). Nil unless given.
    static var certificateSwitchPath: String? {
        isActive ? UserDefaults.standard.string(forKey: "UITestCertificateSwitchPath") : nil
    }

    /// The tvOS player's accessible transport, which otherwise needs
    /// VoiceOver or Switch Control running; XCUITest can run neither.
    static var forcesAccessibleTransport: Bool { flag("UITestAccessibleTransport") }

    /// Trailers (#34): what `TrailerLauncher` reports under the harness, where
    /// nothing is really opened. Both default to NO.
    static var youTubeInstalled: Bool { flag("UITestYouTubeInstalled") }
    static var appStoreLinkOpens: Bool { flag("UITestAppStoreLinkOpens") }

    /// Stand in `SystemCaptionStyle.uiTestStyle` for the Simulator's caption
    /// settings, which a test can't change.
    static var usesCustomCaptionStyle: Bool { flag("UITestCustomCaptionStyle") }

    /// The server address a seeded session points at. Arbitrary, since every
    /// request is intercepted, but it must be a real URL and must match what
    /// `UITestStubURLProtocol.respond` claims to have responded from.
    static let stubServerURL = URL(string: UITestFixtureIdentity.serverAddress)!

    /// The seeded server's address under `.changedCertificate` and
    /// `.untrustedCertificate`: the same stub host over HTTPS.
    static let stubHTTPSServerURL = URL(string: UITestFixtureIdentity.httpsServerAddress)!

    static let stubUserID = UITestFixtureIdentity.userID
    static let stubUsername = UITestFixtureIdentity.username
    static let stubPassword = UITestFixtureIdentity.password
    static let stubAccessToken = "uitest-access-token"
    static let stubServerName = UITestFixtureIdentity.serverName
}
#endif
