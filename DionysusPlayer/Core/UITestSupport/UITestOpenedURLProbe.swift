#if DEBUG
import Observation
import SwiftUI

/// The last URL `TrailerLauncher.open` was asked for under the harness.
@MainActor
@Observable
final class UITestOpenedURLLog {
    static let shared = UITestOpenedURLLog()
    var last: URL?
}

/// A one-point text whose value is the last URL the app opened, mounted only
/// under the harness, so a trailer journey can see where YouTube would go.
struct UITestOpenedURLProbe: View {
    var body: some View {
        if UITestConfiguration.isActive {
            Text(verbatim: "opened")
                .font(.system(size: 1))
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityValue(Text(verbatim: UITestOpenedURLLog.shared.last?.absoluteString ?? ""))
                .accessibilityIdentifier(A11yID.UITest.openedURL)
        }
    }
}
#endif
