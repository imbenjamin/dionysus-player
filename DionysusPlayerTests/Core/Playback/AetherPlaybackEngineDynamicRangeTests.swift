import AetherEngine
import XCTest
@testable import Dionysus

/// The HDR chip and Playback Stats' Displayed Color read AetherEngine's
/// `dynamicRangeState` (7.80.0, AE#1227): what the mounted route puts on the
/// display, which `videoFormat` (the load's clamp) can't say.
final class AetherPlaybackEngineDynamicRangeTests: XCTestCase {
    func test_chip_namesOnlyAConfirmedHDRRange() {
        XCTAssertEqual(AetherPlaybackEngine.describe(.confirmed(.dolbyVision)), "Dolby Vision")
        XCTAssertEqual(AetherPlaybackEngine.describe(.confirmed(.hdr10)), "HDR10")
        XCTAssertNil(AetherPlaybackEngine.describe(.confirmed(.sdr)))
        // A tvOS panel that hasn't proven HDR yet: say nothing, as before.
        XCTAssertNil(AetherPlaybackEngine.describe(.unconfirmedSent(.hdr10)))
    }

    func test_displayedColor_marksAnUnconfirmedRange() {
        XCTAssertEqual(AetherPlaybackEngine.describeDisplayedColor(.confirmed(.sdr)), "SDR")
        XCTAssertEqual(AetherPlaybackEngine.describeDisplayedColor(.confirmed(.hlg)), "HLG")
        XCTAssertEqual(
            AetherPlaybackEngine.describeDisplayedColor(.unconfirmedSent(.dolbyVision)), "Dolby Vision (unconfirmed)"
        )
    }
}
