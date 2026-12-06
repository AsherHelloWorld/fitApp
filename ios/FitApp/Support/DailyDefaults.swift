import Foundation

/// Pre-filled times for the sleep and study forms. Kept out of the views so it can be tested.
enum DailyDefaults {
    /// Last night's sleep: wake at the usual time today (or now, if that's still ahead),
    /// in bed for as long as last time. Without history: 7:30 wake, 8 hours.
    static func sleep(now: Date, last: SleepLog?, calendar: Calendar = .current) -> (bed: Date, wake: Date) {
        let length = last.map { min(max($0.duration, 3600), 16 * 3600) } ?? 8 * 3600
        let wakeParts = last.map { calendar.dateComponents([.hour, .minute], from: $0.wokeAt) }
            ?? DateComponents(hour: 7, minute: 30)
        var wake = calendar.date(bySettingHour: wakeParts.hour ?? 7, minute: wakeParts.minute ?? 30,
                                 second: 0, of: now) ?? now
        if wake > now { wake = now }
        return (wake.addingTimeInterval(-length), wake)
    }

    /// A study block that just ended: the last hour.
    static func study(now: Date) -> (start: Date, end: Date) {
        (now.addingTimeInterval(-3600), now)
    }
}
