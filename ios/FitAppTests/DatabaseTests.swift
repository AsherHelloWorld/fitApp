import XCTest
@testable import FitApp

final class DatabaseTests: XCTestCase {
    var db: AppDatabase!

    override func setUpWithError() throws {
        db = try AppDatabase.inMemory()
    }

    func testMigrationsRunAndStartEmpty() throws {
        XCTAssertTrue(try db.recentSessions().isEmpty)
        XCTAssertNil(try db.lastRunInterval())
        XCTAssertNil(try db.openLiftSession())
    }

    func testSaveClimbStoresSessionRatingKneeAndComments() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let end = start.addingTimeInterval(5400)
        try db.saveClimb(start: start, end: end, rating: 7, kneeScore: 2, comments: "  fingers tweaky \n")

        let sessions = try db.recentSessions()
        XCTAssertEqual(sessions.count, 1)
        let summary = try XCTUnwrap(sessions.first)
        XCTAssertEqual(summary.session.type, .climb)
        XCTAssertEqual(summary.session.endedAt?.timeIntervalSince(summary.session.startedAt) ?? 0, 5400, accuracy: 0.01)
        XCTAssertEqual(summary.climb?.rating, 7)
        XCTAssertEqual(summary.climb?.comments, "fingers tweaky")
        XCTAssertEqual(summary.knee?.pain, 2)   // 1 = pain-free, 10 = extremely painful
        XCTAssertEqual(summary.knee?.context, "end_of_session")
        XCTAssertEqual(summary.knee?.sessionId, summary.session.id)
    }

    func testEmptyCommentsAreStoredAsNil() throws {
        try db.saveClimb(start: Date(), end: Date(), rating: 5, kneeScore: 1, comments: "   ")
        XCTAssertNil(try db.recentSessions().first?.climb?.comments)
    }

    func testClimbEndBeforeStartIsClampedToStart() throws {
        let start = Date()
        try db.saveClimb(start: start, end: start.addingTimeInterval(-60), rating: 5, kneeScore: 1, comments: "")
        let session = try XCTUnwrap(db.recentSessions().first?.session)
        XCTAssertEqual(session.endedAt?.timeIntervalSince(session.startedAt) ?? -1, 0, accuracy: 0.01)
    }

    func testSaveRunStoresIntervalAndDerivesStartTime() throws {
        let finished = Date(timeIntervalSince1970: 2_000_000)
        try db.saveRun(finishedAt: finished, walkSeconds: 240, walkSpeedKmh: 5.5,
                       runSeconds: 60, runSpeedKmh: 9.5, loops: 6, kneeScore: 3, notes: "")

        let summary = try XCTUnwrap(db.recentSessions().first)
        XCTAssertEqual(summary.session.type, .run)
        XCTAssertEqual(summary.session.endedAt?.timeIntervalSince1970 ?? 0, 2_000_000, accuracy: 0.01)
        XCTAssertEqual(summary.session.startedAt.timeIntervalSince1970, 2_000_000 - 1800, accuracy: 0.01)
        XCTAssertEqual(summary.intervals.count, 1)
        XCTAssertEqual(summary.intervals.first?.loops, 6)
        XCTAssertEqual(summary.intervals.first?.summary.runShare ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertNil(summary.session.notes)
    }

    func testLastRunIntervalReturnsMostRecent() throws {
        try db.saveRun(finishedAt: Date(), walkSeconds: 240, walkSpeedKmh: 5, runSeconds: 60, runSpeedKmh: 9,
                       loops: 4, kneeScore: 1, notes: "")
        try db.saveRun(finishedAt: Date(), walkSeconds: 180, walkSpeedKmh: 5.5, runSeconds: 120, runSpeedKmh: 10,
                       loops: 6, kneeScore: 1, notes: "")
        let last = try XCTUnwrap(db.lastRunInterval())
        XCTAssertEqual(last.walkSeconds, 180)
        XCTAssertEqual(last.runSeconds, 120)
    }

    func testRecentSessionsNewestFirst() throws {
        let base = Date(timeIntervalSince1970: 3_000_000)
        try db.saveClimb(start: base, end: base, rating: 5, kneeScore: 1, comments: "older")
        try db.saveClimb(start: base.addingTimeInterval(86_400), end: base.addingTimeInterval(86_400),
                         rating: 6, kneeScore: 1, comments: "newer")
        XCTAssertEqual(try db.recentSessions().map { $0.climb?.comments }, ["newer", "older"])
    }

    func testDeleteIsSoftAndHidesSession() throws {
        try db.saveRun(finishedAt: Date(), walkSeconds: 60, walkSpeedKmh: 5, runSeconds: 60, runSpeedKmh: 9,
                       loops: 1, kneeScore: 1, notes: "")
        let id = try XCTUnwrap(db.recentSessions().first?.id)
        try db.deleteSession(id: id)

        XCTAssertTrue(try db.recentSessions().isEmpty)
        XCTAssertNil(try db.lastRunInterval())

        let export = try ExportReader.read(db.exportJSON())
        XCTAssertEqual(export.sessions.count, 1)
        XCTAssertEqual(export.sessions.first?["deleted"] as? Bool, true)
        XCTAssertEqual(export.table("run_intervals").first?["deleted"] as? Bool, true)
        XCTAssertEqual(export.table("knee_ratings").first?["deleted"] as? Bool, true)
    }

    func testRowsCarryDeviceIdAndLowercaseUUIDs() throws {
        try db.saveClimb(start: Date(), end: Date(), rating: 5, kneeScore: 1, comments: "")
        let session = try XCTUnwrap(db.recentSessions().first?.session)
        XCTAssertEqual(session.deviceId, DeviceID.current)
        XCTAssertEqual(session.id, session.id.lowercased())
        XCTAssertNotNil(UUID(uuidString: session.id))
    }
}

/// Reads an export file back as loosely typed JSON, so tests don't depend on GRDB.
struct ExportReader {
    let root: [String: Any]

    static func read(_ url: URL) throws -> ExportReader {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return ExportReader(root: try XCTUnwrap(object as? [String: Any]))
    }

    func table(_ key: String) -> [[String: Any]] { root[key] as? [[String: Any]] ?? [] }
    var sessions: [[String: Any]] { table("sessions") }
}
