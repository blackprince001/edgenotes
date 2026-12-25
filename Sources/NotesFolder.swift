import Foundation

/// Where the notes live. Shared by the app, the `note` command and the MCP server.
enum NotesFolder {
    static let appID = "work.pkab.edgenotes"

    /// EDGENOTES_FOLDER runs a separate copy with its own notes and settings, for development.
    static let sandbox = ProcessInfo.processInfo.environment["EDGENOTES_FOLDER"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
    static var isSandbox: Bool { sandbox != nil }

    static var current: URL {
        if let sandbox { return sandbox }
        // Read by app ID: from the command line, UserDefaults.standard may be a different domain.
        let saved = CFPreferencesCopyAppValue("notesFolder" as CFString, appID as CFString) as? String
        return saved.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? iCloud ?? local
    }

    static var iCloud: URL? {
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: drive.path) else { return nil }
        return drive.appendingPathComponent("EdgeNotes", isDirectory: true)
    }

    static var local: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EdgeNotes/Notes", isDirectory: true)
    }
}

/// The app's settings. A development copy keeps its own.
let prefs = NotesFolder.isSandbox ? UserDefaults(suiteName: NotesFolder.appID + ".sandbox")! : .standard
