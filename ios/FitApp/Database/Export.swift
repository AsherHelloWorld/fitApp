import Foundation
import GRDB

/// Full dump of every table (deleted rows included) as JSON, so data is never stuck on the phone.
struct ExportBundle: Encodable {
    var exportedAt: Date
    var schemaVersion: String
    var deviceId: String
    var sessions: [WorkoutSession]
    var climbSessions: [ClimbSession]
    var runIntervals: [RunInterval]
    var kneeRatings: [KneeRating]
    var exercises: [Exercise]
    var liftSets: [LiftSet]
    var routines: [Routine]
    var routineExercises: [RoutineExercise]
    var sessionExercises: [SessionExercise]
    var sleepLogs: [SleepLog]
    var mentalCheckins: [MentalCheckin]
    var checkinFactors: [CheckinFactor]
    var foodLogs: [FoodLog]
    var studySessions: [StudySession]
}

extension AppDatabase {
    func exportJSON() throws -> URL {
        let bundle = try writer.read { db in
            ExportBundle(
                exportedAt: Date(),
                schemaVersion: AppDatabase.migrationNames.last ?? "",
                deviceId: DeviceID.current,
                sessions: try WorkoutSession.fetchAll(db),
                climbSessions: try ClimbSession.fetchAll(db),
                runIntervals: try RunInterval.fetchAll(db),
                kneeRatings: try KneeRating.fetchAll(db),
                exercises: try Exercise.fetchAll(db),
                liftSets: try LiftSet.fetchAll(db),
                routines: try Routine.fetchAll(db),
                routineExercises: try RoutineExercise.fetchAll(db),
                sessionExercises: try SessionExercise.fetchAll(db),
                sleepLogs: try SleepLog.fetchAll(db),
                mentalCheckins: try MentalCheckin.fetchAll(db),
                checkinFactors: try CheckinFactor.fetchAll(db),
                foodLogs: try FoodLog.fetchAll(db),
                studySessions: try StudySession.fetchAll(db))
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(bundle)

        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fitapp-export-\(stamp).json")
        try data.write(to: url, options: .atomic)
        return url
    }
}
