import SwiftUI

struct ContentView: View {
    let db: AppDatabase

    private enum SheetForm: String, Identifiable {
        case climb, run, sleep, mind, food, study
        var id: String { rawValue }
    }

    @State private var sessions: [SessionSummary] = []
    @State private var dailyEntries: [DailyEntry] = []
    @State private var openForm: SheetForm?
    @State private var liftSession: WorkoutSession?
    @State private var showRoutinePicker = false
    @State private var startedLift: WorkoutSession?
    @State private var hasOpenLift = false
    @State private var exportFile: ExportFile?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        logButton(hasOpenLift ? "Resume lift" : "Lift", systemImage: "dumbbell") { openLift() }
                        logButton("Climb", systemImage: "figure.climbing") { openForm = .climb }
                        logButton("Run", systemImage: "figure.run") { openForm = .run }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    HStack(spacing: 8) {
                        logButton("Sleep", systemImage: "bed.double", tint: .indigo) { openForm = .sleep }
                        logButton("Mind", systemImage: "brain.head.profile", tint: .purple) { openForm = .mind }
                        logButton("Food", systemImage: "fork.knife", tint: .orange) { openForm = .food }
                        logButton("Study", systemImage: "book", tint: .teal) { openForm = .study }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                Section("Recent sessions") {
                    if sessions.isEmpty {
                        Text("Nothing logged yet.").foregroundStyle(.secondary)
                    }
                    ForEach(sessions) { summary in
                        SessionRow(summary: summary)
                    }
                    .onDelete(perform: delete)
                }

                Section("Sleep, mind, food and study") {
                    if dailyEntries.isEmpty {
                        Text("Nothing logged yet.").foregroundStyle(.secondary)
                    }
                    ForEach(dailyEntries) { entry in
                        DailyEntryRow(entry: entry)
                    }
                    .onDelete(perform: deleteDaily)
                }
            }
            .navigationTitle("FitApp")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: export) {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .sheet(item: $openForm, onDismiss: reload) { form in
                switch form {
                case .climb: ClimbFormView(db: db)
                case .run: RunFormView(db: db)
                case .sleep: SleepFormView(db: db)
                case .mind: CheckinFormView(db: db)
                case .food: FoodFormView(db: db)
                case .study: StudyFormView(db: db)
                }
            }
            .sheet(isPresented: $showRoutinePicker, onDismiss: {
                if let started = startedLift {
                    startedLift = nil
                    liftSession = started
                }
            }) {
                RoutinePickerView(db: db) { session in startedLift = session }
            }
            .fullScreenCover(item: $liftSession, onDismiss: reload) { session in
                LiftSessionView(db: db, session: session)
            }
            .sheet(item: $exportFile) { file in
                ShareSheet(url: file.url)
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

    private func logButton(_ title: String, systemImage: String, tint: Color = .accentColor,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage).font(.title2)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
    }

    private func openLift() {
        do {
            if let open = try db.openLiftSession() {
                liftSession = open
            } else {
                showRoutinePicker = true
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reload() {
        do {
            sessions = try db.recentSessions()
            dailyEntries = try db.recentDailyEntries(limit: 30)
            hasOpenLift = try db.openLiftSession() != nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(at offsets: IndexSet) {
        do {
            for index in offsets {
                try db.deleteSession(id: sessions[index].id)
            }
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteDaily(at offsets: IndexSet) {
        do {
            for index in offsets {
                try db.delete(dailyEntries[index])
            }
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func export() {
        do {
            exportFile = ExportFile(url: try db.exportJSON())
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    ContentView(db: try! AppDatabase.inMemory())
}
