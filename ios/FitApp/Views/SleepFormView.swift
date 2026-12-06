import SwiftUI

/// Manual sleep entry, until Whoop data replaces it.
struct SleepFormView: View {
    let db: AppDatabase

    @Environment(\.dismiss) private var dismiss
    @State private var bedAt = Date().addingTimeInterval(-8 * 3600)
    @State private var wokeAt = Date()
    @State private var quality: Int?
    @State private var notes = ""
    @State private var prefilled = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("When") {
                    DatePicker("Went to bed", selection: $bedAt)
                    DatePicker("Woke up", selection: $wokeAt)
                    if wokeAt > bedAt {
                        LabeledContent("Time in bed", value: Format.duration(wokeAt.timeIntervalSince(bedAt)))
                    }
                }
                Section {
                    RatingPicker(scale: .sleepQuality, value: $quality)
                }
                Section("Notes") {
                    TextField("Woke up at night, dreams, late screen time…", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Sleep")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(wokeAt <= bedAt)
                }
            }
            .task { prefill() }
        }
    }

    private func prefill() {
        guard !prefilled else { return }
        prefilled = true
        let times = DailyDefaults.sleep(now: Date(), last: try? db.lastSleep())
        bedAt = times.bed
        wokeAt = times.wake
    }

    private func save() {
        do {
            try db.saveSleep(bedAt: bedAt, wokeAt: wokeAt, quality: quality, notes: notes)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
