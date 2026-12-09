#if DEBUG
import Foundation
import SwiftUI
import UIKit

/// Puts the app into the deterministic state a UI test expects, before any
/// of it has been read.
///
/// Ordering is the point of this type. `DionysusPlayerApp` builds `AppState`
/// eagerly, and `AppState.init` builds a `ServerSessionStore` that reads
/// `UserDefaults` and the Keychain in its own initializer. Reset and seeding
/// must therefore happen in `DionysusPlayerApp.init()`, not in a `.task` or
/// `.onAppear` that runs after the store has already loaded the previous run's
/// leftovers.
@MainActor
enum UITestHarness {
    /// Call once, first thing in `DionysusPlayerApp.init()`.
    static func installIfNeeded() {
        guard UITestConfiguration.isActive else { return }

        URLProtocol.registerClass(UITestStubURLProtocol.self)

        if UITestConfiguration.resetsState {
            resetPersistentState()
        }

        if UITestConfiguration.seedsSession {
            seedSession()
        }

        if UITestConfiguration.seedsLongSearchHistory {
            seedLongSearchHistory()
        }

        if UITestConfiguration.seedsMissingSearchHistory {
            let hint = SearchHint(id: UITestFixtureIdentity.missingItemID, name: UITestFixtureIdentity.missingItemName, type: .movie, productionYear: 2019)
            SearchHistoryStore().record(SearchResult(hint: hint), userID: UITestConfiguration.stubUserID)
        }

        if UITestConfiguration.disablesAnimations {
            UIView.setAnimationsEnabled(false)
        }

        if let itemID = UITestConfiguration.watchedWhileAwayItemID {
            NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
            ) { _ in UITestStubURLProtocol.setWatched(true, itemID: itemID) }
        }
    }

    /// Inserts the stub into a session configuration the app builds itself.
    ///
    /// `URLProtocol.registerClass` only reaches `URLSession.shared`, which covers
    /// `JellyfinAPIClient` but not `RemoteImageLoader` or `DownloadManager`, both
    /// of which configure their own sessions and call this instead. A no-op
    /// outside a UI test run, so call sites stay unconditional.
    ///
    /// `nonisolated` because those callers aren't on the main actor. Touches only
    /// the configuration passed in.
    nonisolated static func decorate(_ configuration: URLSessionConfiguration) {
        guard UITestConfiguration.isActive else { return }
        configuration.protocolClasses = [UITestStubURLProtocol.self] + (configuration.protocolClasses ?? [])
    }

    /// Whether `url` is a logo `.slowLogoImage` holds
    /// (`UITestStubURLProtocol.slowLogoImageDelay`). The stub and
    /// `RemoteImageLoader` both ask, so they agree on which requests those are.
    nonisolated static func isHeldSlowLogo(_ url: URL) -> Bool {
        UITestConfiguration.isActive
            && UITestConfiguration.scenario == .slowLogoImage
            && url.path.hasSuffix("/Images/Logo")
    }

    /// Whether `RemoteImageLoader` must fetch `url` afresh for every caller:
    /// no memory cache, no joining another caller's request.
    ///
    /// True only for `.slowLogoImage`'s held logos. The hold has to start at
    /// the request of the view a test watches; shared, it starts at whichever
    /// screen asked first (Home's hero, at launch), and a slow runner's
    /// navigation could outlast it, so the watched view got a finished logo
    /// and never showed its fallback. Always false outside a UI test run.
    nonisolated static func bypassesImageCache(for url: URL) -> Bool {
        isHeldSlowLogo(url)
    }

    private static var hasScheduledNightModeSwitch = false

    /// Under `-UITestNightModeScheduledSwitchAfter <seconds>`, switches
    /// `nightMode` the other way that long after the first player opens, as
    /// a schedule boundary would. Once a launch, so a journey's next title
    /// doesn't switch it back.
    static func scheduleNightModeSwitchIfAsked(_ nightMode: NightModeController) {
        guard let delay = UITestConfiguration.nightModeScheduledSwitchDelay, !hasScheduledNightModeSwitch else { return }
        hasScheduledNightModeSwitch = true
        Task { [weak nightMode] in
            try? await Task.sleep(for: .seconds(delay))
            guard let nightMode else { return }
            nightMode.applyScheduledBoundary(turnsOn: !nightMode.settings.isOn)
        }
    }

    /// Keeps the player's controls on screen. `PlayerView`'s auto-hide timer
    /// otherwise races every assertion: the overlay hides 3s after the last
    /// interaction unless VoiceOver is running, which XCUITest doesn't enable.
    nonisolated static var keepsPlayerControlsVisible: Bool {
        UITestConfiguration.isActive && UITestConfiguration.disablesControlAutoHide
    }

    /// Whether `VoiceOverEnabled` reads `true` with VoiceOver off. Also turns on
    /// `UITestAnnouncementLog`, so a test can read what would have been spoken.
    nonisolated static var simulatesVoiceOver: Bool {
        UITestConfiguration.isActive && UITestConfiguration.simulatesVoiceOver
    }

    /// Holds the pre-sign-in journey's ambient motion still — the drifting
    /// background and the scan radar. Continuously
    /// redrawing views keep the accessibility tree in motion under every
    /// assertion, the same reason the hero carousel and 3D depth are switched
    /// off from `UITestCase.launch`.
    nonisolated static var freezesAmbientMotion: Bool {
        UITestConfiguration.isActive && UITestConfiguration.disablesAnimations
    }

    // MARK: - State

    /// Clears everything surviving a relaunch, so one test can't see another's
    /// leftovers. The Keychain matters most: it outlives the app container, so a
    /// signed-in run would otherwise seed every later first-launch test.
    private static func resetPersistentState() {
        #if os(tvOS)
        // A test that turned "Follow Apple TV Users" off left the setting and
        // a session in the keychain every Apple TV user shares.
        SessionScopeSetting.reset()
        ServerSessionStore(sessionScope: .allUsers).clearAll()
        SharedKeychainAudioOffsetStorage().removeAll()
        SpatialAudioStore(storage: SharedKeychainAudioOffsetStorage()).removeAll()
        #endif
        // Night Mode's switch and levels, on either platform's storage (the
        // shared keychain on tvOS, `UserDefaults` on iOS), so one journey's
        // dimming never reaches the next.
        NightModeStore().removeAll()
        ServerSessionStore().clearAll()

        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }

        // Downloaded media lives outside `UserDefaults`: SwiftData rows in
        // Application Support, plus the files themselves.
        removeDownloadArtifacts()
    }

    private static func removeDownloadArtifacts() {
        let manager = FileManager.default
        guard let support = try? manager.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        ) else { return }
        guard let contents = try? manager.contentsOfDirectory(
            at: support, includingPropertiesForKeys: nil
        ) else { return }
        for url in contents {
            try? manager.removeItem(at: url)
        }
    }

    /// Plants a server and signed-in session so a test starts at
    /// `AppState.Phase.main`.
    ///
    /// In-process because the credentials live in the Keychain under this app's
    /// access group, which the XCUITest runner can't write to.
    ///
    /// Both `accessToken` and `userID` are populated: `AppState.start()` needs
    /// both to resume a cached session offline, so seeding only the username
    /// would drop the `.offline` scenario to the login screen.
    ///
    /// Under `.changedCertificate`, `.untrustedCertificate` and
    /// `.certificateChangesMidSession` the server is `https://`, trusting
    /// `selfSignedA` (nothing for `.untrustedCertificate`; for
    /// `.lapsedNameCertificate`, `nameLeaf`'s two names) (#466).
    private static func seedSession() {
        let store = ServerSessionStore()
        let scenario = UITestConfiguration.scenario
        let serverURL = scenario.seededServerIsHTTPS ? UITestConfiguration.stubHTTPSServerURL : UITestConfiguration.stubServerURL
        store.saveServer(ServerConfiguration(
            name: UITestConfiguration.stubServerName,
            baseURL: serverURL,
            certificateTrust: scenario == .lapsedNameCertificate
                ? .names(["media.dionysus.test", "*.wild.dionysus.test"])
                : scenario == .changedCertificate || scenario == .certificateChangesMidSession
                ? UITestStubURLProtocol.fixtureCertificateDER("selfSignedA").map(ServerCertificateTrust.certificate)
                : nil
        ))
        store.saveCredentials(StoredCredentials(
            username: UITestConfiguration.stubUsername,
            password: UITestConfiguration.stubPassword,
            accessToken: UITestConfiguration.stubAccessToken,
            userID: UITestConfiguration.stubUserID,
            // Bound to the seeded server, as a real sign-in is: tvOS only
            // remembers an account it can place.
            serverID: serverURL.absoluteString
        ))
    }

    /// Records one entry more than `SearchHistoryStore` keeps, so the list ends
    /// at the store's own cap rather than a count this has to track. Placeholder
    /// ids with no image tags: the entries only need to take up space, and a
    /// tag would send a request the stub has no fixture for.
    private static func seedLongSearchHistory() {
        let store = SearchHistoryStore()
        for index in 1...21 {
            let hint = SearchHint(id: "uitest-history-\(index)", name: "Recent Search \(index)", type: .movie, productionYear: 2000 + index)
            store.record(SearchResult(hint: hint), userID: UITestConfiguration.stubUserID)
        }
    }
}
#endif
