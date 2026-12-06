import XCTest
@testable import FitApp

final class RatingScaleTests: XCTestCase {
    func testKneePainLabelsMatchFlippedScale() {
        // 1 is the best knee (pain free), 10 the worst.
        XCTAssertEqual(RatingScale.kneePain.lowLabel, "pain free")
        XCTAssertEqual(RatingScale.kneePain.highLabel, "bad")
        XCTAssertEqual(RatingScale.kneePain.title, "Knee pain")
    }

    func testDailyScalesHaveDistinctTitlesAndStressIsHighBad() {
        let scales: [RatingScale] = [.mood, .focus, .energy, .stress, .sleepQuality, .productivity]
        XCTAssertEqual(Set(scales.map(\.title)).count, scales.count)
        XCTAssertEqual(RatingScale.focus.lowLabel, "brain fog")
        XCTAssertEqual(RatingScale.stress.lowLabel, "calm")
        XCTAssertEqual(RatingScale.stress.highLabel, "very stressed")
    }
}
