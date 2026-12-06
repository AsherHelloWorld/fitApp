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
                    "routines", "routine_exercises", "session_exercises"] {
            XCTAssertNotNil(export.root[key], "export is missing \(key)")
        }
        XCTAssertEqual(export.sessions.count, 2)
        XCTAssertEqual(export.table("exercises").count, 20)
        XCTAssertNotNil(export.table("run_intervals").first?["walk_speed_kmh"])
        XCTAssertEqual(export.root["device_id"] as? String, DeviceID.current)
        XCTAssertNotNil(export.root["schema_version"] as? String)
    }
}
