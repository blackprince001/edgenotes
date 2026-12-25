import CoreText
import SwiftUI

struct Note: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var body = ""
    var color = 0
    var archived = false
    var updated = Date()
    /// Text size. Optional so notes saved before sizes existed still load.
    var fontSize: Double?
    /// Set when the note is a checklist; `body` is then unused. Optional so older notes still load.
    var items: [ChecklistItem]?
    /// Fixes the note's place on the deck: newest first.
    var created = Date()
    var tags: [String] = []
    /// On the screen edge opposite the main deck.
    var otherSide = false
    /// Header lines this version doesn't know, kept so saving never loses them.
    var extra: [String] = []

    /// Only what the old notes.json held; the fields above came later and take their defaults.
    private enum CodingKeys: String, CodingKey { case id, title, body, color, archived, updated, fontSize, items }

    var isChecklist: Bool { items != nil }

    var isEmpty: Bool {
        let blankTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let items { return blankTitle && items.allSatisfy(\.isBlank) }
        return blankTitle && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var label: String {
        let t = title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        if let items { return items.first { !$0.isBlank }?.text ?? "New checklist" }
        let first = body.split(separator: "\n").first.map(String.init) ?? ""
        return first.isEmpty ? "New note" : first
    }

    /// The label cut to fit a menu, so an untitled note's first line can't stretch it.
    var menuLabel: String {
        label.count > 36 ? label.prefix(35).trimmingCharacters(in: .whitespaces) + "…" : label
    }

    /// "2/5" for a checklist with two of five items ticked; nil for a plain note.
    var progress: String? {
        guard let items = items?.filter({ !$0.isBlank }), !items.isEmpty else { return nil }
        return "\(items.filter(\.done).count)/\(items.count)"
    }

    /// Turns the text into a checklist, one item per line. Markdown list markers are understood.
    mutating func makeChecklist() {
        guard items == nil else { return }
        let parsed = ChecklistItem.parse(body)
        items = parsed.isEmpty ? [ChecklistItem()] : parsed
        body = ""
    }

    /// Turns the checklist back into text, keeping ticks as Markdown task lines.
    mutating func makeText() {
        guard let items else { return }
        body = ChecklistItem.markdown(items.filter { !$0.isBlank })
        self.items = nil
    }
}

struct ChecklistItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var text = ""
    var done = false

    var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Reads `- [ ] item` / `- [x] item` lines. Other non-empty lines become unticked items.
    static func parse(_ markdown: String) -> [ChecklistItem] {
        markdown.split(separator: "\n").compactMap { raw in
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            var done = false
            for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
                line.removeFirst(marker.count)
                break
            }
            if line.hasPrefix("[ ]") || line.lowercased().hasPrefix("[x]") {
                done = line.lowercased().hasPrefix("[x]")
                line = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
            }
            return ChecklistItem(text: line, done: done)
        }
    }

    static func markdown(_ items: [ChecklistItem]) -> String {
        items.map { "- [\($0.done ? "x" : " ")] \($0.text.replacingOccurrences(of: "\n", with: " "))" }
            .joined(separator: "\n")
    }
}

/// The screen edge the deck sits on.
enum Edge: String {
    case left, right
    /// +1 toward the right of the screen, -1 toward the left. Multiplies x offsets so one layout serves both sides.
    var outward: CGFloat { self == .right ? 1 : -1 }
    var opposite: Edge { self == .right ? .left : .right }
    var alignment: Alignment { self == .right ? .topTrailing : .topLeading }
}

let palette: [Color] = [
    Color(red: 0.98, green: 0.85, blue: 0.48), // yellow
    Color(red: 0.71, green: 0.90, blue: 0.82), // green
    Color(red: 0.71, green: 0.83, blue: 0.98), // blue
    Color(red: 0.84, green: 0.78, blue: 0.98), // purple
    Color(red: 0.98, green: 0.76, blue: 0.82), // pink
    // Added later. Keep new colours at the end: notes store an index into this list.
    Color(red: 0.99, green: 0.80, blue: 0.62), // peach
    Color(red: 0.98, green: 0.68, blue: 0.64), // coral
    Color(red: 0.85, green: 0.93, blue: 0.60), // lime
    Color(red: 0.66, green: 0.91, blue: 0.93), // aqua
    Color(red: 0.94, green: 0.74, blue: 0.93), // orchid
    Color(red: 0.92, green: 0.87, blue: 0.77), // sand
    Color(red: 0.87, green: 0.88, blue: 0.90), // cloud
]

func noteColor(_ index: Int) -> Color { palette[abs(index) % palette.count] }

// MARK: - Font

/// Every note is written in Excalifont, bundled with the app (SIL Open Font License 1.1).
let defaultFontSize = 20.0

func noteFont(size: Double?) -> Font { .custom("Excalifont", size: size ?? defaultFontSize) }

/// Makes the bundled font available to this process. Call once at launch.
func registerBundledFont() {
    guard let url = Bundle.main.url(forResource: "Excalifont-Regular", withExtension: "woff2") else {
        return NSLog("EdgeNotes: Excalifont missing from the app bundle")
    }
    var error: Unmanaged<CFError>?
    if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
        NSLog("EdgeNotes: could not load Excalifont: \(String(describing: error?.takeRetainedValue()))")
    }
}
