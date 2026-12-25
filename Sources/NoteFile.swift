import Foundation

/// One note per Markdown file, with a small header for what the app needs:
///
///     ---
///     id: 4F0C…
///     title: Groceries
///     color: 1
///     archived: false
///     updated: 2026-11-15T13:56:02.123Z
///     created: 2026-11-15T13:50:41.007Z
///     tags: shopping, home
///     side: other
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

    /// Accepts dates with or without fractions of a second.
    private static func date(_ text: String) -> Date? {
        dates.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    private static let known: Set<String> = ["id", "title", "color", "archived", "updated", "created", "tags", "side", "size", "type"]

    static func name(for id: UUID) -> String { "\(id.uuidString).\(fileExtension)" }

    static func encode(_ note: Note) -> String {
        var header = [
            "id: \(note.id.uuidString)",
            "title: \(note.title.replacingOccurrences(of: "\n", with: " "))",
            "color: \(note.color)",
            "archived: \(note.archived)",
            "updated: \(dates.string(from: note.updated))",
            "created: \(dates.string(from: note.created))",
        ]
        if !note.tags.isEmpty { header.append("tags: \(note.tags.joined(separator: ", "))") }
        if note.otherSide { header.append("side: other") }
        if let size = note.fontSize { header.append("size: \(size)") }
        var body = note.body
        if let items = note.items {
            header.append("type: checklist")
            body = ChecklistItem.markdown(items.filter { !$0.isBlank })
        }
        header += note.extra
        return "---\n" + header.joined(separator: "\n") + "\n---\n" + body
    }

    /// Returns nil for anything that isn't one of our notes, so stray files are left alone.
    static func decode(_ text: String) -> Note? {
        guard text.hasPrefix("---\n") else { return nil }
        let headerStart = text.index(text.startIndex, offsetBy: 4)
        guard let end = text.range(of: "\n---\n", range: headerStart..<text.endIndex) else { return nil }
        var fields: [String: String] = [:]
        var extra: [String] = []
        for line in text[headerStart..<end.lowerBound].split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { extra.append(String(line)); continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard known.contains(key) else { extra.append(String(line)); continue }
            fields[key] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        guard let id = fields["id"].flatMap(UUID.init(uuidString:)) else { return nil }
        let body = String(text[end.upperBound...])
        let isChecklist = fields["type"] == "checklist"
        let updated = fields["updated"].flatMap(date) ?? .distantPast
        return Note(
            id: id,
            title: fields["title"] ?? "",
            body: isChecklist ? "" : body,
            color: fields["color"].flatMap(Int.init) ?? 0,
            archived: fields["archived"] == "true",
            updated: updated,
            fontSize: fields["size"].flatMap(Double.init),
            items: isChecklist ? ChecklistItem.parse(body) : nil,
            created: fields["created"].flatMap(date) ?? updated,
            tags: (fields["tags"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            otherSide: fields["side"] == "other",
            extra: extra
        )
    }
}
