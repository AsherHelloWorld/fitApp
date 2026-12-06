import Foundation
import GRDB

// Sleep, mental check-ins, food and study (schema/005_daily_logs.sql).

struct SleepLog: SnakeCaseRecord, Identifiable, Hashable {
    static let databaseTableName = "sleep_logs"

    var id: String
    var bedAt: Date
    var wokeAt: Date
    var timeZone: String
    var quality: Int?   // 1 terrible, 10 great
    var notes: String?
    var source: String
    var deviceId: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool

    var duration: TimeInterval { wokeAt.timeIntervalSince(bedAt) }
}

struct MentalCheckin: SnakeCaseRecord, Identifiable, Hashable {
    static let databaseTableName = "mental_checkins"

    var id: String
    var checkedAt: Date
    var timeZone: String
    var mood: Int?
    var focus: Int?
    var energy: Int?
    var stress: Int?
    var notes: String?
    var deviceId: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool
}

struct CheckinFactor: SnakeCaseRecord, Identifiable, Hashable {
    static let databaseTableName = "checkin_factors"

    var id: String
    var checkinId: String
    var factor: String
    var deviceId: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool
}

/// Quick tags on a check-in. The raw value is what's stored, so never rename one; add new cases freely.
enum MentalFactor: String, CaseIterable, Identifiable, Hashable {
    case weedLastNight = "weed_last_night"
    case alcoholLastNight = "alcohol_last_night"
    case caffeine
    case nicotine
    case social
    case sick

    var id: String { rawValue }

    var label: String {
        switch self {
        case .weedLastNight: return "Weed last night"
        case .alcoholLastNight: return "Alcohol last night"
        case .caffeine: return "Caffeine today"
        case .nicotine: return "Nicotine today"
        case .social: return "Social time"
        case .sick: return "Sick"
        }
    }

    /// Label for a stored key, including keys this build doesn't know about.
    static func label(for key: String) -> String {
        MentalFactor(rawValue: key)?.label ?? key.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

struct CheckinSummary: Identifiable, Hashable {
    var checkin: MentalCheckin
    var factors: [String]
    var id: String { checkin.id }
}

enum Meal: String, Codable, CaseIterable, Identifiable {
    case breakfast, lunch, dinner, snack
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// A sensible default for the time the food was eaten.
    static func guess(for date: Date, calendar: Calendar = .current) -> Meal {
        switch calendar.component(.hour, from: date) {
        case 5..<11: return .breakfast
        case 11..<15: return .lunch
        case 17..<22: return .dinner
        default: return .snack
        }
    }
}

struct FoodLog: SnakeCaseRecord, Identifiable, Hashable {
    static let databaseTableName = "food_logs"

    var id: String
    var eatenAt: Date
    var timeZone: String
    var meal: Meal?
    var description: String
    var calories: Int?
    var deviceId: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool
}

struct StudySession: SnakeCaseRecord, Identifiable, Hashable {
    static let databaseTableName = "study_sessions"

    var id: String
    var startedAt: Date
    var endedAt: Date
    var timeZone: String
    var subject: String?
    var productivity: Int?   // 1 got nothing done, 10 locked in
    var notes: String?
    var deviceId: String
    var createdAt: Date
    var updatedAt: Date
    var deleted: Bool

    var duration: TimeInterval { endedAt.timeIntervalSince(startedAt) }
}

enum DailyLogError: LocalizedError, Equatable {
    case wakeBeforeBed
    case endBeforeStart
    case emptyCheckin
    case emptyFood
    case ratingOutOfRange
    case negativeCalories

    var errorDescription: String? {
        switch self {
        case .wakeBeforeBed: return "Wake time must be after bedtime."
        case .endBeforeStart: return "End time must be after the start."
        case .emptyCheckin: return "Add at least one rating or a note."
        case .emptyFood: return "Write down what you ate."
        case .ratingOutOfRange: return "Ratings go from 1 to 10."
        case .negativeCalories: return "Calories can't be negative."
        }
    }
}

private func cleaned(_ text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}

private func checkRating(_ value: Int?) throws {
    if let value, !(1...10).contains(value) { throw DailyLogError.ratingOutOfRange }
}

// MARK: - Writes

extension AppDatabase {
    @discardableResult
    func saveSleep(bedAt: Date, wokeAt: Date, quality: Int?, notes: String) throws -> SleepLog {
        guard wokeAt > bedAt else { throw DailyLogError.wakeBeforeBed }
        try checkRating(quality)
        let now = Date()
        let log = SleepLog(
            id: newID(), bedAt: bedAt, wokeAt: wokeAt, timeZone: TimeZone.current.identifier,
            quality: quality, notes: cleaned(notes), source: "manual",
            deviceId: DeviceID.current, createdAt: now, updatedAt: now, deleted: false)
        try writer.write { db in try log.insert(db) }
        return log
    }

    @discardableResult
    func saveCheckin(at checkedAt: Date, mood: Int?, focus: Int?, energy: Int?, stress: Int?,
                     factors: Set<MentalFactor>, notes: String) throws -> CheckinSummary {
        let ratings = [mood, focus, energy, stress]
        for rating in ratings { try checkRating(rating) }
        let note = cleaned(notes)
        guard ratings.contains(where: { $0 != nil }) || note != nil else { throw DailyLogError.emptyCheckin }

        let now = Date()
        let device = DeviceID.current
        let checkin = MentalCheckin(
            id: newID(), checkedAt: checkedAt, timeZone: TimeZone.current.identifier,
            mood: mood, focus: focus, energy: energy, stress: stress, notes: note,
            deviceId: device, createdAt: now, updatedAt: now, deleted: false)
        let keys = factors.map(\.rawValue).sorted()
        let rows = keys.map {
            CheckinFactor(id: newID(), checkinId: checkin.id, factor: $0,
                          deviceId: device, createdAt: now, updatedAt: now, deleted: false)
        }
        try writer.write { db in
            try checkin.insert(db)
            for row in rows { try row.insert(db) }
        }
        return CheckinSummary(checkin: checkin, factors: keys)
    }

    @discardableResult
    func saveFood(at eatenAt: Date, meal: Meal?, description: String, calories: Int?) throws -> FoodLog {
        guard let text = cleaned(description) else { throw DailyLogError.emptyFood }
        if let calories, calories < 0 { throw DailyLogError.negativeCalories }
        let now = Date()
        let log = FoodLog(
            id: newID(), eatenAt: eatenAt, timeZone: TimeZone.current.identifier,
            meal: meal, description: text, calories: calories,
            deviceId: DeviceID.current, createdAt: now, updatedAt: now, deleted: false)
        try writer.write { db in try log.insert(db) }
        return log
    }

    @discardableResult
    func saveStudy(start: Date, end: Date, subject: String, productivity: Int?, notes: String) throws -> StudySession {
        guard end > start else { throw DailyLogError.endBeforeStart }
        try checkRating(productivity)
        let now = Date()
        let session = StudySession(
            id: newID(), startedAt: start, endedAt: end, timeZone: TimeZone.current.identifier,
            subject: cleaned(subject), productivity: productivity, notes: cleaned(notes),
            deviceId: DeviceID.current, createdAt: now, updatedAt: now, deleted: false)
        try writer.write { db in try session.insert(db) }
        return session
    }

    func deleteStudy(id: String) throws {
        try softDelete(table: "study_sessions", id: id)
    }

    func deleteSleep(id: String) throws {
        try softDelete(table: "sleep_logs", id: id)
    }

    func deleteFood(id: String) throws {
        try softDelete(table: "food_logs", id: id)
    }

    func deleteCheckin(id: String) throws {
        let now = Date()
        let device = DeviceID.current
        try writer.write { db in
            try db.execute(
                sql: "UPDATE checkin_factors SET deleted = 1, updated_at = ?, device_id = ? WHERE checkin_id = ?",
                arguments: [now, device, id])
            try db.execute(
                sql: "UPDATE mental_checkins SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?",
                arguments: [now, device, id])
        }
    }

    private func softDelete(table: String, id: String) throws {
        let now = Date()
        let device = DeviceID.current
        try writer.write { db in
            try db.execute(
                sql: "UPDATE \(table) SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?",
                arguments: [now, device, id])
        }
    }
}

// MARK: - Reads

extension AppDatabase {
    func recentSleep(limit: Int = 30) throws -> [SleepLog] {
        try writer.read { db in
            try SleepLog.filter(Column("deleted") == false)
                .order(Column("woke_at").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// The latest sleep entry, used to pre-fill tonight's bed and wake times.
    func lastSleep() throws -> SleepLog? {
        try recentSleep(limit: 1).first
    }

    func recentCheckins(limit: Int = 30) throws -> [CheckinSummary] {
        try writer.read { db in
            let checkins = try MentalCheckin.filter(Column("deleted") == false)
                .order(Column("checked_at").desc)
                .limit(limit)
                .fetchAll(db)
            let factors = try CheckinFactor
                .filter(Column("deleted") == false && checkins.map(\.id).contains(Column("checkin_id")))
                .fetchAll(db)
            let byCheckin = Dictionary(grouping: factors, by: \.checkinId)
            return checkins.map { checkin in
                CheckinSummary(checkin: checkin, factors: (byCheckin[checkin.id] ?? []).map(\.factor).sorted())
            }
        }
    }

    func recentFood(limit: Int = 50) throws -> [FoodLog] {
        try writer.read { db in
            try FoodLog.filter(Column("deleted") == false)
                .order(Column("eaten_at").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    func recentStudy(limit: Int = 30) throws -> [StudySession] {
        try writer.read { db in
            try StudySession.filter(Column("deleted") == false)
                .order(Column("started_at").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }
}

// MARK: - Timeline

/// One sleep, mind, food or study entry, for the home screen's mixed timeline.
enum DailyEntry: Identifiable, Hashable {
    case sleep(SleepLog)
    case checkin(CheckinSummary)
    case food(FoodLog)
    case study(StudySession)

    var id: String {
        switch self {
        case .sleep(let log): return "sleep-\(log.id)"
        case .checkin(let summary): return "checkin-\(summary.id)"
        case .food(let log): return "food-\(log.id)"
        case .study(let session): return "study-\(session.id)"
        }
    }

    /// When it happened: wake time for sleep, start for study.
    var date: Date {
        switch self {
        case .sleep(let log): return log.wokeAt
        case .checkin(let summary): return summary.checkin.checkedAt
        case .food(let log): return log.eatenAt
        case .study(let session): return session.startedAt
        }
    }
}

extension AppDatabase {
    /// Newest first, across all four logs.
    func recentDailyEntries(limit: Int = 50) throws -> [DailyEntry] {
        var entries: [DailyEntry] = []
        entries += try recentSleep(limit: limit).map { DailyEntry.sleep($0) }
        entries += try recentCheckins(limit: limit).map { DailyEntry.checkin($0) }
        entries += try recentFood(limit: limit).map { DailyEntry.food($0) }
        entries += try recentStudy(limit: limit).map { DailyEntry.study($0) }
        return Array(entries.sorted { $0.date > $1.date }.prefix(limit))
    }

    func delete(_ entry: DailyEntry) throws {
        switch entry {
        case .sleep(let log): try deleteSleep(id: log.id)
        case .checkin(let summary): try deleteCheckin(id: summary.id)
        case .food(let log): try deleteFood(id: log.id)
        case .study(let session): try deleteStudy(id: session.id)
        }
    }
}
