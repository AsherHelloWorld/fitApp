import XCTest
@testable import FitApp

final class ExportTests: XCTestCase {
    func testExportContainsEveryTableWithSnakeCaseKeys() throws {
        let db = try AppDatabase.inMemory()
        try db.saveClimb(start: Date(), end: Date(), rating: 6, kneeScore: 2, comments: "ok")
        try db.saveRun(finishedAt: Date(), walkSeconds: 240, walkSpeedKmh: 5.5, runSeconds: 60, runSpeedKmh: 9.5,
                       loops: 6, kneeScore: 2, notes: "")

        let url = try db.exportJSON()
        XCTAssertTrue(url.lastPathComponent.hasPrefix("fitapp-export-"))
        let export = try ExportReader.read(url)

        for key in ["sessions", "climb_sessions", "run_intervals", "knee_ratings", "exercises", "lift_sets",
                    "routines", "routine_exercises", "session_exercises",
                    "sleep_logs", "mental_checkins", "checkin_factors", "food_logs", "study_sessions"] {
            XCTAssertNotNil(export.root[key], "export is missing \(key)")
        }
        XCTAssertEqual(export.sessions.count, 2)
        XCTAssertEqual(export.table("exercises").count, 20)
        XCTAssertNotNil(export.table("run_intervals").first?["walk_speed_kmh"])
        XCTAssertEqual(export.root["device_id"] as? String, DeviceID.current)
        XCTAssertEqual(export.root["schema_version"] as? String, AppDatabase.migrationNames.last)
    }

    func testExportIncludesDailyLogs() throws {
        let db = try AppDatabase.inMemory()
        let now = Date()
        try db.saveSleep(bedAt: now.addingTimeInterval(-8 * 3600), wokeAt: now, quality: 6, notes: "")
        try db.saveCheckin(at: now, mood: 5, focus: nil, energy: nil, stress: nil, factors: [.caffeine], notes: "")
        try db.saveFood(at: now, meal: .snack, description: "banana", calories: 100)
        try db.saveStudy(start: now.addingTimeInterval(-3600), end: now, subject: "Math", productivity: 7, notes: "")

        let export = try ExportReader.read(db.exportJSON())
        XCTAssertEqual(export.table("sleep_logs").first?["quality"] as? Int, 6)
        XCTAssertNotNil(export.table("sleep_logs").first?["time_zone"] as? String)
        XCTAssertEqual(export.table("checkin_factors").first?["factor"] as? String, "caffeine")
        XCTAssertEqual(export.table("food_logs").first?["meal"] as? String, "snack")
        XCTAssertEqual(export.table("food_logs").first?["description"] as? String, "banana")
        XCTAssertEqual(export.table("study_sessions").first?["subject"] as? String, "Math")
    }
}
