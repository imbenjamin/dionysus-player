import Foundation
import Observation

/// Announces that the app has come back from the background, so the pages
/// still mounted refresh what they show in place (#528): progress made on
/// another device (a second Apple TV, the phone) is otherwise stale until the
/// page is left and come back to. Every return counts, however short the time
/// away (Benjamin, 2026-12-06), and none while a player is up: its page
/// refreshes when it closes.
///
/// A token, as `DeletedItemBroadcaster`: several pages observe it and it is
/// never cleared on read. Each app's scene-phase handler calls `record()`.
@MainActor
@Observable
final class ForegroundRefreshBroadcaster {
    static let shared = ForegroundRefreshBroadcaster()

    private(set) var token = UUID()

    private init() {}

    func record() { token = UUID() }
}
