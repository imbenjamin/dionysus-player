import UIKit
import XCTest
@testable import Dionysus

/// The tomatoes are the app's own symbols (#79); a missing or malformed
/// symbolset would draw nothing beside the critics score.
final class RatingSymbolAssetTests: XCTestCase {
    func test_tomatoSymbols_load() {
        for symbol in [CriticRatingSymbol.tomatoFresh, .tomatoRotten] {
            let image = UIImage(named: symbol.imageName)
            XCTAssertNotNil(image, symbol.imageName)
            XCTAssertEqual(image?.isSymbolImage, true, symbol.imageName)
        }
    }
}
