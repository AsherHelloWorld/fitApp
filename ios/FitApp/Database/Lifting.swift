import Foundation
import GRDB

/// Lifting is logged live, set by set, and every set is saved immediately,
/// so nothing is lost if the app is closed mid-workout.
extension AppDatabase {
    /// An unfinished lifting session (ended_at is NULL), if one exists.
    func openLiftSession() throws -> WorkoutSession? {
        try writer.read { db in
            try WorkoutSession
                .filter(Column("deleted") == false && Column("type") == SessionType.lift.rawValue && Column("ended_at") == nil)
                .order(Column("started_at").desc)
                .fetchOne(db)
        }
    }

    func startLiftSession() throws -> WorkoutSession {
        let now = Date()
        let session = WorkoutSession(
            id: newID(), type: .lift, startedAt: now, endedAt: nil,
            timeZone: TimeZone.current.identifier, notes: nil, source: "phone",
            deviceId: DeviceID.current, createdAt: now, updatedAt: now, deleted: false)
        try writer.write { db in try session.insert(db) }
        return session
    }

    func finishLiftSession(id: String, kneeScore: Int, notes: String) throws {
        let now = Date()
        let device = DeviceID.current
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let notesValue: String? = trimmed.isEmpty ? nil : trimmed
        let knee = KneeRating(
            id: newID(), sessionId: id, ratedAt: now, score: kneeScore,
            context: "end_of_session", deviceId: device, createdAt: now, updatedAt: now, deleted: false)
        try writer.write { db in
            try db.execute(
                sql: "UPDATE sessions SET ended_at = ?, notes = ?, updated_at = ?, device_id = ? WHERE id = ?",
                arguments: [now, notesValue, now, device, id])
            try knee.insert(db)
        }
    }

    // MARK: Exercises

    func exercises() throws -> [Exercise] {
        try writer.read { db in
            try Exercise
                .filter(Column("deleted") == false)
                .order(Column("name").collating(.nocase))
                .fetchAll(db)
        }
    }

    /// Exercises ordered by how recently they were used, for the picker.
    func recentExerciseIDs(limit: Int = 8) throws -> [String] {
        try writer.read { db in
            try String.fetchAll(db, sql: """
                SELECT exercise_id FROM lift_sets
                WHERE deleted = 0
                GROUP BY exercise_id
                ORDER BY MAX(performed_at) DESC
                LIMIT ?
                """, arguments: [limit])
        }
    }

    func addExercise(name: String, kneeLoad: KneeLoad) throws -> Exercise {
        let now = Date()
        let exercise = Exercise(
            id: newID(), name: name.trimmingCharacters(in: .whitespacesAndNewlines), kneeLoad: kneeLoad,
            deviceId: DeviceID.current, createdAt: now, updatedAt: now, deleted: false)
        try writer.write { db in try exercise.insert(db) }
        return exercise
    }

    // MARK: Sets

    func sets(sessionId: String) throws -> [LiftSet] {
        try writer.read { db in
            try LiftSet
                .filter(Column("deleted") == false && Column("session_id") == sessionId)
                .order(Column("performed_at"))
                .fetchAll(db)
        }
    }

    /// Sets of this exercise from the most recent earlier session, to pre-fill reps and weight.
    func previousSets(exerciseId: String, excludingSession sessionId: String) throws -> [LiftSet] {
        try writer.read { db in
            guard let lastSessionId = try String.fetchOne(db, sql: """
                SELECT session_id FROM lift_sets
                WHERE deleted = 0 AND exercise_id = ? AND session_id != ?
                ORDER BY performed_at DESC
                LIMIT 1
                """, arguments: [exerciseId, sessionId]) else { return [] }
            return try LiftSet
                .filter(Column("deleted") == false && Column("exercise_id") == exerciseId && Column("session_id") == lastSessionId)
                .order(Column("set_number"))
                .fetchAll(db)
        }
    }

    @discardableResult
    func addSet(sessionId: String, exerciseId: String, setNumber: Int, reps: Int, weightKg: Double) throws -> LiftSet {
        let now = Date()
        let set = LiftSet(
            id: newID(), sessionId: sessionId, exerciseId: exerciseId, setNumber: setNumber,
            reps: reps, weightKg: weightKg, rpe: nil, performedAt: now,
            deviceId: DeviceID.current, createdAt: now, updatedAt: now, deleted: false)
        try writer.write { db in try set.insert(db) }
        return set
    }

    func deleteSet(id: String) throws {
        let now = Date()
        try writer.write { db in
            try db.execute(
                sql: "UPDATE lift_sets SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?",
                arguments: [now, DeviceID.current, id])
        }
    }
}
