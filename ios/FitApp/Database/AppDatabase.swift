import Foundation
import GRDB

enum AppDatabaseError: LocalizedError {
    case missingMigration(String)

    var errorDescription: String? {
        switch self {
        case .missingMigration(let name): return "Migration \(name).sql is missing from the app bundle."
        }
    }
}

/// The phone's local database. Uses the same tables as the laptop (schema/*.sql),
/// so the first sync can upload everything logged here unchanged.
final class AppDatabase {
    let writer: any DatabaseWriter

    init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// Opens (or creates) the database in Application Support. Included in iCloud device backups.
    static func openShared() throws -> AppDatabase {
        let fileManager = FileManager.default
        let folder = try fileManager
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FitApp", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("fitapp.sqlite").path
        return try AppDatabase(DatabasePool(path: path))
    }

    /// In-memory database for previews and tests.
    static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue())
    }

    // MARK: Migrations

    /// Migration names match the SQL files in schema/, in order.
    static let migrationNames = ["001_init", "002_lifting", "003_routines", "004_knee_pain_scale", "005_daily_logs"]

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        for name in migrationNames {
            migrator.registerMigration(name) { db in
                try db.execute(sql: try loadSQL(name))
            }
        }
        return migrator
    }

    private static func loadSQL(_ name: String) throws -> String {
        let url = Bundle.main.url(forResource: name, withExtension: "sql", subdirectory: "schema")
            ?? Bundle.main.url(forResource: name, withExtension: "sql")
        guard let url else { throw AppDatabaseError.missingMigration(name) }
        return try String(contentsOf: url, encoding: .utf8)
    }
}

// MARK: - Writes

extension AppDatabase {
    func saveClimb(start: Date, end: Date, rating: Int, kneeScore: Int, comments: String) throws {
        let now = Date()
        let device = DeviceID.current
        let trimmed = comments.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = WorkoutSession(
            id: newID(), type: .climb, startedAt: start, endedAt: max(start, end),
            timeZone: TimeZone.current.identifier, notes: nil, source: "phone",
            deviceId: device, createdAt: now, updatedAt: now, deleted: false)
        let climb = ClimbSession(
            id: newID(), sessionId: session.id, rating: rating,
            comments: trimmed.isEmpty ? nil : trimmed,
            deviceId: device, createdAt: now, updatedAt: now, deleted: false)
        let knee = KneeRating(
            id: newID(), sessionId: session.id, ratedAt: now, pain: kneeScore,
            context: "end_of_session", deviceId: device, createdAt: now, updatedAt: now, deleted: false)

        try writer.write { db in
            try session.insert(db)
            try climb.insert(db)
            try knee.insert(db)
        }
    }

    func saveRun(finishedAt: Date, walkSeconds: Int, walkSpeedKmh: Double,
                 runSeconds: Int, runSpeedKmh: Double, loops: Int,
                 kneeScore: Int, notes: String) throws {
        let now = Date()
        let device = DeviceID.current
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let total = TimeInterval(loops * (walkSeconds + runSeconds))
        let session = WorkoutSession(
            id: newID(), type: .run, startedAt: finishedAt.addingTimeInterval(-total), endedAt: finishedAt,
            timeZone: TimeZone.current.identifier, notes: trimmed.isEmpty ? nil : trimmed, source: "phone",
            deviceId: device, createdAt: now, updatedAt: now, deleted: false)
        let interval = RunInterval(
            id: newID(), sessionId: session.id, blockOrder: 0,
            walkSeconds: walkSeconds, walkSpeedKmh: walkSpeedKmh,
            runSeconds: runSeconds, runSpeedKmh: runSpeedKmh, loops: loops,
            deviceId: device, createdAt: now, updatedAt: now, deleted: false)
        let knee = KneeRating(
            id: newID(), sessionId: session.id, ratedAt: now, pain: kneeScore,
            context: "end_of_session", deviceId: device, createdAt: now, updatedAt: now, deleted: false)

        try writer.write { db in
            try session.insert(db)
            try interval.insert(db)
            try knee.insert(db)
        }
    }

    /// Soft delete: rows are kept with deleted = 1 so a later sync can propagate the delete.
    func deleteSession(id: String) throws {
        let now = Date()
        let device = DeviceID.current
        try writer.write { db in
            for table in ["climb_sessions", "run_intervals", "knee_ratings", "lift_sets", "session_exercises"] {
                try db.execute(
                    sql: "UPDATE \(table) SET deleted = 1, updated_at = ?, device_id = ? WHERE session_id = ?",
                    arguments: [now, device, id])
            }
            try db.execute(
                sql: "UPDATE sessions SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?",
                arguments: [now, device, id])
        }
    }
}

// MARK: - Reads

extension AppDatabase {
    func recentSessions(limit: Int = 200) throws -> [SessionSummary] {
        try writer.read { db in
            let notDeleted = Column("deleted") == false
            let sessions = try WorkoutSession
                .filter(notDeleted)
                .order(Column("started_at").desc)
                .limit(limit)
                .fetchAll(db)
            let ids = sessions.map(\.id)
            let inSessions = ids.contains(Column("session_id"))

            let climbs = try ClimbSession.filter(notDeleted && inSessions).fetchAll(db)
            let intervals = try RunInterval.filter(notDeleted && inSessions)
                .order(Column("block_order")).fetchAll(db)
            let knees = try KneeRating.filter(notDeleted && inSessions)
                .order(Column("rated_at")).fetchAll(db)
            let sets = try LiftSet.filter(notDeleted && inSessions)
                .order(Column("performed_at")).fetchAll(db)
            let setsBySession = Dictionary(grouping: sets, by: \.sessionId)
            let routineNames = Dictionary(
                try Routine.fetchAll(db).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

            let climbBySession = Dictionary(climbs.map { ($0.sessionId, $0) }, uniquingKeysWith: { _, last in last })
            let intervalsBySession = Dictionary(grouping: intervals, by: \.sessionId)
            var kneeBySession: [String: KneeRating] = [:]
            for knee in knees {
                if let sessionId = knee.sessionId { kneeBySession[sessionId] = knee }
            }

            return sessions.map { session in
                SessionSummary(
                    session: session,
                    climb: climbBySession[session.id],
                    intervals: intervalsBySession[session.id] ?? [],
                    sets: setsBySession[session.id] ?? [],
                    exerciseCount: Set((setsBySession[session.id] ?? []).map(\.exerciseId)).count,
                    routineName: session.routineId.flatMap { routineNames[$0] },
                    knee: kneeBySession[session.id])
            }
        }
    }

    /// The most recent run block, used to pre-fill the run form.
    func lastRunInterval() throws -> RunInterval? {
        try writer.read { db in
            try RunInterval
                .filter(Column("deleted") == false)
                // created_at has millisecond precision; rowid breaks ties between rows saved in the same ms.
                .order(Column("created_at").desc, Column.rowID.desc)
                .fetchOne(db)
        }
    }
}
