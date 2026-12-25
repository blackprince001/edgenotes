import AppKit

/// Takes `edgenotes://add` links from the share extension, and from anywhere else.
/// It only ever adds a note.
extension AppDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            switch Handoff.parse(url) {
            case .note(let title, let body):
                addShared(Note(title: title, body: body))
            case .files(let title, let body, let name):
                addShared(files: NSPasteboard(name: .init(name)), title: title, body: body)
            case nil:
                NSLog("EdgeNotes: ignored a link")
            }
        }
    }

    private func addShared(_ note: Note) {
        var note = note
        note.color = store.notes.count % palette.count
        note.fontSize = prefs.object(forKey: "defaultFontSize") as? Double
        store.insert(note)
    }

    private func addShared(files board: NSPasteboard, title: String, body: String) {
        let files: [(name: String, data: Data)] = (board.pasteboardItems ?? []).prefix(20).compactMap { item in
            guard let data = item.data(forType: .init(Handoff.fileData)), data.count <= Handoff.maxFileBytes else { return nil }
            return (item.string(forType: .init(Handoff.fileName)) ?? "file", data)
        }
        guard !files.isEmpty else { return }
        let id = UUID(), folder = store.folder
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let links = try files.map { file -> String in
                    let name = AttachmentLink.safeName(file.name)
                    return AttachmentLink.markdown(name, try Attachments.save(file.data, named: name, for: id, in: folder))
                }
                let text = ([body] + links).filter { !$0.isEmpty }.joined(separator: "\n\n")
                DispatchQueue.main.async {
                    self.addShared(Note(id: id, title: title.isEmpty ? files[0].name : title, body: text))
                    board.releaseGlobally()
                }
            } catch {
                NSLog("EdgeNotes: could not save a shared file: \(error)")
            }
        }
    }
}

/// How a note points at one of its attachments.
enum AttachmentLink {
    /// A file name that needs no escaping inside a Markdown link.
    static func safeName(_ name: String) -> String {
        let last = (name as NSString).lastPathComponent
        let mapped = String(last.map { $0.isLetter || $0.isNumber || ".-_".contains($0) ? $0 : "-" })
        let ext = String((mapped as NSString).pathExtension.prefix(10))
        var stem = String((mapped as NSString).deletingPathExtension.prefix(60))
        while stem.hasPrefix(".") { stem.removeFirst() }
        if stem.isEmpty { stem = "file" }
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    static func markdown(_ name: String, _ path: String) -> String {
        let images = ["png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "webp", "bmp"]
        let bang = images.contains((name as NSString).pathExtension.lowercased()) ? "!" : ""
        return "\(bang)[\(name)](\(path))"
    }
}
