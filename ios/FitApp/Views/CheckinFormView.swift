import SwiftUI

/// Anytime mental check-in: optional ratings, quick tags and a free-text note.
struct CheckinFormView: View {
    let db: AppDatabase

    @Environment(\.dismiss) private var dismiss
    @State private var checkedAt = Date()
    @State private var mood: Int?
    @State private var focus: Int?
    @State private var energy: Int?
    @State private var stress: Int?
    @State private var factors: Set<MentalFactor> = []
    @State private var notes = ""
    @State private var errorMessage: String?

    private var hasInput: Bool {
        [mood, focus, energy, stress].contains { $0 != nil }
            || !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Time", selection: $checkedAt)
                }
                Section { RatingPicker(scale: .mood, value: $mood) }
                Section { RatingPicker(scale: .focus, value: $focus) }
                Section { RatingPicker(scale: .energy, value: $energy) }
                Section { RatingPicker(scale: .stress, value: $stress) }
                Section("Factors") {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(MentalFactor.allCases) { factor in
                            let on = factors.contains(factor)
                            Button {
                                if on { factors.remove(factor) } else { factors.insert(factor) }
                            } label: {
                                Text(factor.label)
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(on ? Color.accentColor : Color.secondary.opacity(0.15),
                                                in: RoundedRectangle(cornerRadius: 10))
                                    .foregroundStyle(on ? Color.white : Color.primary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Notes") {
                    TextField("How your head feels, what might explain it…", text: $notes, axis: .vertical)
                        .lineLimit(3...8)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Mind check-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!hasInput)
                }
            }
            .interactiveDismissDisabled(hasInput)
        }
    }

    private func save() {
        do {
            try db.saveCheckin(at: checkedAt, mood: mood, focus: focus, energy: energy, stress: stress,
                               factors: factors, notes: notes)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
