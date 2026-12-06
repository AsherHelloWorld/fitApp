import XCTest
@testable import FitApp

final class LiftingTests: XCTestCase {
    var db: AppDatabase!
    var exercises: [Exercise] = []

    override func setUpWithError() throws {
        db = try AppDatabase.inMemory()
        exercises = try db.exercises()
    }

    private func exercise(_ name: String) throws -> Exercise {
        try XCTUnwrap(exercises.first { $0.name == name }, "missing seeded exercise \(name)")
    }

    func testSeededExerciseCatalog() throws {
        XCTAssertEqual(exercises.count, 20)
        XCTAssertEqual(try exercise("Back squat").kneeLoad, .high)
        XCTAssertEqual(try exercise("Bench press").kneeLoad, KneeLoad.none)
        XCTAssertEqual(exercises.map(\.name), exercises.map(\.name).sorted { $0.lowercased() < $1.lowercased() })
    }

    func testAddExerciseAndRejectDuplicateName() throws {
        let created = try db.addExercise(name: "  Box Jump ", kneeLoad: .high)
        XCTAssertEqual(created.name, "Box Jump")
        XCTAssertEqual(try db.exercises().count, 21)
        XCTAssertThrowsError(try db.addExercise(name: "box jump", kneeLoad: .high))
    }

    func testStartSessionCopiesPlanInOrder() throws {
        let squat = try exercise("Back squat"), bench = try exercise("Bench press")
        let session = try db.startLiftSession(routineId: nil, plan: [
            .init(exerciseId: squat.id, plannedSets: 5, targetReps: 5),
            .init(exerciseId: bench.id, plannedSets: 3, targetReps: nil),
        ])
        XCTAssertEqual(try db.openLiftSession()?.id, session.id)

        let planned = try db.plannedExercises(sessionId: session.id)
        XCTAssertEqual(planned.map(\.exercise.id), [squat.id, bench.id])
        XCTAssertEqual(planned.map(\.plan.plannedSets), [5, 3])
        XCTAssertEqual(planned.map(\.plan.targetReps), [5, nil])
        XCTAssertTrue(planned.allSatisfy { $0.sets.isEmpty })
    }

    func testLoggingAndDeletingSets() throws {
        let squat = try exercise("Back squat")
        let session = try db.startLiftSession(routineId: nil, plan: [.init(exerciseId: squat.id, plannedSets: 3, targetReps: 5)])
        try db.addSet(sessionId: session.id, exerciseId: squat.id, setNumber: 1, reps: 5, weightKg: 100)
        let second = try db.addSet(sessionId: session.id, exerciseId: squat.id, setNumber: 2, reps: 4, weightKg: 100)

        XCTAssertEqual(try db.plannedExercises(sessionId: session.id).first?.sets.map(\.setNumber), [1, 2])
        try db.deleteSet(id: second.id)
        XCTAssertEqual(try db.plannedExercises(sessionId: session.id).first?.sets.map(\.reps), [5])
    }

    func testAddRemoveAndResizeExercisesMidSession() throws {
        let squat = try exercise("Back squat"), row = try exercise("Barbell row")
        let session = try db.startLiftSession(routineId: nil, plan: [.init(exerciseId: squat.id, plannedSets: 3, targetReps: nil)])

        try db.addExerciseToSession(sessionId: session.id, exerciseId: row.id)
        var planned = try db.plannedExercises(sessionId: session.id)
        XCTAssertEqual(planned.map(\.exercise.id), [squat.id, row.id])
        XCTAssertEqual(planned.last?.plan.position, 1)
        XCTAssertEqual(planned.last?.plan.plannedSets, 3)

        try db.setPlannedSets(sessionExerciseId: planned[0].plan.id, count: 4)
        try db.setPlannedSets(sessionExerciseId: planned[1].plan.id, count: -2)
        planned = try db.plannedExercises(sessionId: session.id)
        XCTAssertEqual(planned.map(\.plan.plannedSets), [4, 0])

        try db.removeExerciseFromSession(sessionExerciseId: planned[1].plan.id)
        XCTAssertEqual(try db.plannedExercises(sessionId: session.id).map(\.exercise.id), [squat.id])
    }

    func testPreviousSetsComeFromTheLatestEarlierSessionOnly() throws {
        let squat = try exercise("Back squat")
        let first = try db.startLiftSession(routineId: nil, plan: [.init(exerciseId: squat.id, plannedSets: 2, targetReps: 5)])
        try db.addSet(sessionId: first.id, exerciseId: squat.id, setNumber: 1, reps: 5, weightKg: 90)
        try db.addSet(sessionId: first.id, exerciseId: squat.id, setNumber: 2, reps: 5, weightKg: 92.5)
        try db.finishLiftSession(id: first.id, kneeScore: 2, notes: "")

        let second = try db.startLiftSession(routineId: nil, plan: [.init(exerciseId: squat.id, plannedSets: 2, targetReps: 5)])
        try db.addSet(sessionId: second.id, exerciseId: squat.id, setNumber: 1, reps: 5, weightKg: 95)

        let previous = try db.previousSets(exerciseId: squat.id, excludingSession: second.id)
        XCTAssertEqual(previous.map(\.weightKg), [90, 92.5])
        XCTAssertTrue(try db.previousSets(exerciseId: try exercise("Deadlift").id, excludingSession: second.id).isEmpty)
    }

    func testFinishClosesSessionAndShowsInHistory() throws {
        let squat = try exercise("Back squat")
        let session = try db.startLiftSession(routineId: nil, plan: [.init(exerciseId: squat.id, plannedSets: 1, targetReps: 5)])
        try db.addSet(sessionId: session.id, exerciseId: squat.id, setNumber: 1, reps: 5, weightKg: 100)
        try db.finishLiftSession(id: session.id, kneeScore: 3, notes: " felt good ")

        XCTAssertNil(try db.openLiftSession())
        let summary = try XCTUnwrap(db.recentSessions().first)
        XCTAssertNotNil(summary.session.endedAt)
        XCTAssertEqual(summary.session.notes, "felt good")
        XCTAssertEqual(summary.sets.count, 1)
        XCTAssertEqual(summary.exerciseCount, 1)
        XCTAssertEqual(summary.knee?.pain, 3)
    }

    func testDeletingLiftSessionHidesItsSetsFromPrevious() throws {
        let squat = try exercise("Back squat")
        let first = try db.startLiftSession(routineId: nil, plan: [.init(exerciseId: squat.id, plannedSets: 1, targetReps: 5)])
        try db.addSet(sessionId: first.id, exerciseId: squat.id, setNumber: 1, reps: 5, weightKg: 90)
        try db.deleteSession(id: first.id)

        let second = try db.startLiftSession(routineId: nil, plan: [])
        XCTAssertTrue(try db.previousSets(exerciseId: squat.id, excludingSession: second.id).isEmpty)
        XCTAssertEqual(try db.openLiftSession()?.id, second.id)
    }
}
