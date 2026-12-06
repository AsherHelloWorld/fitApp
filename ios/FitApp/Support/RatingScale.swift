import Foundation

/// Wording shown under a 1–10 picker. Kept out of the views so it can be tested.
struct RatingScale: Equatable {
    let title: String
    let lowLabel: String
    let highLabel: String

    /// 1 = pain free, 10 = bad (schema 004 flipped the scale).
    static let kneePain = RatingScale(title: "Knee pain", lowLabel: "pain free", highLabel: "bad")

    // Mental check-in. Stress, like knee pain, is high = bad; the others are high = good.
    static let mood = RatingScale(title: "Mood", lowLabel: "low", highLabel: "great")
    static let focus = RatingScale(title: "Focus", lowLabel: "brain fog", highLabel: "sharp")
    static let energy = RatingScale(title: "Energy", lowLabel: "drained", highLabel: "energized")
    static let stress = RatingScale(title: "Stress", lowLabel: "calm", highLabel: "very stressed")

    static let sleepQuality = RatingScale(title: "Sleep quality", lowLabel: "terrible", highLabel: "great")
    static let productivity = RatingScale(title: "Productivity", lowLabel: "got nothing done", highLabel: "locked in")
}
