import SwiftUI

/// User-selectable appearance override. `.system` (the default) defers to
/// iOS's own light/dark setting; the other cases force a specific scheme.
/// Persisted via `@AppStorage(themePreferenceStorageKey)`.
enum ThemePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return String(localized: "System")
        case .light:  return String(localized: "Light")
        case .dark:   return String(localized: "Dark")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

let themePreferenceStorageKey = "themePreference"

@main
struct DionysusPlayerApp: App {
    // Only needed to answer UIKit's
    // `application(_:supportedInterfaceOrientationsFor:)` for the player's
    // rotation-lock button (see `AppDelegate`/`RotationLock`) — SwiftUI's
    // `App` protocol has no hook for that itself.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState: AppState
    @AppStorage(themePreferenceStorageKey) private var themePreference: ThemePreference = .system
    @Environment(\.scenePhase) private var scenePhase
    /// Set on `.background`, so `.active` can tell a return from the
    /// background (pages refresh, `ForegroundRefreshBroadcaster`) from a
    /// moment in `.inactive` (Control Center, a notification).
    @State private var wasInBackground = false

    /// `AppState` is built here rather than as a property default purely for
    /// ordering: `AppState.init` constructs a `ServerSessionStore`, which
    /// reads `UserDefaults` and the Keychain in its own initializer, so a UI
    /// test's state reset and session seeding have to happen strictly before
    /// this line. Anything later — `.task`, `.onAppear` — runs long after
    /// the store has already loaded the previous run's leftovers.
    init() {
        #if DEBUG
        UITestHarness.installIfNeeded()
        #endif
        // Before anything can raise a TLS challenge (#466): `AppState()`
        // makes `DownloadManager`, whose background session a relaunch for
        // downloads reattaches at once. After the harness, so it reads the
        // store a test reset or seeded; the same store `AppState` makes.
        ServerTrustEngineBridge.install()
        ServerTrustRegistry.shared.loadFromStore(ServerSessionStore())
        _appState = State(initialValue: AppState())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .preferredColorScheme(themePreference.colorScheme)
                // Light over a page's hero, on iOS 27. Here rather than on the
                // page: see `HeroStatusBarScheme`.
                .statusBarColorScheme(HeroStatusBarScheme.shared.scheme)
                .task {
                    // The unit-test host must not start a session: see
                    // `TestHostDetection`.
                    guard !TestHostDetection.isUnitTestHost else { return }
                    await appState.start()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    // Leaving the foreground is the last moment the app can
                    // start a download that will actually run while it's
                    // suspended: iOS forces any background-session task
                    // created after this point to be discretionary and
                    // defers it, so anything still merely queued would stall
                    // until the user next opened the app. Measured on device
                    // — see `DownloadManager.releaseQueueForBackgroundExecution`
                    // and DOWNLOADS.md.
                    if newPhase != .active {
                        appState.downloadManager.releaseQueueForBackgroundExecution()
                    }
                    if newPhase == .background { wasInBackground = true }
                    if newPhase == .active, wasInBackground {
                        wasInBackground = false
                        if !PlayerCloseRequest.shared.isPlayerUp { ForegroundRefreshBroadcaster.shared.record() }
                    }
                    // Cheap unauthenticated reachability probe on every
                    // foreground transition (covers both "resume" and
                    // "return from background" — ScenePhase doesn't
                    // distinguish them). `healthCheck()` — Jellyfin's own
                    // purpose-built liveness endpoint — rather than
                    // `publicSystemInfo()`, which fetches and decodes a
                    // full JSON payload just to prove reachability. The
                    // result is discarded either way; the point is
                    // sendRaw's success/failure side effect on
                    // ConnectivityMonitor. Firing again on the very first
                    // activation alongside appState.start()'s own real
                    // request is harmless.
                    guard !TestHostDetection.isUnitTestHost, newPhase == .active, let client = appState.apiClient else { return }
                    Task {
                        try? await client.healthCheck()
                        // Piggybacks on this same reconnect check rather
                        // than its own trigger — see
                        // `DownloadSyncManager`'s doc comment. Only
                        // meaningful once `healthCheck()` above has had a
                        // chance to clear `ConnectivityMonitor.isOffline`
                        // if reachability was actually just restored.
                        guard !ConnectivityMonitor.shared.isOffline else { return }
                        await DownloadSyncManager.syncIfNeeded(client: client, store: appState.downloadManager.store)
                    }
                }
        }
    }
}
