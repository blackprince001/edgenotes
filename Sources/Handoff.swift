import Foundation

/// How the share extension hands things to the app. Compiled into both.
///
/// The extension is sandboxed and can't write to the notes folder, so it opens an
/// `edgenotes://add` link. Files travel on a private pasteboard named in that link.
///
/// Any web page can open this scheme, so `parse` trusts nothing in it.
enum Handoff {
    static let pasteboardPrefix = "work.pkab.edgenotes.share."
    static let fileData = "work.pkab.edgenotes.file-data"
    static let fileName = "work.pkab.edgenotes.file-name"
    static let maxTitle = 200
    static let maxText = 20_000
    static let maxURL = 2_000
    static let maxFileBytes = 50 * 1024 * 1024

    enum Request: Equatable {
        case note(title: String, body: String)
        case files(title: String, body: String, pasteboard: String)
    }

    static func addURL(title: String, text: String, url: String, pasteboard: String? = nil) -> URL? {
        var parts = URLComponents()
        parts.scheme = "edgenotes"
        parts.host = "add"
        parts.queryItems = [("title", title), ("text", text), ("url", url), ("pasteboard", pasteboard ?? "")]
            .filter { !$0.1.isEmpty }
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        return parts.url
    }

    /// Returns nil unless the link asks to add something.
    static func parse(_ link: URL) -> Request? {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "edgenotes", parts.host?.lowercased() == "add",
              parts.path.isEmpty else { return nil }
        func value(_ name: String) -> String { parts.queryItems?.first { $0.name == name }?.value ?? "" }

        let title = String(clean(value("title"), keepLines: false).prefix(maxTitle))
        var body = [String(clean(value("text"), keepLines: true).prefix(maxText))]
        if let page = webURL(value("url")) { body.append(page) }
        let text = body.filter { !$0.isEmpty }.joined(separator: "\n\n")

        let board = value("pasteboard")
        if !board.isEmpty {
            // Only boards the extension made, never the clipboard or another app's.
            guard board.hasPrefix(pasteboardPrefix),
                  UUID(uuidString: String(board.dropFirst(pasteboardPrefix.count))) != nil else { return nil }
            return .files(title: title, body: text, pasteboard: board)
        }
        return title.isEmpty && text.isEmpty ? nil : .note(title: title, body: text)
    }

    static func webURL(_ text: String) -> String? {
        guard text.count <= maxURL, let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return url.absoluteString
    }

    /// Drops control characters, which could break the note's header.
    private static func clean(_ text: String, keepLines: Bool) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n")
        let scalars = unified.unicodeScalars.map { scalar -> Unicode.Scalar in
            if keepLines, scalar == "\n" || scalar == "\t" { return scalar }
            let isBreak = scalar.properties.generalCategory == .control || scalar == "\u{2028}" || scalar == "\u{2029}"
            return isBreak ? " " : scalar
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
