import Observation
import UIKit

/// Whether a player is up, for SwiftUI to follow (`isPlayerUp` reads UIKit's
/// presented chain, which nothing observes): `TVRootView` holds the
/// changed-certificate warning back while a player is up and shows it once
/// the player has gone (#466), as iOS does with `PlayerCloseRequest`.
@Observable
@MainActor
final class TVPlayerActivity {
    static let shared = TVPlayerActivity()

    /// From `present` until the player's dismissal completes.
    private(set) var isPlayerUp = false

    func playerPresented() { isPlayerUp = true }

    func playerDismissed() { isPlayerUp = false }
}

/// The player's host, as `TVPlayerPresenter` recognises it in the presented
/// chain.
protocol TVPlayerPresentation: UIViewController {
    /// Ends the session and dismisses the player, as Menu does.
    func close()
}

/// Presents the player with UIKit, never `fullScreenCover`, which takes the
/// Menu press away from the controller. The page beneath stays as it is, so
/// leaving the player is immediate and focus is still on the title played
/// (Benjamin, 2026-10-01).
enum TVPlayerPresenter {
    /// `request.itemID` must be directly playable: a movie or an episode.
    /// `queue` is the playlist being played through, empty otherwise.
    /// Returns whether the player was presented: not while one is already up
    /// or still coming up (`canPresent(over:)`).
    @MainActor @discardableResult
    static func present(
        _ request: PlaybackRequest,
        queue: [MediaItem] = [],
        client: JellyfinAPIClient,
        userID: String,
        onClose: (@MainActor (PlaybackSessionOutcome) -> Void)? = nil
    ) -> Bool {
        guard canPresent(over: presentedChain()), let engine = makeEngine() else { return false }
        let viewModel = PlayerViewModel(
            client: client, userID: userID, itemID: request.itemID, engine: engine,
            startFromBeginning: request.startFromBeginning, mediaSourceID: request.mediaSourceID,
            playbackQueue: queue, linkOverrides: request.linkOverrides,
            trailerTitle: request.trailerTitle
        )
        let host = TVPlayerHostController(viewModel: viewModel)
        host.onClose = onClose
        host.makeViewModel = { itemID, mediaSourceID, engine in
            PlayerViewModel(
                client: client, userID: userID, itemID: itemID, engine: engine,
                mediaSourceID: mediaSourceID, playbackQueue: queue
            )
        }
        // The next item's version (#289, D2), when the player had none to
        // hand over, and the answer to its question.
        host.decideNextVersion = { itemID, previousVersionLabel in
            await MediaVersionResolver(client: client, userID: userID, preferences: MediaVersionPreferenceStore())
                .continuation(forItemID: itemID, previousVersionLabel: previousVersionLabel)
        }
        // A pick from the Episodes tab (#33) decides as a row's Play would.
        host.decideChosenVersion = { item in
            await MediaVersionResolver(client: client, userID: userID, preferences: MediaVersionPreferenceStore())
                .decision(for: item, isResume: item.canResume)
        }
        host.rememberVersion = { mediaSourceID, itemID in
            MediaVersionPreferenceStore().setPreferredMediaSourceID(mediaSourceID, forItem: itemID, userID: userID)
        }
        host.modalPresentationStyle = .fullScreen
        guard let presenter = presentedChain().last else { return false }
        presenter.present(host, animated: true)
        // UIKit refuses quietly (a presenter mid-dismiss or out of the
        // window), and a refused player is never dismissed to clear this.
        if host.presentingViewController != nil { TVPlayerActivity.shared.playerPresented() }
        return true
    }

    /// Closes the player if it's up, as Menu does.
    @MainActor
    static func dismissPlayer() {
        player(in: presentedChain())?.close()
    }

    /// A player is presented or still animating out.
    @MainActor
    static var isPlayerUp: Bool {
        player(in: presentedChain()) != nil
    }

    /// The player anywhere in `chain`, not only on top: under VoiceOver it
    /// presents its controls as a layer over itself
    /// (`TVAccessibleTransportLayer`), M5 review.
    static func player(in chain: [UIViewController]) -> TVPlayerPresentation? {
        chain.lazy.compactMap { $0 as? TVPlayerPresentation }.first
    }

    /// The harness's fake under UI tests; otherwise AetherEngine, without Now
    /// Playing, which AVKit owns under this host.
    @MainActor
    private static func makeEngine() -> PlaybackEngine? {
        #if DEBUG
        if UITestConfiguration.isActive { return try? PlaybackEngineFactory.make() }
        #endif
        return try? AetherPlaybackEngine(ownsNowPlayingSession: false)
    }

    /// `chain` runs from the window's root to the top presented controller.
    /// A second Play while a player is in it is refused (M3 review): an
    /// impatient second Select on the hero, landing after its Next Up lookup,
    /// stacked a second player, or pushed a second detail page whose player
    /// never closed. UIKit sets `presentedViewController` as soon as
    /// `present` is called, so a player still animating in counts.
    static func canPresent(over chain: [UIViewController]) -> Bool {
        !chain.isEmpty && !chain.contains { $0 is TVPlayerPresentation }
    }

    @MainActor
    private static func presentedChain() -> [UIViewController] {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var chain: [UIViewController] = []
        var next = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let controller = next {
            chain.append(controller)
            next = controller.presentedViewController
        }
        return chain
    }
}
