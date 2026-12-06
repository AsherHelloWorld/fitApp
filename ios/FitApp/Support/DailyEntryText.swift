import Foundation

/// What a timeline row says about a daily entry. Kept out of the view so it can be tested.
struct DailyEntryText: Equatable {
    var icon: String
    var title: String
    var detail: String
    var note: String?

    init(_ entry: DailyEntry) {
        var parts: [String] = []
        switch entry {
        case .sleep(let log):
            icon = "bed.double"
            title = "Sleep"
            parts.append(Format.duration(log.duration))
            if let q = log.quality { parts.append("Quality \(q)/10") }
            note = log.notes
        case .checkin(let summary):
            let c = summary.checkin
            icon = "brain.head.profile"
            title = "Mind"
            if let v = c.mood { parts.append("Mood \(v)") }
            if let v = c.focus { parts.append("Focus \(v)") }
            if let v = c.energy { parts.append("Energy \(v)") }
            if let v = c.stress { parts.append("Stress \(v)") }
            parts += summary.factors.map(MentalFactor.label(for:))
            note = c.notes
        case .food(let log):
            icon = "fork.knife"
            title = log.meal?.label ?? "Food"
            if let kcal = log.calories { parts.append("\(kcal) kcal") }
            note = log.description
        case .study(let session):
            icon = "book"
            title = session.subject ?? "Study"
            parts.append(Format.duration(session.duration))
            if let p = session.productivity { parts.append("Productivity \(p)/10") }
            note = session.notes
        }
        detail = parts.joined(separator: " · ")
    }
}
