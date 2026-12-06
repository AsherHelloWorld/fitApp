import Foundation

/// Wording shown under a 1–10 picker. Kept out of the views so it can be tested.
struct RatingScale: Equatable {
    let title: String
    let lowLabel: String
    let highLabel: String

    /// 1 = pain free, 10 = bad (schema 004 flipped the scale).
    static let kneePain = RatingScale(title: "Knee pain", lowLabel: "pain free", highLabel: "bad")
}
