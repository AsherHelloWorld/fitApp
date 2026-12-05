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
}

extension AppDatabase {
    func exportJSON() throws -> URL {
        let bundle = try writer.read { db in
            ExportBundle(
                exportedAt: Date(),
                schemaVersion: "001_init",
                deviceId: DeviceID.current,
                sessions: try WorkoutSession.fetchAll(db),
                climbSessions: try ClimbSession.fetchAll(db),
                runIntervals: try RunInterval.fetchAll(db),
                kneeRatings: try KneeRating.fetchAll(db))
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
