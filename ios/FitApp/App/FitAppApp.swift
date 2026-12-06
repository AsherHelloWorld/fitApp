import SwiftUI

@main
struct FitAppApp: App {
    private let database: AppDatabase

    init() {
        do {
            database = try AppDatabase.openShared()
            try database.applyRoutineSeedIfNeeded()
        } catch {
            // Without a database the app cannot do anything useful; fail loudly in development.
            fatalError("Could not open the database: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(db: database)
        }
    }
}
