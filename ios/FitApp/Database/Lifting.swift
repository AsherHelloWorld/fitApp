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

    struct PlanItem {
        var exerciseId: String
        var plannedSets: Int
        var targetReps: Int?
    }

    /// Starts a lifting session, copying the chosen plan into session_exercises.
    func startLiftSession(routineId: String?, plan: [PlanItem]) throws -> WorkoutSession {
        let now = Date()
        let device = DeviceID.current
        let session = WorkoutSession(
            id: newID(), type: .lift, startedAt: now, endedAt: nil,
            timeZone: TimeZone.current.identifier, notes: nil, source: "phone",
            deviceId: device, createdAt: now, updatedAt: now, deleted: false, routineId: routineId)
        let rows = plan.enumerated().map { index, item in
            SessionExercise(
                id: newID(), sessionId: session.id, exerciseId: item.exerciseId, position: index,
                plannedSets: item.plannedSets, targetReps: item.targetReps,
                deviceId: device, createdAt: now, updatedAt: now, deleted: false)
        }
        try writer.write { db in
            try session.insert(db)
            for row in rows { try row.insert(db) }
        }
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

    // MARK: Session plan

    /// The session's exercises in order, each with its logged sets.
    func plannedExercises(sessionId: String) throws -> [PlannedExercise] {
        try writer.read { db in
            let plans = try SessionExercise
                .filter(Column("deleted") == false && Column("session_id") == sessionId)
                .order(Column("position"))
                .fetchAll(db)
            let sets = try LiftSet
                .filter(Column("deleted") == false && Column("session_id") == sessionId)
                .order(Column("set_number"))
                .fetchAll(db)
            let exerciseIds = plans.map(\.exerciseId)
            let exercises = try Exercise.filter(exerciseIds.contains(Column("id"))).fetchAll(db)
            let exerciseById = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let setsByExercise = Dictionary(grouping: sets, by: \.exerciseId)
            return plans.compactMap { plan in
                guard let exercise = exerciseById[plan.exerciseId] else { return nil }
                return PlannedExercise(plan: plan, exercise: exercise, sets: setsByExercise[plan.exerciseId] ?? [])
            }
        }
    }

    func addExerciseToSession(sessionId: String, exerciseId: String, plannedSets: Int = 3, targetReps: Int? = nil) throws {
        let now = Date()
        let device = DeviceID.current
        try writer.write { db in
            let nextPosition = (try Int.fetchOne(db, sql: """
                SELECT MAX(position) FROM session_exercises WHERE session_id = ? AND deleted = 0
                """, arguments: [sessionId]) ?? -1) + 1
            let row = SessionExercise(
                id: newID(), sessionId: sessionId, exerciseId: exerciseId, position: nextPosition,
                plannedSets: plannedSets, targetReps: targetReps,
                deviceId: device, createdAt: now, updatedAt: now, deleted: false)
            try row.insert(db)
        }
    }

    func setPlannedSets(sessionExerciseId: String, count: Int) throws {
        let now = Date()
        try writer.write { db in
            try db.execute(
                sql: "UPDATE session_exercises SET planned_sets = ?, updated_at = ?, device_id = ? WHERE id = ?",
                arguments: [max(0, count), now, DeviceID.current, sessionExerciseId])
        }
    }

    func removeExerciseFromSession(sessionExerciseId: String) throws {
        let now = Date()
        try writer.write { db in
            try db.execute(
                sql: "UPDATE session_exercises SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?",
                arguments: [now, DeviceID.current, sessionExerciseId])
        }
    }

    func routineName(id: String) throws -> String? {
        try writer.read { db in
            try String.fetchOne(db, sql: "SELECT name FROM routines WHERE id = ?", arguments: [id])
        }
    }

    // MARK: Routines

    func routineDetails() throws -> [RoutineDetail] {
        try writer.read { db in
            let routines = try Routine
                .filter(Column("deleted") == false)
                .order(Column("position"), Column("name"))
                .fetchAll(db)
            let items = try RoutineExercise
                .filter(Column("deleted") == false)
                .order(Column("position"))
                .fetchAll(db)
            let exercises = try Exercise.fetchAll(db)
            let exerciseById = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let itemsByRoutine = Dictionary(grouping: items, by: \.routineId)
            return routines.map { routine in
                RoutineDetail(
                    routine: routine,
                    items: (itemsByRoutine[routine.id] ?? []).compactMap { item in
                        exerciseById[item.exerciseId].map { RoutineDetail.Item(routineExercise: item, exercise: $0) }
                    })
            }
        }
    }
}

// MARK: - Seeding routines from routines.json

struct RoutineSeed: Decodable {
    struct SeedRoutine: Decodable {
        var id: String
        var name: String
        var exercises: [SeedExercise]
    }

    struct SeedExercise: Decodable {
        var name: String
        var sets: Int
        var reps: Int?
        var kneeLoad: KneeLoad?
    }

    var version: Int
    var routines: [SeedRoutine]
}

extension AppDatabase {
    private static let seedVersionKey = "routineSeedVersion"

    /// Loads routines.json from the app bundle when its version is newer than the last one applied.
    /// Routines are matched by id; their exercise lists are replaced. Exercises are matched by name
    /// (case-insensitive) and created if missing.
    func applyRoutineSeedIfNeeded() throws {
        guard let url = Bundle.main.url(forResource: "routines", withExtension: "json") else { return }
        let seed = try JSONDecoder().decode(RoutineSeed.self, from: Data(contentsOf: url))
        let applied = UserDefaults.standard.integer(forKey: Self.seedVersionKey)
        guard seed.version > applied else { return }
        try applyRoutineSeed(seed)
        UserDefaults.standard.set(seed.version, forKey: Self.seedVersionKey)
    }

    /// Applies a seed unconditionally (idempotent: re-applying replaces each routine's exercise list).
    func applyRoutineSeed(_ seed: RoutineSeed) throws {
        let now = Date()
        let device = DeviceID.current
        try writer.write { db in
            for (index, seedRoutine) in seed.routines.enumerated() {
                let routineId = seedRoutine.id.lowercased()
                if var existing = try Routine.fetchOne(db, key: routineId) {
                    existing.name = seedRoutine.name
                    existing.position = index
                    existing.deleted = false
                    existing.updatedAt = now
                    existing.deviceId = device
                    try existing.update(db)
                } else {
                    try Routine(id: routineId, name: seedRoutine.name, notes: nil, position: index,
                                deviceId: device, createdAt: now, updatedAt: now, deleted: false).insert(db)
                }

                try db.execute(
                    sql: "UPDATE routine_exercises SET deleted = 1, updated_at = ?, device_id = ? WHERE routine_id = ? AND deleted = 0",
                    arguments: [now, device, routineId])

                for (position, item) in seedRoutine.exercises.enumerated() {
                    let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let exerciseId: String
                    if let found = try String.fetchOne(db, sql: """
                        SELECT id FROM exercises WHERE deleted = 0 AND name = ? COLLATE NOCASE LIMIT 1
                        """, arguments: [name]) {
                        exerciseId = found
                    } else {
                        let exercise = Exercise(id: newID(), name: name, kneeLoad: item.kneeLoad ?? .unknown,
                                                deviceId: device, createdAt: now, updatedAt: now, deleted: false)
                        try exercise.insert(db)
                        exerciseId = exercise.id
                    }
                    try RoutineExercise(
                        id: newID(), routineId: routineId, exerciseId: exerciseId, position: position,
                        targetSets: max(1, item.sets), targetReps: item.reps,
                        deviceId: device, createdAt: now, updatedAt: now, deleted: false).insert(db)
                }
            }
        }
    }
}
