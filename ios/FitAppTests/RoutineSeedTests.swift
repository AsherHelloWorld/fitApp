import XCTest
@testable import FitApp

final class RoutineSeedTests: XCTestCase {
    var db: AppDatabase!

    override func setUpWithError() throws {
        db = try AppDatabase.inMemory()
    }

    private let legsId = "e48109e6-a264-55bf-a507-bcc443d7c37a"

    private func seed(version: Int, exercises: [RoutineSeed.SeedExercise]) -> RoutineSeed {
        RoutineSeed(version: version, routines: [.init(id: legsId.uppercased(), name: "Legs", exercises: exercises)])
    }

    func testSeedCreatesRoutineAndMatchesExistingExercisesByName() throws {
        try db.applyRoutineSeed(seed(version: 1, exercises: [
            .init(name: "leg PRESS", sets: 6, reps: 8, kneeLoad: .high),          // matches seeded "Leg press"
            .init(name: "Nordic Curl", sets: 3, reps: nil, kneeLoad: .low),       // new exercise
        ]))

        let details = try db.routineDetails()
        XCTAssertEqual(details.count, 1)
        let legs = try XCTUnwrap(details.first)
        XCTAssertEqual(legs.routine.id, legsId)   // stored lowercase
        XCTAssertEqual(legs.items.map(\.exercise.name), ["Leg press", "Nordic Curl"])
        XCTAssertEqual(legs.items.map(\.routineExercise.targetSets), [6, 3])
        XCTAssertEqual(legs.items.map(\.routineExercise.targetReps), [8, nil])
        XCTAssertEqual(legs.items.last?.exercise.kneeLoad, .low)
        XCTAssertEqual(try db.exercises().count, 21)
    }

    func testReapplyingReplacesExerciseListWithoutDuplicates() throws {
        try db.applyRoutineSeed(seed(version: 1, exercises: [.init(name: "Leg Press", sets: 6, reps: 8, kneeLoad: nil)]))
        try db.applyRoutineSeed(seed(version: 2, exercises: [
            .init(name: "Leg Extension", sets: 4, reps: 10, kneeLoad: nil),
            .init(name: "Leg Press", sets: 5, reps: 8, kneeLoad: nil),
        ]))

        let details = try db.routineDetails()
        XCTAssertEqual(details.count, 1)
        XCTAssertEqual(details.first?.items.map(\.exercise.name), ["Leg extension", "Leg press"])
        XCTAssertEqual(details.first?.items.map(\.routineExercise.targetSets), [4, 5])
        XCTAssertEqual(try db.exercises().count, 20)
    }

    func testSetsAreAtLeastOne() throws {
        try db.applyRoutineSeed(seed(version: 1, exercises: [.init(name: "Leg Press", sets: 0, reps: 8, kneeLoad: nil)]))
        XCTAssertEqual(try db.routineDetails().first?.items.first?.routineExercise.targetSets, 1)
    }

    func testBundledRoutinesFileDecodesAndApplies() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "routines", withExtension: "json"))
        let bundled = try JSONDecoder().decode(RoutineSeed.self, from: Data(contentsOf: url))
        try db.applyRoutineSeed(bundled)

        let details = try db.routineDetails()
        XCTAssertEqual(details.map(\.routine.name), bundled.routines.map(\.name))
        for (detail, routine) in zip(details, bundled.routines) {
            XCTAssertEqual(detail.items.count, routine.exercises.count, routine.name)
        }
    }

    func testStartingFromRoutineLinksSessionAndShowsRoutineName() throws {
        try db.applyRoutineSeed(seed(version: 1, exercises: [.init(name: "Leg Press", sets: 6, reps: 8, kneeLoad: nil)]))
        let legs = try XCTUnwrap(db.routineDetails().first)
        let plan = legs.items.map {
            AppDatabase.PlanItem(exerciseId: $0.exercise.id, plannedSets: $0.routineExercise.targetSets,
                                 targetReps: $0.routineExercise.targetReps)
        }
        let session = try db.startLiftSession(routineId: legs.routine.id, plan: plan)

        XCTAssertEqual(session.routineId, legsId)
        XCTAssertEqual(try db.routineName(id: legsId), "Legs")
        XCTAssertEqual(try db.recentSessions().first?.routineName, "Legs")
        XCTAssertEqual(try db.plannedExercises(sessionId: session.id).first?.plan.plannedSets, 6)
    }
}
