import Foundation
import GRDB

/// Column names in SQL are snake_case; Swift properties are camelCase.
protocol SnakeCaseRecord: Codable, FetchableRecord, PersistableRecord {}

extension SnakeCaseRecord {
    static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy { .convertFromSnakeCase }
    static var databaseColumnEncodingStrategy: DatabaseColumnEncodingStrategy { .convertToSnakeCase }
}

enum SessionType: String, Codable, CaseIterable {
    case lift, climb, run, other
}

struct WorkoutSession: SnakeCaseRecord, Identifiable, Hashable {
    static let databaseTableName = "sessions"

    var id: String
    var type: SessionType
    var startedAt: Date
    var endedAt: Date?
    var timeZone: String
    var notes: String?
    var source: String
    var deviceId: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool
}

struct ClimbSession: SnakeCaseRecord, Identifiable, Hashable {
    static let databaseTableName = "climb_sessions"

    var id: String
    var sessionId: String
    var rating: Int
    var comments: String?
    var deviceId: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool
}

struct RunInterval: SnakeCaseRecord, Identifiable, Hashable {
    static let databaseTableName = "run_intervals"

    var id: String
    var sessionId: String
    var blockOrder: Int
    var walkSeconds: Int
    var walkSpeedKmh: Double
    var runSeconds: Int
    var runSpeedKmh: Double
    var loops: Int
    var deviceId: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool

    var summary: RunSummary {
        RunSummary(walkSeconds: Double(walkSeconds), walkKmh: walkSpeedKmh,
                   runSeconds: Double(runSeconds), runKmh: runSpeedKmh, loops: loops)
    }
}

struct KneeRating: SnakeCaseRecord, Identifiable, Hashable {
    static let databaseTableName = "knee_ratings"

    var id: String
    var sessionId: String?
    var ratedAt: Date
    var score: Int
    var context: String
    var deviceId: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool
}

/// A session with everything attached to it, for display.
struct SessionSummary: Identifiable, Hashable {
    var session: WorkoutSession
    var climb: ClimbSession?
    var intervals: [RunInterval]
    var knee: KneeRating?

    var id: String { session.id }
}
