import Foundation

/// A stable random id for this install, written on every row so sync can tell devices apart.
enum DeviceID {
    private static let key = "deviceId"

    static var current: String {
        if let existing = UserDefaults.standard.string(forKey: key) {
            return existing
        }
        let fresh = UUID().uuidString.lowercased()
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }
}

/// Lowercase UUID strings, matching the TEXT ids in schema/001_init.sql.
func newID() -> String {
    UUID().uuidString.lowercased()
}
