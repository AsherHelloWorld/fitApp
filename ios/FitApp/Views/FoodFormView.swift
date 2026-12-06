import SwiftUI

/// Jot down what you ate. Calories are optional.
struct FoodFormView: View {
    let db: AppDatabase

    @Environment(\.dismiss) private var dismiss
    @State private var eatenAt = Date()
    @State private var meal: Meal? = Meal.guess(for: Date())
    @State private var description = ""
    @State private var calories: Int?
    @State private var errorMessage: String?

    private var hasText: Bool { !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Time", selection: $eatenAt)
                    Picker("Meal", selection: $meal) {
                        Text("None").tag(Meal?.none)
                        ForEach(Meal.allCases) { Text($0.label).tag(Meal?.some($0)) }
                    }
                }
                Section("What you ate") {
                    TextField("e.g. 2 eggs, toast, coffee with milk", text: $description, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section("Calories (optional)") {
                    TextField("kcal", value: $calories, format: .number)
                        .keyboardType(.numberPad)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!hasText)
                }
            }
            .interactiveDismissDisabled(hasText)
        }
    }

    private func save() {
        do {
            try db.saveFood(at: eatenAt, meal: meal, description: description, calories: calories)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
