import Foundation

/// Finds notes. The All Notes window, related notes and the MCP server all use this.
enum NoteSearch {
    /// Best matches first. An empty query returns every note, newest first.
    static func search(_ query: String, in notes: [Note]) -> [Note] {
        let words = query.lowercased().split(separator: " ")
        return notes.filter { note in
            let text = ([note.title, note.body] + note.tags + (note.items ?? []).map(\.text)).joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }.sorted { $0.updated > $1.updated }
    }
}
