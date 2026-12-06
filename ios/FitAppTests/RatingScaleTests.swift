import XCTest
@testable import FitApp

final class RatingScaleTests: XCTestCase {
    func testKneePainLabelsMatchFlippedScale() {
        // 1 is the best knee (pain free), 10 the worst.
        XCTAssertEqual(RatingScale.kneePain.lowLabel, "pain free")
        XCTAssertEqual(RatingScale.kneePain.highLabel, "bad")
        XCTAssertEqual(RatingScale.kneePain.title, "Knee pain")
    }
}
