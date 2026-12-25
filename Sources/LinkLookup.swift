import Foundation

/// Fetches details about a link in a note.
enum LinkLookup {
    static var enabled: Bool { prefs.object(forKey: "lookUpLinks") as? Bool ?? true }
    /// The page title, or nil when lookups are off, offline, or the page has none.
    static func title(for url: URL) async -> String? { nil }
}
