import XCTest
@testable import FitApp

final class DailyLogsTests: XCTestCase {
    var db: AppDatabase!
    let base = Date(timeIntervalSince1970: 1_765_000_000)

    override func setUpWithError() throws {
        db = try AppDatabase.inMemory()
    }

    // MARK: Sleep

    func testSaveSleepStoresTimesQualityAndTimeZone() throws {
        let bed = base, wake = base.addingTimeInterval(7.5 * 3600)
        try db.saveSleep(bedAt: bed, wokeAt: wake, quality: 7, notes: "  woke once \n")

        let log = try XCTUnwrap(db.lastSleep())
        XCTAssertEqual(log.bedAt.timeIntervalSince1970, bed.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertEqual(log.duration, 7.5 * 3600, accuracy: 0.01)
        XCTAssertEqual(log.quality, 7)
        XCTAssertEqual(log.notes, "woke once")
        XCTAssertEqual(log.source, "manual")
        XCTAssertEqual(log.timeZone, TimeZone.current.identifier)
        XCTAssertEqual(log.deviceId, DeviceID.current)
    }

    func testSleepRejectsWakeBeforeBedAndBadQuality() throws {
        XCTAssertThrowsError(try db.saveSleep(bedAt: base, wokeAt: base, quality: nil, notes: "")) {
            XCTAssertEqual($0 as? DailyLogError, .wakeBeforeBed)
        }
        XCTAssertThrowsError(try db.saveSleep(bedAt: base, wokeAt: base.addingTimeInterval(60), quality: 11, notes: "")) {
            XCTAssertEqual($0 as? DailyLogError, .ratingOutOfRange)
        }
        XCTAssertTrue(try db.recentSleep().isEmpty)
    }

    // MARK: Mind

    func testSaveCheckinStoresRatingsFactorsAndNotes() throws {
        try db.saveCheckin(at: base, mood: 6, focus: 3, energy: nil, stress: 8,
                           factors: [.weedLastNight, .caffeine], notes: " foggy ")

        let summary = try XCTUnwrap(db.recentCheckins().first)
        XCTAssertEqual(summary.checkin.mood, 6)
        XCTAssertEqual(summary.checkin.focus, 3)
        XCTAssertNil(summary.checkin.energy)
        XCTAssertEqual(summary.checkin.stress, 8)
        XCTAssertEqual(summary.checkin.notes, "foggy")
        XCTAssertEqual(summary.factors, ["caffeine", "weed_last_night"])
        XCTAssertEqual(summary.checkin.checkedAt.timeIntervalSince1970, base.timeIntervalSince1970, accuracy: 0.01)
    }

    func testCheckinWithOnlyANoteOrOnlyARatingIsFine() throws {
        try db.saveCheckin(at: base, mood: nil, focus: nil, energy: nil, stress: nil, factors: [], notes: "ok day")
        try db.saveCheckin(at: base, mood: nil, focus: 9, energy: nil, stress: nil, factors: [], notes: "")
        XCTAssertEqual(try db.recentCheckins().count, 2)
    }

    func testEmptyCheckinIsRejected() throws {
        XCTAssertThrowsError(try db.saveCheckin(at: base, mood: nil, focus: nil, energy: nil, stress: nil,
                                                factors: [.caffeine], notes: "  ")) {
            XCTAssertEqual($0 as? DailyLogError, .emptyCheckin)
        }
        XCTAssertThrowsError(try db.saveCheckin(at: base, mood: 0, focus: nil, energy: nil, stress: nil,
                                                factors: [], notes: "")) {
            XCTAssertEqual($0 as? DailyLogError, .ratingOutOfRange)
        }
        XCTAssertTrue(try db.recentCheckins().isEmpty)
    }

    func testDeleteCheckinIsSoftAndCoversFactors() throws {
        let saved = try db.saveCheckin(at: base, mood: 5, focus: nil, energy: nil, stress: nil,
                                       factors: [.alcoholLastNight], notes: "")
        try db.deleteCheckin(id: saved.id)
        XCTAssertTrue(try db.recentCheckins().isEmpty)

        let export = try ExportReader.read(db.exportJSON())
        XCTAssertEqual(export.table("mental_checkins").first?["deleted"] as? Bool, true)
        XCTAssertEqual(export.table("checkin_factors").first?["deleted"] as? Bool, true)
    }

    func testFactorLabels() {
        XCTAssertEqual(MentalFactor.label(for: "weed_last_night"), "Weed last night")
        XCTAssertEqual(MentalFactor.label(for: "cold_shower"), "Cold Shower")  // unknown keys still readable
        XCTAssertEqual(Set(MentalFactor.allCases.map(\.rawValue)).count, MentalFactor.allCases.count)
    }

    // MARK: Food

    func testSaveFoodTrimsTextAndKeepsOptionalCalories() throws {
        try db.saveFood(at: base, meal: .lunch, description: " burrito bowl ", calories: 850)
        try db.saveFood(at: base.addingTimeInterval(60), meal: nil, description: "apple", calories: nil)

        let food = try db.recentFood()
        XCTAssertEqual(food.map(\.description), ["apple", "burrito bowl"])
        XCTAssertEqual(food.last?.meal, .lunch)
        XCTAssertEqual(food.last?.calories, 850)
        XCTAssertNil(food.first?.calories)
        XCTAssertNil(food.first?.meal)
    }

    func testFoodRejectsEmptyTextAndNegativeCalories() throws {
        XCTAssertThrowsError(try db.saveFood(at: base, meal: nil, description: "  ", calories: nil)) {
            XCTAssertEqual($0 as? DailyLogError, .emptyFood)
        }
        XCTAssertThrowsError(try db.saveFood(at: base, meal: nil, description: "chips", calories: -5)) {
            XCTAssertEqual($0 as? DailyLogError, .negativeCalories)
        }
    }

    func testMealGuessFollowsTimeOfDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func at(_ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: hour))!
        }
        XCTAssertEqual(Meal.guess(for: at(8), calendar: calendar), .breakfast)
        XCTAssertEqual(Meal.guess(for: at(12), calendar: calendar), .lunch)
        XCTAssertEqual(Meal.guess(for: at(16), calendar: calendar), .snack)
        XCTAssertEqual(Meal.guess(for: at(19), calendar: calendar), .dinner)
        XCTAssertEqual(Meal.guess(for: at(23), calendar: calendar), .snack)
    }

    // MARK: Study

    func testSaveStudyStoresBlock() throws {
        try db.saveStudy(start: base, end: base.addingTimeInterval(5400), subject: " Algorithms ",
                         productivity: 8, notes: "")
        let session = try XCTUnwrap(db.recentStudy().first)
        XCTAssertEqual(session.subject, "Algorithms")
        XCTAssertEqual(session.productivity, 8)
        XCTAssertEqual(session.duration, 5400, accuracy: 0.01)
        XCTAssertNil(session.notes)
    }

    func testStudyRejectsEndBeforeStart() throws {
        XCTAssertThrowsError(try db.saveStudy(start: base, end: base.addingTimeInterval(-1), subject: "",
                                              productivity: nil, notes: "")) {
            XCTAssertEqual($0 as? DailyLogError, .endBeforeStart)
        }
    }

    // MARK: Timeline

    func testTimelineMixesAllFourNewestFirstAndDeletes() throws {
        try db.saveSleep(bedAt: base, wokeAt: base.addingTimeInterval(8 * 3600), quality: nil, notes: "")  // +8h
        try db.saveFood(at: base.addingTimeInterval(9 * 3600), meal: .breakfast, description: "oats", calories: nil)
        try db.saveStudy(start: base.addingTimeInterval(10 * 3600), end: base.addingTimeInterval(12 * 3600),
                         subject: "", productivity: 6, notes: "")
        try db.saveCheckin(at: base.addingTimeInterval(13 * 3600), mood: 7, focus: nil, energy: nil, stress: nil,
                           factors: [], notes: "")

        let entries = try db.recentDailyEntries()
        XCTAssertEqual(entries.map { String($0.id.split(separator: "-")[0]) }, ["checkin", "study", "food", "sleep"])

        try db.delete(entries[1])
        XCTAssertEqual(try db.recentDailyEntries().count, 3)
        XCTAssertTrue(try db.recentStudy().isEmpty)
        XCTAssertEqual(try db.recentDailyEntries(limit: 2).count, 2)
    }

    func testTimelineRowText() throws {
        let checkin = try db.saveCheckin(at: base, mood: 4, focus: 2, energy: nil, stress: nil,
                                         factors: [.weedLastNight], notes: "foggy")
        let text = DailyEntryText(.checkin(checkin))
        XCTAssertEqual(text.title, "Mind")
        XCTAssertEqual(text.detail, "Mood 4 · Focus 2 · Weed last night")
        XCTAssertEqual(text.note, "foggy")

        let sleep = try db.saveSleep(bedAt: base, wokeAt: base.addingTimeInterval(8 * 3600), quality: 6, notes: "")
        XCTAssertEqual(DailyEntryText(.sleep(sleep)).detail, "8:00:00 · Quality 6/10")

        let food = try db.saveFood(at: base, meal: nil, description: "pizza", calories: nil)
        XCTAssertEqual(DailyEntryText(.food(food)).title, "Food")
        XCTAssertEqual(DailyEntryText(.food(food)).note, "pizza")
    }
}

final class DailyDefaultsTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Vancouver")!
        return c
    }()

    func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testSleepDefaultsWithoutHistoryWake730AfterEightHours() {
        let times = DailyDefaults.sleep(now: date(5, 10), last: nil, calendar: calendar)
        XCTAssertEqual(times.wake, date(5, 7, 30))
        XCTAssertEqual(times.bed, date(4, 23, 30))
    }

    func testSleepDefaultsReuseLastWakeTimeAndLength() throws {
        let db = try AppDatabase.inMemory()
        let last = try db.saveSleep(bedAt: date(3, 0, 15), wokeAt: date(3, 8), quality: nil, notes: "")
        let times = DailyDefaults.sleep(now: date(5, 12), last: last, calendar: calendar)
        XCTAssertEqual(times.wake, date(5, 8))
        XCTAssertEqual(times.bed, date(5, 0, 15))
    }

    func testSleepDefaultsNeverWakeInTheFuture() {
        let now = date(5, 6)
        let times = DailyDefaults.sleep(now: now, last: nil, calendar: calendar)
        XCTAssertEqual(times.wake, now)
        XCTAssertEqual(times.wake.timeIntervalSince(times.bed), 8 * 3600, accuracy: 0.01)
    }

    func testStudyDefaultIsTheLastHour() {
        let now = date(5, 15)
        let times = DailyDefaults.study(now: now)
        XCTAssertEqual(times.end, now)
        XCTAssertEqual(times.start, date(5, 14))
    }
}
