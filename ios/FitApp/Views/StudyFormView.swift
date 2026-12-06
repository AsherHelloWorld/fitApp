import SwiftUI

/// A study block: when, what, and how productive it felt.
struct StudyFormView: View {
    let db: AppDatabase

    @Environment(\.dismiss) private var dismiss
    @State private var start = DailyDefaults.study(now: Date()).start
    @State private var end = DailyDefaults.study(now: Date()).end
    @State private var subject = ""
    @State private var productivity: Int?
    @State private var notes = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("When") {
                    DatePicker("Start", selection: $start)
                    DatePicker("End", selection: $end)
                    if end > start {
                        LabeledContent("Duration", value: Format.duration(end.timeIntervalSince(start)))
                    }
                }
                Section("Subject") {
                    TextField("Course, topic or project", text: $subject)
                }
                Section {
                    RatingPicker(scale: .productivity, value: $productivity)
                }
                Section("Notes") {
                    TextField("Distractions, flow, what you got through…", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Study session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(end <= start)
                }
            }
        }
    }

    private func save() {
        do {
            try db.saveStudy(start: start, end: end, subject: subject, productivity: productivity, notes: notes)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
