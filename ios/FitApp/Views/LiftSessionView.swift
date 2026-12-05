import SwiftUI

/// Live lifting log. Each set is saved the moment it is logged.
struct LiftSessionView: View {
    let db: AppDatabase
    let session: WorkoutSession

    @Environment(\.dismiss) private var dismiss
    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue

    @State private var sets: [LiftSet] = []
    @State private var exercisesById: [String: Exercise] = [:]
    @State private var pendingExerciseIDs: [String] = []   // added but no sets logged yet
    @State private var showPicker = false
    @State private var showFinish = false
    @State private var finished = false
    @State private var confirmDiscard = false
    @State private var errorMessage: String?

    private var unit: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }

    /// Exercises in the order they were first used, then any just added.
    private var exerciseOrder: [String] {
        var seen = Set<String>()
        var order: [String] = []
        for id in sets.map(\.exerciseId) + pendingExerciseIDs where !seen.contains(id) {
            seen.insert(id)
            order.append(id)
        }
        return order
    }

    private var summaryText: String {
        let exercises = Set(sets.map(\.exerciseId)).count
        let volumeKg = sets.reduce(0.0) { $0 + Double($1.reps) * $1.weightKg }
        return "\(exercises) exercises · \(sets.count) sets · \(unit.display(volumeKg)) \(unit.label) total volume"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("Started \(session.startedAt.formatted(date: .omitted, time: .shortened))")
                        Spacer()
                        Text(session.startedAt, style: .timer)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Picker("Weight unit", selection: $weightUnitRaw) {
                        ForEach(WeightUnit.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }

                ForEach(exerciseOrder, id: \.self) { exerciseId in
                    if let exercise = exercisesById[exerciseId] {
                        ExerciseSection(
                            db: db,
                            sessionId: session.id,
                            exercise: exercise,
                            sets: sets.filter { $0.exerciseId == exerciseId },
                            unit: unit,
                            onChange: reload,
                            onError: { errorMessage = $0 })
                    }
                }

                Section {
                    Button {
                        showPicker = true
                    } label: {
                        Label("Add exercise", systemImage: "plus.circle.fill").font(.headline)
                    }
                }
            }
            .navigationTitle("Lifting")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu {
                        Button("Close, continue later") { dismiss() }
                        Button("Discard workout", role: .destructive) { confirmDiscard = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish") { showFinish = true }
                        .disabled(sets.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { hideKeyboard() }
                }
            }
            .sheet(isPresented: $showPicker) {
                ExercisePickerView(db: db) { exercise in
                    if !pendingExerciseIDs.contains(exercise.id) {
                        pendingExerciseIDs.append(exercise.id)
                    }
                    reload()
                }
            }
            .sheet(isPresented: $showFinish, onDismiss: { if finished { dismiss() } }) {
                FinishLiftView(db: db, sessionId: session.id, summaryText: summaryText) {
                    finished = true
                }
            }
            .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive, action: discard)
            } message: {
                Text("Its sets are removed from your log.")
            }
            .alert("Something went wrong",
                   isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .task { reload() }
        }
    }

    private func reload() {
        do {
            sets = try db.sets(sessionId: session.id)
            exercisesById = Dictionary(try db.exercises().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func discard() {
        do {
            try db.deleteSession(id: session.id)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// One exercise: its logged sets plus a row to log the next one.
private struct ExerciseSection: View {
    let db: AppDatabase
    let sessionId: String
    let exercise: Exercise
    let sets: [LiftSet]
    let unit: WeightUnit
    let onChange: () -> Void
    let onError: (String) -> Void

    @State private var reps = 8
    @State private var weight = 0.0          // in the display unit
    @State private var previous: [LiftSet] = []
    @State private var prefilled = false

    private var previousHint: String? {
        guard !previous.isEmpty else { return nil }
        let list = previous.map { "\($0.reps)×\(unit.display($0.weightKg))" }.joined(separator: ", ")
        return "Last time: \(list) \(unit.label)"
    }

    var body: some View {
        Section {
            ForEach(sets) { set in
                HStack {
                    Text("Set \(set.setNumber)").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(set.reps) × \(unit.display(set.weightKg)) \(unit.label)")
                        .monospacedDigit()
                }
            }
            .onDelete(perform: deleteSets)

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reps").font(.caption).foregroundStyle(.secondary)
                    Stepper("\(reps)", value: $reps, in: 0...100)
                        .font(.title3.monospacedDigit())
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Weight (\(unit.label))").font(.caption).foregroundStyle(.secondary)
                    TextField("0", value: $weight, format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3.monospacedDigit())
                }
                .frame(maxWidth: 120)
            }

            Button(action: logSet) {
                Label("Log set \(sets.count + 1)", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)

            if let previousHint {
                Text(previousHint).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text(exercise.name)
                Spacer()
                if exercise.kneeLoad == .high {
                    Label("Knee load", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .task { prefill() }
        .onChange(of: unit) { oldUnit, newUnit in
            weight = (newUnit.fromKg(oldUnit.toKg(weight)) * 2).rounded() / 2
        }
    }

    private func prefill() {
        guard !prefilled else { return }
        prefilled = true
        previous = (try? db.previousSets(exerciseId: exercise.id, excludingSession: sessionId)) ?? []
        if let last = sets.last ?? previous.first {
            reps = last.reps
            weight = (unit.fromKg(last.weightKg) * 2).rounded() / 2
        }
    }

    private func logSet() {
        hideKeyboard()
        do {
            let next = (sets.map(\.setNumber).max() ?? 0) + 1
            try db.addSet(sessionId: sessionId, exerciseId: exercise.id, setNumber: next,
                          reps: reps, weightKg: unit.toKg(weight))
            onChange()
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func deleteSets(at offsets: IndexSet) {
        do {
            for index in offsets {
                try db.deleteSet(id: sets[index].id)
            }
            onChange()
        } catch {
            onError(error.localizedDescription)
        }
    }
}
