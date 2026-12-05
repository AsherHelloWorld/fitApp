import SwiftUI

struct ExercisePickerView: View {
    let db: AppDatabase
    let onPick: (Exercise) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var all: [Exercise] = []
    @State private var recentIDs: [String] = []
    @State private var query = ""
    @State private var newKneeLoad: KneeLoad = .unknown
    @State private var errorMessage: String?

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var filtered: [Exercise] {
        trimmedQuery.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(trimmedQuery) }
    }

    private var recent: [Exercise] {
        recentIDs.compactMap { id in all.first { $0.id == id } }
    }

    private var hasExactMatch: Bool {
        all.contains { $0.name.caseInsensitiveCompare(trimmedQuery) == .orderedSame }
    }

    var body: some View {
        NavigationStack {
            List {
                if trimmedQuery.isEmpty && !recent.isEmpty {
                    Section("Recent") {
                        ForEach(recent) { row($0) }
                    }
                }
                Section(trimmedQuery.isEmpty ? "All exercises" : "Matches") {
                    ForEach(filtered) { row($0) }
                }
                if !trimmedQuery.isEmpty && !hasExactMatch {
                    Section("New exercise") {
                        Text(trimmedQuery).font(.headline)
                        Picker("Knee load", selection: $newKneeLoad) {
                            ForEach(KneeLoad.allCases) { Text($0.label).tag($0) }
                        }
                        Button("Add and use \"\(trimmedQuery)\"", action: create)
                    }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search or add an exercise")
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { load() }
        }
    }

    private func row(_ exercise: Exercise) -> some View {
        Button {
            onPick(exercise)
            dismiss()
        } label: {
            HStack {
                Text(exercise.name).foregroundStyle(.primary)
                Spacer()
                if exercise.kneeLoad == .high {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }
    }

    private func load() {
        do {
            all = try db.exercises()
            recentIDs = try db.recentExerciseIDs()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func create() {
        do {
            let exercise = try db.addExercise(name: trimmedQuery, kneeLoad: newKneeLoad)
            onPick(exercise)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
