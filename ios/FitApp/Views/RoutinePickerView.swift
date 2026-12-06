import SwiftUI

/// Step 1 of a lifting session: choose a routine (or an empty workout).
struct RoutinePickerView: View {
    let db: AppDatabase
    let onStart: (WorkoutSession) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var routines: [RoutineDetail] = []
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Routines") {
                    if routines.isEmpty {
                        Text("No routines yet.").foregroundStyle(.secondary)
                    }
                    ForEach(routines) { detail in
                        NavigationLink(value: detail) {
                            RoutineRow(detail: detail)
                        }
                    }
                }
                Section {
                    Button(action: startEmpty) {
                        Label("Empty workout", systemImage: "plus.square.dashed")
                    }
                } footer: {
                    Text("Add exercises as you go.")
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Start lifting")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: RoutineDetail.self) { detail in
                WorkoutSetupView(db: db, detail: detail) { session in
                    onStart(session)
                    dismiss()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { load() }
        }
    }

    private func load() {
        do {
            routines = try db.routineDetails()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startEmpty() {
        do {
            let session = try db.startLiftSession(routineId: nil, plan: [])
            onStart(session)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct RoutineRow: View {
    let detail: RoutineDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(detail.routine.name).font(.headline)
            Text("\(detail.items.count) exercises · \(detail.items.reduce(0) { $0 + $1.routineExercise.targetSets }) sets")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(detail.items.map(\.exercise.name).joined(separator: ", "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }
}

/// Step 2: adjust the routine for today (skip exercises, change set counts and target reps).
struct WorkoutSetupView: View {
    let db: AppDatabase
    let detail: RoutineDetail
    let onStart: (WorkoutSession) -> Void

    private struct SetupItem: Identifiable {
        let id: String
        let exercise: Exercise
        var include: Bool
        var sets: Int
        var reps: Int   // 0 = no target
    }

    @State private var items: [SetupItem] = []
    @State private var errorMessage: String?

    private var includedCount: Int { items.filter(\.include).count }

    var body: some View {
        Form {
            ForEach($items) { $item in
                Section {
                    Toggle(isOn: $item.include) {
                        HStack {
                            Text(item.exercise.name).font(.headline)
                            if item.exercise.kneeLoad == .high {
                                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                            }
                        }
                    }
                    if item.include {
                        Stepper("\(item.sets) \(item.sets == 1 ? "set" : "sets")", value: $item.sets, in: 1...20)
                        Stepper(item.reps == 0 ? "No rep target" : "Target \(item.reps) reps", value: $item.reps, in: 0...50)
                    }
                }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
        }
        .navigationTitle(detail.routine.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: start) {
                Text("Start workout · \(includedCount) exercises")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(includedCount == 0)
            .padding()
            .background(.bar)
        }
        .onAppear {
            if items.isEmpty {
                items = detail.items.map {
                    SetupItem(id: $0.id, exercise: $0.exercise, include: true,
                              sets: $0.routineExercise.targetSets, reps: $0.routineExercise.targetReps ?? 0)
                }
            }
        }
    }

    private func start() {
        let plan = items.filter(\.include).map {
            AppDatabase.PlanItem(exerciseId: $0.exercise.id, plannedSets: $0.sets, targetReps: $0.reps == 0 ? nil : $0.reps)
        }
        do {
            let session = try db.startLiftSession(routineId: detail.routine.id, plan: plan)
            onStart(session)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
