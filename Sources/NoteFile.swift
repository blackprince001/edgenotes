import Foundation

/// One note per Markdown file, with a small header for what the app needs:
///
///     ---
///     id: 4F0C…
///     title: Groceries
///     color: 1
///     archived: false
///     updated: 2026-11-15T13:56:02.123Z
///     size: 20
///     ---
///     apples
///     4x banana
///
/// A checklist adds `type: checklist` to the header and writes its items as
/// Markdown task lines (`- [ ] apples`, `- [x] bananas`).
///
/// Plain text on purpose: any device or editor can open it, and a sync service
/// only ever has to move the one file that changed.
enum NoteFile {
    static let fileExtension = "md"

    private static let dates: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func name(for id: UUID) -> String { "\(id.uuidString).\(fileExtension)" }

    static func encode(_ note: Note) -> String {
        var header = [
            "id: \(note.id.uuidString)",
            "title: \(note.title.replacingOccurrences(of: "\n", with: " "))",
            "color: \(note.color)",
            "archived: \(note.archived)",
            "updated: \(dates.string(from: note.updated))",
        ]
        if let size = note.fontSize { header.append("size: \(size)") }
        var body = note.body
        if let items = note.items {
            header.append("type: checklist")
            body = ChecklistItem.markdown(items.filter { !$0.isBlank })
        }
        return "---\n" + header.joined(separator: "\n") + "\n---\n" + body
    }

    /// Returns nil for anything that isn't one of our notes, so stray files are left alone.
    static func decode(_ text: String) -> Note? {
        guard text.hasPrefix("---\n") else { return nil }
        let headerStart = text.index(text.startIndex, offsetBy: 4)
        guard let end = text.range(of: "\n---\n", range: headerStart..<text.endIndex) else { return nil }
        var fields: [String: String] = [:]
        for line in text[headerStart..<end.lowerBound].split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            fields[key] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        guard let id = fields["id"].flatMap(UUID.init(uuidString:)) else { return nil }
        let body = String(text[end.upperBound...])
        let isChecklist = fields["type"] == "checklist"
        return Note(
            id: id,
            title: fields["title"] ?? "",
            body: isChecklist ? "" : body,
            color: fields["color"].flatMap(Int.init) ?? 0,
            archived: fields["archived"] == "true",
            updated: fields["updated"].flatMap(dates.date(from:)) ?? .distantPast,
            fontSize: fields["size"].flatMap(Double.init),
            items: isChecklist ? ChecklistItem.parse(body) : nil
        )
    }
}
