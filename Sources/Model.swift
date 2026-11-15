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

    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var label: String {
        let t = title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        let first = body.split(separator: "\n").first.map(String.init) ?? ""
        return first.isEmpty ? "New note" : first
    }
}

/// The screen edge the deck sits on.
enum Edge: String {
    case left, right
    /// +1 toward the right of the screen, -1 toward the left. Multiplies x offsets so one layout serves both sides.
    var outward: CGFloat { self == .right ? 1 : -1 }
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
