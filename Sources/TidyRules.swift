import CryptoKit
import Foundation

/// The plain rules behind tidying: what was added and how to take it out again, what counts
/// as a to-do, and how model output is cleaned before it touches a note.
///
/// Marks live in header lines this file owns, so they sync with the note:
/// `auto-title`, `auto-tags`, `auto-done`, `auto-links`, `auto-block`.
enum Tidy {

    // MARK: Header marks

    static func mark(_ key: String, in note: Note) -> String? {
        let prefix = key + ": "
        return note.extra.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    static func setMark(_ key: String, _ value: String?, in note: inout Note) {
        note.extra.removeAll { $0.hasPrefix(key + ":") }
        if let value, !value.isEmpty { note.extra.append("\(key): \(value)") }
    }

    private static func words(_ key: String, in note: Note) -> [String] {
        (mark(key, in: note) ?? "").split(separator: " ").map(String.init)
    }

    private static func addWord(_ word: String, to key: String, in note: inout Note) {
        let have = words(key, in: note)
        if !have.contains(word) { setMark(key, (have + [word]).joined(separator: " "), in: &note) }
    }

    /// True once this part ("title" or "tags") has been suggested. It never is again, even after an undo.
    static func isDone(_ part: String, in note: Note) -> Bool { words("auto-done", in: note).contains(part) }

    /// The mark holds only while the title is still the suggested one, so editing it clears the mark.
    static func titleWasSuggested(_ note: Note) -> Bool { !note.title.isEmpty && mark("auto-title", in: note) == note.title }

    static func suggestedTags(_ note: Note) -> [String] {
        let marked = (mark("auto-tags", in: note) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return note.tags.filter(marked.contains)
    }

    /// Fills in only what is still empty.
    static func apply(title: String?, tags: [String], to note: inout Note) {
        if let title, note.title.isEmpty, !isDone("title", in: note) {
            note.title = title
            setMark("auto-title", title, in: &note)
            addWord("title", to: "auto-done", in: &note)
        }
        if !tags.isEmpty, note.tags.isEmpty, !isDone("tags", in: note) {
            note.tags = tags
            setMark("auto-tags", tags.joined(separator: ", "), in: &note)
            addWord("tags", to: "auto-done", in: &note)
        }
    }

    static func undoTitle(_ note: inout Note) {
        if titleWasSuggested(note) { note.title = "" }
        setMark("auto-title", nil, in: &note)
    }

    static func undoTags(_ note: inout Note) {
        let suggested = suggestedTags(note)
        note.tags.removeAll(where: suggested.contains)
        setMark("auto-tags", nil, in: &note)
    }

    // MARK: Added blocks

    enum BlockKind: String {
        case link = "[added by EdgeNotes]"
        case summary = "[summary by Claude]"
    }

    static let blockEnd = "[end of added text]"

    /// Line ranges of the complete added blocks.
    private static func blocks(_ lines: [String]) -> [(kind: BlockKind, range: ClosedRange<Int>)] {
        var found: [(BlockKind, ClosedRange<Int>)] = []
        var start: (BlockKind, Int)?
        for (i, line) in lines.enumerated() {
            if let kind = BlockKind(rawValue: line) {
                start = (kind, i)
            } else if line == blockEnd, let (kind, first) = start {
                found.append((kind, first...i))
                start = nil
            }
        }
        return found
    }

    private static func split(_ text: String) -> [String] { text.components(separatedBy: "\n") }

    /// Text from outside can't be allowed to open or close a block.
    static func defuse(_ line: String) -> String {
        [BlockKind.link.rawValue, BlockKind.summary.rawValue, blockEnd].reduce(line) {
            $0.replacingOccurrences(of: $1, with: "(" + $1.dropFirst().dropLast() + ")")
        }
    }

    /// Adds a block under the line holding `anchor`, or at the end.
    static func insert(_ content: [String], kind: BlockKind, under anchor: String? = nil, in note: inout Note) {
        let block = [kind.rawValue] + content.map(defuse) + [blockEnd]
        var lines = note.body.isEmpty ? [] : split(note.body)
        let taken = blocks(lines)
        let index = anchor.flatMap { anchor in
            lines.indices.first { i in lines[i].contains(anchor) && !taken.contains { $0.range.contains(i) } }
        }
        lines.insert(contentsOf: block, at: index.map { $0 + 1 } ?? lines.count)
        note.body = lines.joined(separator: "\n")
        addWord(hash(block.joined(separator: "\n")), to: "auto-block", in: &note)
    }

    /// A block can be undone only while it is exactly as it was added: once edited, it is the user's.
    static func hasUndoable(_ kind: BlockKind, in note: Note) -> Bool {
        let lines = split(note.body), hashes = words("auto-block", in: note)
        return blocks(lines).contains { $0.kind == kind && hashes.contains(hash(lines[$0.range].joined(separator: "\n"))) }
    }

    static func undoBlocks(_ kind: BlockKind, in note: inout Note) {
        var lines = split(note.body)
        var hashes = words("auto-block", in: note)
        for block in blocks(lines).reversed() where block.kind == kind {
            let h = hash(lines[block.range].joined(separator: "\n"))
            guard hashes.contains(h) else { continue }
            hashes.removeAll { $0 == h }
            lines.removeSubrange(block.range)
        }
        note.body = lines.joined(separator: "\n")
        setMark("auto-block", hashes.joined(separator: " "), in: &note)
    }

    // MARK: What the user wrote

    /// The note's writing without anything that was added to it.
    static func userText(_ note: Note) -> String {
        if let items = note.items { return items.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n") }
        var lines = split(note.body)
        for block in blocks(lines).reversed() { lines.removeSubrange(block.range) }
        return lines.joined(separator: "\n")
    }

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Changes when the writing does. Blank lines and added blocks don't count.
    static func contentHash(_ note: Note) -> String {
        hash(split(userText(note)).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    // MARK: Links

    private static let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Web links the user wrote, with the exact text they wrote.
    static func links(in text: String) -> [(url: URL, written: String)] {
        detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased()),
                  let range = Range(match.range, in: text) else { return nil }
            return (url, String(text[range]))
        }
    }

    /// Links that haven't had details added before, on any Mac.
    static func newLinks(_ note: Note) -> [(url: URL, written: String)] {
        guard !note.isChecklist else { return [] } // a checklist has nowhere to put details
        var seen = Set(words("auto-links", in: note))
        return links(in: userText(note)).filter { seen.insert(hash($0.url.absoluteString)).inserted }
    }

    static func addDetails(_ details: LinkDetails, for link: (url: URL, written: String), to note: inout Note) {
        let key = hash(link.url.absoluteString)
        guard !words("auto-links", in: note).contains(key), !note.isChecklist else { return }
        insert(details.lines, kind: .link, under: link.written, in: &note)
        addWord(key, to: "auto-links", in: &note)
    }

    /// Links to recordings, pictures and files say nothing about the note.
    static func withoutAttachments(_ text: String) -> String {
        text.replacingOccurrences(of: #"!?\[(\\.|[^\]\\])*\]\((attachments/|file://)[^)]*\)"#, with: "", options: .regularExpression)
    }

    /// The writing without its links, to judge whether there is enough to name.
    static func prose(_ note: Note) -> String {
        let text = withoutAttachments(userText(note))
        return links(in: text).reduce(text) { $0.replacingOccurrences(of: $1.written, with: "") }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Too little to say anything useful about.
    static func isThin(_ text: String) -> Bool {
        text.count < 12 || text.split(whereSeparator: \.isWhitespace).count < 3
    }

    // MARK: Cleaning model output

    /// One line, no quotes or final full stop, at most 60 characters.
    static func cleanTitle(_ raw: String) -> String? {
        var title = plain(raw).trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’#*` "))
        while title.hasSuffix(".") || title.hasSuffix(" ") { title.removeLast() }
        if title.count > 60 {
            let cut = title.prefix(60)
            title = String(cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)])
        }
        return title.isEmpty ? nil : title
    }

    /// Lowercase letters, numbers and hyphens.
    static func cleanTag(_ raw: String) -> String? {
        let words = raw.lowercased().split { !($0.isLetter || $0.isNumber) }
        let tag = words.joined(separator: "-")
        return tag.isEmpty || tag.count > 24 ? nil : tag
    }

    static func cleanTags(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return Array(raw.compactMap(cleanTag).filter { seen.insert($0).inserted }.prefix(4))
    }

    /// A single line with no control or invisible direction characters.
    static func plain(_ raw: String) -> String {
        let scalars = raw.unicodeScalars.map { scalar -> Character in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return " "
            default: return Character(scalar)
            }
        }
        return String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: To-dos (English only)

    private static let todoStarts = [
        "todo", "to-do", "to do:", "need to ", "needs to ", "i need to ", "we need to ", "have to ", "i have to ",
        "we have to ", "i must ", "must ", "remember to ", "don't forget", "don’t forget", "dont forget",
    ]

    static func isTodo(_ line: String) -> Bool {
        var text = line.trimmingCharacters(in: .whitespaces).lowercased()
        for marker in ["- ", "* ", "+ ", "• "] where text.hasPrefix(marker) {
            text.removeFirst(marker.count)
            break
        }
        if text.hasPrefix("[ ]") { return text.count > 3 }
        if text.hasPrefix("[x]") || text.hasSuffix("?") { return false }
        return todoStarts.contains { start in
            guard text.hasPrefix(start) else { return false }
            // "todos" or "mustard" aren't to-dos.
            guard let last = start.last, last.isLetter, let next = text.dropFirst(start.count).first else { return true }
            return !next.isLetter
        }
    }

    static func hasOpenTodos(_ note: Note) -> Bool {
        if let items = note.items { return items.contains { !$0.done && !$0.isBlank } }
        return split(userText(note)).contains(where: isTodo)
    }
}
