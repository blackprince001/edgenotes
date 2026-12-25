import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Turns typed, pasted or dropped content into a note. Everything here works without a window.
enum Capture {
    enum Item: Equatable {
        case text(String)
        case link(URL)
        /// Picture data straight off the pasteboard, such as a screenshot.
        case image(Data, ext: String)
        case file(URL)
    }

    static let maxItems = 50
    static let maxImageBytes = 50_000_000
    /// Longer text than this is kept as a text file beside the note, so the note stays quick to edit.
    static let maxTextBytes = 200_000
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "tif", "tiff", "webp", "bmp"]

    // MARK: Reading a pasteboard

    /// Reads what is on a pasteboard. Files are only named here; their contents are read later.
    static func items(from pasteboard: NSPasteboard) -> [Item] {
        (pasteboard.pasteboardItems ?? []).compactMap(item(from:))
    }

    private static func item(from entry: NSPasteboardItem) -> Item? {
        if let string = entry.string(forType: .fileURL), let url = URL(string: string) {
            // Finder can hand over a reference URL; turn it into a plain path.
            return .file((url as NSURL).filePathURL ?? url)
        }
        let text = entry.string(forType: .string)
        // Spreadsheets and the like put a picture beside their text, so the picture only wins
        // when there is no text or the text is just the picture's address.
        if text.map({ $0.isEmpty || link(in: $0) != nil }) ?? true {
            let kinds: [(NSPasteboard.PasteboardType, String)] = [
                (.png, "png"), (NSPasteboard.PasteboardType(UTType.jpeg.identifier), "jpg"), (.tiff, "tiff"),
            ]
            for (type, ext) in kinds {
                if let data = entry.data(forType: type) { return .image(data, ext: ext) }
            }
        }
        if let string = entry.string(forType: .URL), let url = URL(string: string), url.scheme != nil {
            if url.isFileURL { return .file((url as NSURL).filePathURL ?? url) }
            // A copied hyperlink may carry its own words; keep them with the address.
            if let text, !text.isBlankText, link(in: text) == nil, !text.contains(string) {
                return .text("\(text)\n\(string)")
            }
            return .link(url)
        }
        guard let text, !text.isBlankText else { return nil }
        if let url = link(in: text) { return .link(url) }
        return .text(text)
    }

    /// The web address, when the text is nothing but one.
    static func link(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count < 4000, !trimmed.contains(where: \.isWhitespace),
              let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host() != nil else { return nil }
        return url
    }

    // MARK: Code

    /// Errs towards prose: a list or a letter in a code block is worse than code outside one.
    static func looksLikeCode(_ text: String) -> Bool {
        guard !text.contains("```") else { return false } // already fenced by whoever wrote it
        let lines = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isBlankText }
        guard lines.count > 1 else { return false }
        let listItem = #"^\s*([-*+•]|\d+[.)])\s"#
        let hits = lines.filter { line in
            line.range(of: listItem, options: .regularExpression) == nil
                && codeLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }.count
        return hits >= 2 && hits * 2 >= lines.count
    }

    private static let codeLine = try! NSRegularExpression(pattern: [
        #"[{}]\s*[,;)]?\s*$"#,                          // braces at the end of a line
        #"^(?=.*[=(]).*;\s*$"#,                         // a statement ending in ;
        #"^\s*(func|def|fn|function)\s+\w+\s*[(<]"#,
        #"^\s*(class|struct|enum)\s+\w+.*[{:]\s*$"#,
        #"^\s*(import\s+[\w.]+|from\s+[\w.]+\s+import\s+.+)\s*;?$"#,
        #"^\s*(let|var|const)\s+\w+(\s*:\s*[\w<>\[\]?]+)?\s*="#,
        #"^\s*[\w.\[\]]+\s*[-+*/]?=\s*\S+"#,            // assignment
        #"^\s*[\w.]+\(.*\)\s*;?$"#,                     // a call on its own line
        #"^\s*(for\s+\w+\s+in\s+.+|(if|elif|while)\s+.*(==|!=|<|>|\().*):\s*$"#,
        #"^(\s{2,}|\t)(return\b|else\b|try\b|except\b|pass$|break$|continue$)"#,
        #"^\s*"[^"]+"\s*:\s*\S"#,                       // JSON
        #"^\s*</?[A-Za-z][^>]*>"#,                      // HTML
        #"^\s*(#!|#include\b|\$ )"#,
        #"^\s*(SELECT|FROM|WHERE|INSERT INTO|UPDATE|CREATE TABLE|GROUP BY|ORDER BY)\b"#,
    ].joined(separator: "|"))

    /// The text in a code block, with a fence longer than any run of backticks inside it.
    static func fenced(_ code: String) -> String {
        var fence = "```"
        while code.contains(fence) { fence += "`" }
        return "\(fence)\n\(code.trimmingCharacters(in: .newlines))\n\(fence)"
    }

    // MARK: Building the note

    /// Writes the body of `note` from what was typed plus the items, saving pictures into the
    /// notes folder. Returns nil when there is nothing to keep. Reads files, so call it off the main thread.
    static func fill(_ note: Note, typed: String, items: [Item], in folder: URL) throws -> Note? {
        var note = note
        var parts: [String] = []
        if !typed.isBlankText { parts.append(typed.trimmingCharacters(in: .newlines)) }
        do {
            for item in items.prefix(maxItems) { parts.append(try markdown(for: item, id: note.id, in: folder)) }
        } catch {
            Attachments.remove(for: note.id, in: folder) // don't leave half a note's files behind
            throw error
        }
        if items.count > maxItems { parts.append("\(items.count - maxItems) more items were not added.") }
        guard !parts.isEmpty else { return nil }
        note.body = parts.joined(separator: "\n\n")
        return note
    }

    private static func markdown(for item: Item, id: UUID, in folder: URL) throws -> String {
        switch item {
        case .link(let url):
            return url.absoluteString
        case .text(let text):
            if text.utf8.count > maxTextBytes {
                let path = try Attachments.save(Data(text.utf8), named: "pasted.txt", for: id, in: folder)
                return "[pasted.txt](\(encoded(path)))"
            }
            if let url = link(in: text) { return url.absoluteString }
            return looksLikeCode(text) ? fenced(text) : text.trimmingCharacters(in: .newlines)
        case .image(let data, let ext):
            guard data.count <= maxImageBytes else { return "An image was too large to add." }
            return try picture(data, named: "image.\(ext)", id: id, in: folder)
        case .file(let url):
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if imageExtensions.contains(url.pathExtension.lowercased()), values?.isRegularFile == true,
               (values?.fileSize ?? .max) <= maxImageBytes, let data = try? Data(contentsOf: url) {
                return try picture(data, named: url.lastPathComponent, id: id, in: folder)
            }
            return "[\(label(url.lastPathComponent))](file://\(encoded(url.path)))"
        }
    }

    /// Saves a picture beside the note and links to it. TIFF, which screenshots and many apps use, becomes PNG.
    private static func picture(_ data: Data, named name: String, id: UUID, in folder: URL) throws -> String {
        var data = data, name = name
        if ["tif", "tiff"].contains((name as NSString).pathExtension.lowercased()),
           let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
            data = png
            name = (name as NSString).deletingPathExtension + ".png"
        }
        let path = try Attachments.save(data, named: name, for: id, in: folder)
        return "![\(label((path as NSString).lastPathComponent))](\(encoded(path)))"
    }

    private static func label(_ name: String) -> String {
        var out = name.components(separatedBy: .newlines).joined(separator: " ")
        for c in ["\\", "[", "]"] { out = out.replacingOccurrences(of: c, with: "\\" + c) }
        return out
    }

    /// Percent-encodes a path for a Markdown link. Brackets would end the link early, so they go too.
    private static func encoded(_ path: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    // MARK: Adding to the deck

    /// Makes the note and puts it on the deck. Files are read and written off the main thread.
    /// `done` gets false when nothing was added.
    static func add(typed: String = "", items: [Item] = [], to store: Store, done: @escaping (Bool) -> Void = { _ in }) {
        let blank = Note(color: store.notes.count % palette.count,
                         fontSize: prefs.object(forKey: "defaultFontSize") as? Double)
        let folder = store.folder
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try fill(blank, typed: typed, items: items, in: folder) }
            DispatchQueue.main.async {
                guard case .success(let made?) = result else {
                    if case .failure(let error) = result { NSLog("EdgeNotes: could not capture: \(error)") }
                    NSSound.beep()
                    return done(false)
                }
                store.insert(made)
                done(true)
                // A note that is only a link takes the page's title, unless it has one by then.
                if let url = link(in: made.body) { title(made.id, from: url, in: store) }
            }
        }
    }

    private static func title(_ id: UUID, from url: URL, in store: Store) {
        Task {
            guard let title = await LinkLookup.title(for: url) else { return }
            await MainActor.run {
                guard store.note(id)?.title.isEmpty == true else { return }
                store.update(id) { $0.title = title }
            }
        }
    }

    // MARK: Pictures in a note

    private static let imageLink = try! NSRegularExpression(pattern: #"!\[(?:\\.|[^\]\\])*\]\(([^()\s]+)\)"#)

    /// The pictures a note links to in its own attachments folder. Notes can come from anywhere,
    /// so a path that leads elsewhere is ignored.
    static func images(in note: Note, folder: URL) -> [URL] {
        let text = note.items?.map(\.text).joined(separator: "\n") ?? note.body
        guard text.contains("![") else { return [] } // runs on every keystroke
        let home = Attachments.directory(for: note.id, in: folder).resolvingSymlinksInPath().path + "/"
        var seen = Set<URL>()
        return imageLink.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: text),
                  let path = String(text[range]).removingPercentEncoding,
                  !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
            let url = folder.appendingPathComponent(path).resolvingSymlinksInPath()
            guard url.path.hasPrefix(home), imageExtensions.contains(url.pathExtension.lowercased()),
                  FileManager.default.fileExists(atPath: url.path), seen.insert(url).inserted else { return nil }
            return url
        }
    }
}

private extension String {
    var isBlankText: Bool { allSatisfy(\.isWhitespace) }
}

// MARK: - The box

/// The quick capture box: a small panel over whatever app is in front.
/// It never activates EdgeNotes, so the other app keeps its place and gets the keyboard back.
final class CaptureController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    unowned let app: AppDelegate
    init(app: AppDelegate) { self.app = app }

    private var panel: CapturePanel?
    private var text: CaptureTextView?
    private var scroll: NSScrollView?
    /// What was typed when the box was last dismissed.
    private var draft = ""

    private let width: CGFloat = 460
    private let padding: CGFloat = 20
    private let hintHeight: CGFloat = 16

    /// Opens the box, or closes it if it is already open.
    func show() {
        if panel != nil { return cancel() }

        let panel = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 100),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Quick Capture"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.appearance = NSAppearance(named: .aqua) // note colours are light
        panel.delegate = self

        let root = CaptureBackground()
        root.wantsLayer = true
        root.layer?.cornerRadius = 16
        // The colour the note will have on the deck.
        root.layer?.backgroundColor = NSColor(noteColor(app.store.notes.count % palette.count)).cgColor
        root.drop = { [weak self] in self?.drop($0) ?? false }
        root.registerForDraggedTypes(CaptureTextView.types)

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        let text = CaptureTextView(frame: NSRect(x: 0, y: 0, width: width - 2 * padding, height: 30))
        text.delegate = self
        text.isRichText = false
        text.allowsUndo = true
        text.drawsBackground = false
        text.font = NSFont(name: "Excalifont-Regular", size: defaultFontSize) ?? .systemFont(ofSize: defaultFontSize)
        text.textColor = NSColor.black.withAlphaComponent(0.85)
        text.insertionPointColor = .black
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.autoresizingMask = .width
        text.isVerticallyResizable = true
        text.setAccessibilityLabel("Quick note")
        text.setAccessibilityPlaceholderValue(CaptureTextView.placeholder)
        text.string = draft
        text.capture = { [weak self] in self?.save(items: $0) }
        text.drop = root.drop
        scroll.documentView = text

        let hint = NSTextField(labelWithString: "Return saves  ·  Shift+Return adds a line  ·  Esc cancels")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = NSColor.black.withAlphaComponent(0.55)
        hint.frame = NSRect(x: padding, y: padding - 6, width: width - 2 * padding, height: hintHeight)

        root.addSubview(scroll)
        root.addSubview(hint)
        panel.contentView = root
        self.panel = panel
        self.text = text
        self.scroll = scroll

        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        panel.setFrameTopLeftPoint(NSPoint(x: area.midX - width / 2, y: area.maxY - area.height * 0.22))
        resize()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
    }

    /// Grows the box downwards with the text, up to about ten lines; after that it scrolls.
    private func resize() {
        guard let panel, let text, let scroll, let layout = text.layoutManager, let container = text.textContainer,
              let font = text.font else { return }
        layout.ensureLayout(for: container)
        let line = ceil(layout.defaultLineHeight(for: font))
        let height = min(max(ceil(layout.usedRect(for: container).height), line), line * 10)
        let total = height + 2 * padding + hintHeight + 6
        let frame = panel.frame
        panel.setFrame(NSRect(x: frame.minX, y: frame.maxY - total, width: width, height: total), display: true)
        scroll.frame = NSRect(x: padding, y: total - padding - height, width: width - 2 * padding, height: height)
        text.scrollRangeToVisible(text.selectedRange())
        panel.invalidateShadow()
    }

    private func close() {
        let old = panel
        panel = nil // first, so losing key on the way out does nothing
        text = nil
        scroll = nil
        old?.delegate = nil
        old?.orderOut(nil)
    }

    private func cancel() {
        draft = text?.string ?? draft
        close()
    }

    private func save(items: [Capture.Item] = []) {
        let typed = text?.string ?? ""
        close()
        draft = ""
        Capture.add(typed: typed, items: items, to: app.store) { [weak self] added in
            if !added, self?.draft.isEmpty == true { self?.draft = typed } // it's there next time
        }
    }

    private func drop(_ pasteboard: NSPasteboard) -> Bool {
        let items = Capture.items(from: pasteboard)
        guard !items.isEmpty else { return false }
        // Finish the drag before the window it landed on goes away.
        DispatchQueue.main.async { [weak self] in self?.save(items: items) }
        return true
    }

    func textDidChange(_ notification: Notification) {
        text?.needsDisplay = true // the placeholder
        resize()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else if textView.string.isBlankText {
                cancel()
            } else {
                save()
            }
        case #selector(NSResponder.cancelOperation(_:)):
            cancel()
        default:
            return false
        }
        return true
    }

    /// Clicking away cancels. A button still held down may be the start of a drag towards the box,
    /// so wait for it to come up, and for a drop to arrive, before closing.
    func windowDidResignKey(_ notification: Notification) {
        guard let lost = panel else { return }
        func check(after delay: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.panel === lost, !lost.isKeyWindow else { return }
                if NSEvent.pressedMouseButtons != 0 { return check(after: 0.2) }
                self.cancel()
            }
        }
        check(after: NSEvent.pressedMouseButtons == 0 ? 0 : 0.2)
    }
}

private final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// EdgeNotes isn't the active app while the box is open, so don't count on its Edit menu.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let key = event.charactersIgnoringModifiers?.lowercased(), let text = firstResponder as? NSTextView
        else { return super.performKeyEquivalent(with: event) }
        switch (flags, key) {
        case (.command, "v"): text.paste(nil)
        case (.command, "c"): text.copy(nil)
        case (.command, "x"): text.cut(nil)
        case (.command, "a"): text.selectAll(nil)
        case (.command, "z"): text.undoManager?.undo()
        case ([.command, .shift], "z"): text.undoManager?.redo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

/// Takes drops on the padding around the text.
private final class CaptureBackground: NSView {
    var drop: ((NSPasteboard) -> Bool)?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { drop?(sender.draggingPasteboard) ?? false }
}

private final class CaptureTextView: NSTextView {
    static let placeholder = "Jot it down, or paste or drop anything"
    static let types: [NSPasteboard.PasteboardType] = [
        .fileURL, .URL, .png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier), .string,
    ]

    var capture: (([Capture.Item]) -> Void)?
    var drop: ((NSPasteboard) -> Bool)?

    // Lets Paste and drops take pictures and files, which a plain text view would refuse.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { Self.types }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { Self.types }

    /// Text goes into the box. Pictures and files make the note there and then.
    override func paste(_ sender: Any?) {
        let items = Capture.items(from: .general)
        let isText = items.allSatisfy {
            switch $0 {
            case .text(let string): return string.utf8.count <= Capture.maxTextBytes
            case .link: return true
            case .image, .file: return false
            }
        }
        guard isText else { capture?(items); return }
        let code = items.contains {
            if case .text(let string) = $0 { return Capture.looksLikeCode(string) }
            return false
        }
        if code, let string = NSPasteboard.general.string(forType: .string) {
            insertText(Capture.fenced(string), replacementRange: selectedRange())
        } else if NSPasteboard.general.string(forType: .string) != nil {
            pasteAsPlainText(sender)
        } else if case .link(let url)? = items.first {
            insertText(url.absoluteString, replacementRange: selectedRange())
        }
    }

    // Dragging the box's own text around stays ordinary editing.
    private func isOwn(_ sender: NSDraggingInfo) -> Bool { sender.draggingSource as? NSTextView === self }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isOwn(sender) ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        isOwn(sender) ? super.draggingUpdated(sender) : .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isOwn(sender) ? super.performDragOperation(sender) : drop?(sender.draggingPasteboard) ?? false
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let sender, isOwn(sender) { super.concludeDragOperation(sender) }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, let font else { return }
        Self.placeholder.draw(at: textContainerOrigin, withAttributes: [
            .font: font, .foregroundColor: NSColor.black.withAlphaComponent(0.4),
        ])
    }
}

// MARK: - Deck and note hooks

extension View {
    /// Anything dropped here becomes a note.
    func captureDrop(into store: Store) -> some View {
        onDrop(of: [.fileURL, .url, .image, .plainText], isTargeted: nil) { _ in
            let items = Capture.items(from: NSPasteboard(name: .drag))
            guard !items.isEmpty else { return false }
            Capture.add(items: items, to: store)
            return true
        }
    }
}

/// A row of small previews under a note's writing, one for each picture it links to.
struct AttachmentStrip: ViewModifier {
    @ObservedObject var store: Store
    let id: UUID

    func body(content: Content) -> some View {
        let images = store.note(id).map { Capture.images(in: $0, folder: store.folder) } ?? []
        VStack(alignment: .leading, spacing: 0) {
            content
            if !images.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(images, id: \.self) { Thumbnail(url: $0) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .scrollIndicators(.never)
            }
        }
    }
}

private struct Thumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            Group {
                if let image {
                    Image(decorative: image, scale: 2).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo")
                }
            }
            .frame(width: 56, height: 44)
            .background(.white.opacity(0.4))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(url.lastPathComponent)")
        .accessibilityLabel("Open image \(url.lastPathComponent)")
        .task(id: url) {
            image = await Task.detached { [url] in
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                               kCGImageSourceCreateThumbnailWithTransform: true,
                               kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary
                return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
                    CGImageSourceCreateThumbnailAtIndex($0, 0, options)
                }
            }.value
        }
    }
}
