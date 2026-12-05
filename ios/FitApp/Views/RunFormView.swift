import SwiftUI
import UIKit

/// Treadmill walk/run loops, entered after the session. Pre-filled from the last run.
struct RunFormView: View {
    let db: AppDatabase

    @Environment(\.dismiss) private var dismiss
    @AppStorage("speedUnit") private var unitRaw = SpeedUnit.kmh.rawValue

    // Speeds are held in the display unit and converted to km/h on save.
    @State private var walkMinutes = 4.0
    @State private var walkSpeed = 5.5
    @State private var runMinutes = 1.0
    @State private var runSpeed = 9.5
    @State private var loops = 6
    @State private var finishedAt = Date()
    @State private var knee: Int?
    @State private var notes = ""
    @State private var prefilled = false
    @State private var errorMessage: String?

    private var unit: SpeedUnit { SpeedUnit(rawValue: unitRaw) ?? .kmh }

    private var summary: RunSummary {
        RunSummary(walkSeconds: walkMinutes * 60, walkKmh: unit.toKmh(walkSpeed),
                   runSeconds: runMinutes * 60, runKmh: unit.toKmh(runSpeed), loops: loops)
    }

    private var canSave: Bool {
        knee != nil && loops >= 1 && (walkMinutes + runMinutes) > 0 && walkSpeed >= 0 && runSpeed >= 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Speed unit", selection: $unitRaw) {
                        ForEach(SpeedUnit.allCases) { Text($0.speedLabel).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Walk, each loop") {
                    Stepper("\(Format.minutes(walkMinutes)) min", value: $walkMinutes, in: 0...60, step: 0.5)
                    speedField("Speed", value: $walkSpeed)
                }

                Section("Run, each loop") {
                    Stepper("\(Format.minutes(runMinutes)) min", value: $runMinutes, in: 0...60, step: 0.5)
                    speedField("Speed", value: $runSpeed)
                }

                Section("Loops") {
                    Stepper("\(loops) \(loops == 1 ? "loop" : "loops")", value: $loops, in: 1...60)
                }

                Section("Session") {
                    LabeledContent("Total time", value: Format.duration(summary.totalSeconds))
                    LabeledContent("Time running", value: "\(Format.duration(summary.runningSeconds)) (\(Format.percent(summary.runShare)))")
                    LabeledContent("Distance",
                                   value: String(format: "%.2f %@", unit.fromKmh(summary.distanceKm), unit.distanceLabel))
                    LabeledContent("Walk pace", value: Format.pace(speed: walkSpeed, unit: unit))
                    LabeledContent("Run pace", value: Format.pace(speed: runSpeed, unit: unit))
                    DatePicker("Finished", selection: $finishedAt)
                }

                Section {
                    RatingPicker(title: "Knee", lowLabel: "bad", highLabel: "pain-free", value: $knee)
                }

                Section("Notes") {
                    TextField("Optional", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Treadmill run")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { hideKeyboard() }
                }
            }
            .onChange(of: unitRaw) { oldValue, newValue in
                convertSpeeds(from: SpeedUnit(rawValue: oldValue) ?? .kmh, to: SpeedUnit(rawValue: newValue) ?? .kmh)
            }
            .task { prefillFromLastRun() }
            .interactiveDismissDisabled(knee != nil || !notes.isEmpty)
        }
    }

    private func speedField(_ label: String, value: Binding<Double>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, value: value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 90)
            Text(unit.speedLabel).foregroundStyle(.secondary)
        }
    }

    private func prefillFromLastRun() {
        guard !prefilled else { return }
        prefilled = true
        guard let last = try? db.lastRunInterval() else { return }
        walkMinutes = Double(last.walkSeconds) / 60
        runMinutes = Double(last.runSeconds) / 60
        walkSpeed = rounded(unit.fromKmh(last.walkSpeedKmh))
        runSpeed = rounded(unit.fromKmh(last.runSpeedKmh))
        loops = last.loops
    }

    private func convertSpeeds(from old: SpeedUnit, to new: SpeedUnit) {
        guard old != new else { return }
        walkSpeed = rounded(new.fromKmh(old.toKmh(walkSpeed)))
        runSpeed = rounded(new.fromKmh(old.toKmh(runSpeed)))
    }

    private func rounded(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private func save() {
        guard let knee else { return }
        do {
            try db.saveRun(
                finishedAt: finishedAt,
                walkSeconds: Int((walkMinutes * 60).rounded()),
                walkSpeedKmh: unit.toKmh(walkSpeed),
                runSeconds: Int((runMinutes * 60).rounded()),
                runSpeedKmh: unit.toKmh(runSpeed),
                loops: loops,
                kneeScore: knee,
                notes: notes)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
