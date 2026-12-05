import Foundation

enum SpeedUnit: String, CaseIterable, Identifiable {
    case kmh
    case mph

    var id: String { rawValue }

    var speedLabel: String { self == .kmh ? "km/h" : "mph" }
    var distanceLabel: String { self == .kmh ? "km" : "mi" }

    private static let kmPerMile = 1.609344

    func toKmh(_ value: Double) -> Double { self == .kmh ? value : value * Self.kmPerMile }
    func fromKmh(_ kmh: Double) -> Double { self == .kmh ? kmh : kmh / Self.kmPerMile }
}

/// Derived numbers for one block of treadmill walk/run loops.
struct RunSummary {
    let walkSeconds: Double
    let walkKmh: Double
    let runSeconds: Double
    let runKmh: Double
    let loops: Int

    var totalSeconds: Double { Double(loops) * (walkSeconds + runSeconds) }
    var runningSeconds: Double { Double(loops) * runSeconds }

    /// Share of time spent running, 0...1. Higher is better.
    var runShare: Double {
        let loop = walkSeconds + runSeconds
        return loop > 0 ? runSeconds / loop : 0
    }

    var distanceKm: Double {
        Double(loops) * (walkSeconds / 3600 * walkKmh + runSeconds / 3600 * runKmh)
    }
}

enum Format {
    /// 1800 -> "30:00", 4500 -> "1:15:00"
    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Speed in the display unit -> pace per display distance unit, e.g. "6:19 /km".
    static func pace(speed: Double, unit: SpeedUnit) -> String {
        guard speed > 0 else { return "–" }
        return "\(duration(3600 / speed)) /\(unit.distanceLabel)"
    }

    static func minutes(_ value: Double) -> String {
        value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }

    static func percent(_ share: Double) -> String {
        String(format: "%.0f%%", share * 100)
    }
}

enum WeightUnit: String, CaseIterable, Identifiable {
    case kg
    case lb

    var id: String { rawValue }
    var label: String { rawValue }

    private static let lbPerKg = 2.2046226218

    func toKg(_ value: Double) -> Double { self == .kg ? value : value / Self.lbPerKg }
    func fromKg(_ kg: Double) -> Double { self == .kg ? kg : kg * Self.lbPerKg }

    /// Display value rounded to the nearest 0.5 so 60 kg doesn't show as 132.27 lb.
    func display(_ kg: Double) -> String {
        let value = (fromKg(kg) * 2).rounded() / 2
        return value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }
}
