import SwiftUI

struct ClimbFormView: View {
    let db: AppDatabase

    @Environment(\.dismiss) private var dismiss
    @State private var start = Date().addingTimeInterval(-90 * 60)
    @State private var end = Date()
    @State private var rating: Int?
    @State private var knee: Int?
    @State private var comments = ""
    @State private var errorMessage: String?

    private var hasInput: Bool { rating != nil || knee != nil || !comments.isEmpty }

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
                Section {
                    RatingPicker(title: "How strong did you feel?",
                                 lowLabel: "tired, sore, weak",
                                 highLabel: "strongest ever",
                                 value: $rating)
                }
                Section {
                    RatingPicker(title: "Knee pain", lowLabel: "pain-free", highLabel: "extreme pain", value: $knee)
                }
                Section("Comments") {
                    TextField("Fingers, skin, wall angle, what you worked on…", text: $comments, axis: .vertical)
                        .lineLimit(3...8)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Climbing session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(rating == nil || knee == nil)
                }
            }
            .interactiveDismissDisabled(hasInput)
        }
    }

    private func save() {
        guard let rating, let knee else { return }
        do {
            try db.saveClimb(start: start, end: end, rating: rating, kneeScore: knee, comments: comments)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
