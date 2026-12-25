import Foundation

/// Finds notes. The All Notes window, related notes and the MCP server all use this.
enum NoteSearch {
    static let shared = SearchEngine(embedder: AppleEmbedder(), file: VectorIndex.defaultFile)

    /// Best matches first: notes containing every word typed, then notes that are close in meaning.
    /// An empty query returns every note, newest first.
    /// Synchronous and safe from any thread; the first call may spend a few seconds indexing,
    /// so the app never calls it on the main thread.
    static func search(_ query: String, in notes: [Note]) -> [Note] {
        shared.search(query, in: notes)
    }

    /// Everything a person can search for in a note.
    static func text(of note: Note) -> String {
        ([note.title, note.tags.joined(separator: " "), note.body] + (note.items ?? []).map(\.text))
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Notes containing every word, those with all of them in the title or tags first, then newest.
    static func exact(_ query: String, in notes: [Note]) -> [Note] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        let hits: [(note: Note, headline: Bool)] = notes.compactMap { note in
            let body = text(of: note).lowercased()
            guard words.allSatisfy({ body.contains($0) }) else { return nil }
            let head = ([note.title] + note.tags).joined(separator: " ").lowercased()
            return (note, !words.isEmpty && words.allSatisfy { head.contains($0) })
        }
        return hits.sorted { a, b in
            a.headline != b.headline ? a.headline : a.note.updated > b.note.updated
        }.map(\.note)
    }
}
