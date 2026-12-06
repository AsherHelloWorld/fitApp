import SwiftUI

/// Live lifting log. Each exercise is a card with one row per planned set:
/// Set · Previous · Target · weight · reps · check. Checking a row saves that set immediately.
struct LiftSessionView: View {
    let db: AppDatabase
    let session: WorkoutSession

    @Environment(\.dismiss) private var dismiss
    @AppStorage("weightUnit") private var weightUnitRaw = WeightUnit.kg.rawValue

    @State private var exercises: [PlannedExercise] = []
    @State private var title = "Workout"
    @State private var showPicker = false
    @State private var showFinish = false
    @State private var finished = false
    @State private var confirmDiscard = false
    @State private var errorMessage: String?

    private var unit: WeightUnit { WeightUnit(rawValue: weightUnitRaw) ?? .kg }
    private var loggedSets: [LiftSet] { exercises.flatMap(\.sets) }

    private var plannedSetCount: Int {
        exercises.reduce(0) { $0 + max($1.plan.plannedSets, $1.sets.map(\.setNumber).max() ?? 0) }
    }

    private var summaryText: String {
        let volumeKg = loggedSets.reduce(0.0) { $0 + Double($1.reps) * $1.weightKg }
        let done = Set(loggedSets.map(\.exerciseId)).count
        return "\(done) exercises · \(loggedSets.count) sets · \(unit.display(volumeKg)) \(unit.label) total volume"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.title2.bold())
                        Text("\(exercises.count) exercises · \(plannedSetCount) sets · \(loggedSets.count) done")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    ForEach(Array(exercises.enumerated()), id: \.element.id) { index, item in
                        ExerciseCard(
                            db: db,
                            sessionId: session.id,
                            number: index + 1,
                            item: item,
                            unit: unit,
                            onChange: reload,
                            onError: { errorMessage = $0 })
                    }

                    Button {
                        showPicker = true
                    } label: {
                        Label("Add exercise", systemImage: "plus.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Weight unit", selection: $weightUnitRaw) {
                            ForEach(WeightUnit.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                        Button("Close, continue later") { dismiss() }
                        Button("Discard workout", role: .destructive) { confirmDiscard = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                ToolbarItem(placement: .principal) {
                    Text(session.startedAt, style: .timer)
                        .font(.headline.monospacedDigit())
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Finish") { showFinish = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(loggedSets.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { hideKeyboard() }
                }
            }
            .sheet(isPresented: $showPicker) {
                ExercisePickerView(db: db) { exercise in
                    do {
                        try db.addExerciseToSession(sessionId: session.id, exerciseId: exercise.id)
                    } catch {
                        errorMessage = error.localizedDescription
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
            .task {
                if let routineId = session.routineId, let name = try? db.routineName(id: routineId) {
                    title = name
                }
                reload()
            }
        }
    }

    private func reload() {
        do {
            exercises = try db.plannedExercises(sessionId: session.id)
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

/// One exercise card: header, the set table, and add/remove set buttons.
private struct ExerciseCard: View {
    let db: AppDatabase
    let sessionId: String
    let number: Int
    let item: PlannedExercise
    let unit: WeightUnit
    let onChange: () -> Void
    let onError: (String) -> Void

    @State private var weightInputs: [Int: String] = [:]
    @State private var repsInputs: [Int: String] = [:]
    @State private var previous: [Int: LiftSet] = [:]
    @State private var loadedPrevious = false
    @State private var confirmRemove = false

    private var rowCount: Int {
        max(item.plan.plannedSets, item.sets.map(\.setNumber).max() ?? 0)
    }

    private var canRemoveLastSet: Bool {
        rowCount > 0 && logged(rowCount) == nil && item.plan.plannedSets >= rowCount
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("\(number)").font(.headline).foregroundStyle(.secondary)
                Text(item.exercise.name).font(.headline).foregroundStyle(Color.accentColor)
                if item.exercise.kneeLoad == .high {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Spacer()
                Menu {
                    Button("Remove exercise", role: .destructive) { confirmRemove = true }
                } label: {
                    Image(systemName: "ellipsis").padding(8)
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 8) {
                GridRow {
                    Text("Set")
                    Text("Previous")
                    Text("Target")
                    Text(unit.label)
                    Text("Reps")
                    Color.clear.frame(width: 28, height: 1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                ForEach(Array(stride(from: 1, through: rowCount, by: 1)), id: \.self) { setNumber in
                    GridRow {
                        Text("\(setNumber)").monospacedDigit()
                        Text(previousText(setNumber))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(item.plan.targetReps.map { "\($0)" } ?? "-")
                            .foregroundStyle(.secondary)
                        weightCell(setNumber)
                        repsCell(setNumber)
                        checkButton(setNumber)
                    }
                }
            }

            HStack {
                Button(action: addSet) {
                    Label("Add set", systemImage: "plus.circle")
                }
                Spacer()
                if canRemoveLastSet {
                    Button(role: .destructive, action: removeLastSet) {
                        Label("Remove set", systemImage: "minus.circle")
                    }
                }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
        .task { loadPrevious() }
        .confirmationDialog("Remove \(item.exercise.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive, action: removeExercise)
        } message: {
            Text("Any sets logged for it in this workout are removed too.")
        }
    }

    // MARK: Cells

    @ViewBuilder
    private func weightCell(_ setNumber: Int) -> some View {
        if let done = logged(setNumber) {
            Text(unit.display(done.weightKg))
                .monospacedDigit()
                .frame(width: 58, alignment: .leading)
        } else {
            TextField(weightPlaceholder(setNumber), text: weightBinding(setNumber))
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(width: 58)
        }
    }

    @ViewBuilder
    private func repsCell(_ setNumber: Int) -> some View {
        if let done = logged(setNumber) {
            Text("\(done.reps)")
                .monospacedDigit()
                .frame(width: 46, alignment: .leading)
        } else {
            TextField(repsPlaceholder(setNumber), text: repsBinding(setNumber))
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(width: 46)
        }
    }

    private func checkButton(_ setNumber: Int) -> some View {
        let done = logged(setNumber) != nil
        return Button {
            toggle(setNumber)
        } label: {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(done ? Color.green : Color.secondary)
                .frame(width: 28)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(done ? "Set \(setNumber) done" : "Log set \(setNumber)")
    }

    // MARK: Values

    private func logged(_ setNumber: Int) -> LiftSet? {
        item.sets.first { $0.setNumber == setNumber }
    }

    /// "40kg×10", or "-" when nothing was logged for this set last time.
    private func previousText(_ setNumber: Int) -> String {
        guard let set = previous[setNumber] else { return "-" }
        return "\(unit.display(set.weightKg))\(unit.label)×\(set.reps)"
    }

    /// Default weight in kg if the field is left empty: last time's, else the latest set logged today.
    private func defaultWeightKg(_ setNumber: Int) -> Double? {
        if let set = previous[setNumber] { return set.weightKg }
        return item.sets.filter { $0.setNumber < setNumber }.max(by: { $0.setNumber < $1.setNumber })?.weightKg
    }

    private func defaultReps(_ setNumber: Int) -> Int? {
        item.plan.targetReps ?? previous[setNumber]?.reps
    }

    private func weightPlaceholder(_ setNumber: Int) -> String {
        defaultWeightKg(setNumber).map { unit.display($0) } ?? "0"
    }

    private func repsPlaceholder(_ setNumber: Int) -> String {
        defaultReps(setNumber).map { "\($0)" } ?? "0"
    }

    private func weightBinding(_ setNumber: Int) -> Binding<String> {
        Binding(get: { weightInputs[setNumber] ?? "" }, set: { weightInputs[setNumber] = $0 })
    }

    private func repsBinding(_ setNumber: Int) -> Binding<String> {
        Binding(get: { repsInputs[setNumber] ?? "" }, set: { repsInputs[setNumber] = $0 })
    }

    private func parseNumber(_ text: String?) -> Double? {
        guard let text, !text.isEmpty else { return nil }
        return Double(text.replacingOccurrences(of: ",", with: "."))
    }

    // MARK: Actions

    private func loadPrevious() {
        guard !loadedPrevious else { return }
        loadedPrevious = true
        let sets = (try? db.previousSets(exerciseId: item.exercise.id, excludingSession: sessionId)) ?? []
        previous = Dictionary(sets.map { ($0.setNumber, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func toggle(_ setNumber: Int) {
        do {
            if let done = logged(setNumber) {
                // Un-check: remove the set, keep its numbers in the fields for editing.
                try db.deleteSet(id: done.id)
                weightInputs[setNumber] = unit.display(done.weightKg)
                repsInputs[setNumber] = "\(done.reps)"
            } else {
                let weightKg = parseNumber(weightInputs[setNumber]).map { unit.toKg($0) }
                    ?? defaultWeightKg(setNumber) ?? 0
                let reps = parseNumber(repsInputs[setNumber]).map { Int($0) }
                    ?? defaultReps(setNumber) ?? 0
                try db.addSet(sessionId: sessionId, exerciseId: item.exercise.id, setNumber: setNumber,
                              reps: reps, weightKg: weightKg)
                weightInputs[setNumber] = nil
                repsInputs[setNumber] = nil
            }
            onChange()
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func addSet() {
        do {
            try db.setPlannedSets(sessionExerciseId: item.plan.id, count: rowCount + 1)
            onChange()
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func removeLastSet() {
        do {
            try db.setPlannedSets(sessionExerciseId: item.plan.id, count: rowCount - 1)
            onChange()
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func removeExercise() {
        do {
            for set in item.sets {
                try db.deleteSet(id: set.id)
            }
            try db.removeExerciseFromSession(sessionExerciseId: item.plan.id)
            onChange()
        } catch {
            onError(error.localizedDescription)
        }
    }
}
