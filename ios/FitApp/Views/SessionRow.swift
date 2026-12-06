import SwiftUI

struct SessionRow: View {
    let summary: SessionSummary
    @AppStorage("speedUnit") private var unitRaw = SpeedUnit.kmh.rawValue
    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue

    private var unit: SpeedUnit { SpeedUnit(rawValue: unitRaw) ?? .kmh }
    private var weightUnit: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Text(summary.session.startedAt, format: .dateTime.weekday(.abbreviated).month().day().hour().minute())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let text = note, !text.isEmpty {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch summary.session.type {
        case .climb: return "figure.climbing"
        case .run: return "figure.run"
        case .lift: return "dumbbell"
        case .other: return "figure.mixed.cardio"
        }
    }

    private var title: String {
        switch summary.session.type {
        case .climb: return "Climbing"
        case .run: return "Treadmill run"
        case .lift: return summary.routineName ?? "Lifting"
        case .other: return "Session"
        }
    }

    private var detail: String {
        var parts: [String] = []
        switch summary.session.type {
        case .climb:
            if let climb = summary.climb { parts.append("Felt \(climb.rating)/10") }
            if let end = summary.session.endedAt {
                parts.append(Format.duration(end.timeIntervalSince(summary.session.startedAt)))
            }
        case .run:
            if let block = summary.intervals.first {
                let s = block.summary
                parts.append(Format.duration(s.totalSeconds))
                parts.append("\(Format.percent(s.runShare)) running")
                parts.append(String(format: "%.2f %@", unit.fromKmh(s.distanceKm), unit.distanceLabel))
            }
        case .lift:
            if summary.session.endedAt == nil { parts.append("In progress") }
            let volumeKg = summary.sets.reduce(0.0) { $0 + Double($1.reps) * $1.weightKg }
            parts.append("\(summary.exerciseCount) exercises")
            parts.append("\(summary.sets.count) sets")
            parts.append("\(weightUnit.display(volumeKg)) \(weightUnit.label)")
        case .other:
            break
        }
        if let knee = summary.knee { parts.append("Knee pain \(knee.pain)/10") }
        return parts.joined(separator: " · ")
    }

    private var note: String? {
        summary.session.type == .climb ? summary.climb?.comments : summary.session.notes
    }
}
