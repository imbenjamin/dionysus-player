import Foundation
import UIKit

/// The one place trailers (#34) open another app: YouTube, or on the Apple
/// TV the App Store page for it. Under the UI-test harness nothing opens; the
/// URL is recorded for `UITestOpenedURLProbe`, and the two checks answer
/// from launch flags.
@MainActor
enum TrailerLauncher {
    /// The App Store page of the YouTube app.
    static let youTubeAppStoreURL = URL(string: "itms-apps://apps.apple.com/app/id544007664")!

    static func canOpenYouTubeApp() -> Bool {
        #if DEBUG
        if UITestConfiguration.isActive { return UITestConfiguration.youTubeInstalled }
        #endif
        return UIApplication.shared.canOpenURL(URL(string: "youtube://")!)
    }

    static func canOpenAppStore() -> Bool {
        #if DEBUG
        if UITestConfiguration.isActive { return UITestConfiguration.appStoreLinkOpens }
        #endif
        return UIApplication.shared.canOpenURL(youTubeAppStoreURL)
    }

    static func open(_ url: URL) {
        #if DEBUG
        if UITestConfiguration.isActive {
            UITestOpenedURLLog.shared.last = url
            return
        }
        #endif
        UIApplication.shared.open(url)
    }
}
