import SwiftUI

struct FinishLiftView: View {
    let db: AppDatabase
    let sessionId: String
    let summaryText: String
    let onFinished: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var knee: Int?
    @State private var notes = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(summaryText)
                }
                Section {
                    RatingPicker(title: "Knee pain", lowLabel: "pain-free", highLabel: "extreme pain", value: $knee)
                }
                Section("Notes") {
                    TextField("Optional", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Finish workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(knee == nil)
                }
            }
        }
    }

    private func save() {
        guard let knee else { return }
        do {
            try db.finishLiftSession(id: sessionId, kneeScore: knee, notes: notes)
            onFinished()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
