import XCTest
@testable import FitApp

final class RunMathTests: XCTestCase {
    func testTreadmillLoopSummary() {
        // 4 min walk at 5.5 km/h + 1 min run at 9.5 km/h, 6 loops
        let summary = RunSummary(walkSeconds: 240, walkKmh: 5.5, runSeconds: 60, runKmh: 9.5, loops: 6)
        XCTAssertEqual(summary.totalSeconds, 1800)
        XCTAssertEqual(summary.runningSeconds, 360)
        XCTAssertEqual(summary.runShare, 0.2, accuracy: 1e-9)
        XCTAssertEqual(summary.distanceKm, 3.15, accuracy: 1e-9)
    }

    func testRunShareIsZeroForEmptyLoop() {
        let summary = RunSummary(walkSeconds: 0, walkKmh: 0, runSeconds: 0, runKmh: 0, loops: 3)
        XCTAssertEqual(summary.runShare, 0)
        XCTAssertEqual(summary.totalSeconds, 0)
    }

    func testDurationFormatting() {
        XCTAssertEqual(Format.duration(0), "0:00")
        XCTAssertEqual(Format.duration(1800), "30:00")
        XCTAssertEqual(Format.duration(4500), "1:15:00")
        XCTAssertEqual(Format.duration(59.6), "1:00")
    }

    func testPaceFormatting() {
        XCTAssertEqual(Format.pace(speed: 10, unit: .kmh), "6:00 /km")
        XCTAssertEqual(Format.pace(speed: 6, unit: .mph), "10:00 /mi")
        XCTAssertEqual(Format.pace(speed: 0, unit: .kmh), "–")
    }

    func testMinutesAndPercentFormatting() {
        XCTAssertEqual(Format.minutes(4), "4")
        XCTAssertEqual(Format.minutes(1.5), "1.5")
        XCTAssertEqual(Format.percent(0.2), "20%")
    }

    func testSpeedUnitConversionRoundTrips() {
        XCTAssertEqual(SpeedUnit.kmh.toKmh(9.5), 9.5)
        XCTAssertEqual(SpeedUnit.mph.toKmh(1), 1.609344, accuracy: 1e-9)
        XCTAssertEqual(SpeedUnit.mph.fromKmh(SpeedUnit.mph.toKmh(6.2)), 6.2, accuracy: 1e-9)
    }

    func testWeightUnitConversionAndDisplay() {
        XCTAssertEqual(WeightUnit.lb.toKg(WeightUnit.lb.fromKg(60)), 60, accuracy: 1e-9)
        XCTAssertEqual(WeightUnit.kg.display(60), "60")
        XCTAssertEqual(WeightUnit.kg.display(62.4), "62.5")
        XCTAssertEqual(WeightUnit.lb.display(60), "132.5")   // 132.28 lb rounded to 0.5
        XCTAssertEqual(WeightUnit.lb.display(WeightUnit.lb.toKg(135)), "135")
    }
}
