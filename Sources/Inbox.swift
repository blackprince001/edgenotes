import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Turns files dropped into `<notes folder>/Inbox/` into notes, so an iPhone Shortcut
/// only has to save a file.
final class Inbox {
    let store: Store
    private let queue = DispatchQueue(label: "work.pkab.edgenotes.inbox", qos: .utility)
    private var scanner = InboxScanner() // only touched on `queue`
    private var busy = false
    private var timer: Timer?

    init(store: Store) { self.store = store }

    /// Looks every two seconds. A timer also notices files that are still growing, a folder
    /// that appears later and a changed notes folder, which a folder watcher would miss.
    func start() {
        let timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.scan() }
        timer.tolerance = 0.5
        self.timer = timer
    }

    private func scan() {
        guard !busy else { return }
        busy = true
        let folder = store.folder
        queue.async { [weak self] in
            guard let self else { return }
            for file in scanner.ready(in: folder) {
                do {
                    _ = try InboxImport.run(file, into: folder) { note in
                        DispatchQueue.main.sync { self.insert(note, expecting: folder) }
                    }
                } catch {
                    NSLog("EdgeNotes: could not import \(file.lastPathComponent): \(error)")
                }
            }
            DispatchQueue.main.async { self.busy = false }
        }
    }

    private func insert(_ note: Note, expecting folder: URL) {
        let file = folder.appendingPathComponent(NoteFile.name(for: note.id))
        guard store.folder == folder, !FileManager.default.fileExists(atPath: file.path) else { return }
        if store.note(note.id) == nil { store.insert(note) } else { store.save() } // a write failed last time
    }
}

/// Picks the files in the Inbox that have finished arriving.
struct InboxScanner {
    private struct Stamp: Equatable { var size: Int; var changed: Date }
    private var seen: [URL: Stamp] = [:]

    static func directory(in folder: URL) -> URL { folder.appendingPathComponent("Inbox", isDirectory: true) }

    /// A file is ready once its size and date are the same two scans running.
    mutating func ready(in folder: URL) -> [URL] {
        let fm = FileManager.default
        let inbox = Self.directory(in: folder)
        var isDirectory: ObjCBool = false
        if (try? fm.attributesOfItem(atPath: inbox.path)) == nil {
            // Made for the Shortcut to save into, but never a notes folder that isn't there.
            if fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                try? fm.createDirectory(at: inbox, withIntermediateDirectories: false)
            }
        }
        // The attributes of a link describe the link, so a linked Inbox is never followed.
        let type = (try? fm.attributesOfItem(atPath: inbox.path))?[.type] as? FileAttributeType
        guard type == .typeDirectory, let names = try? fm.contentsOfDirectory(atPath: inbox.path) else { return [] }

        var now: [URL: Stamp] = [:]
        var ready: [URL] = []
        for name in names.sorted() {
            let file = inbox.appendingPathComponent(name)
            if name.hasPrefix(".") {
                // iCloud's placeholder for a file it hasn't downloaded yet.
                if name.hasSuffix(".icloud") {
                    let real = String(name.dropFirst().dropLast(".icloud".count))
                    try? fm.startDownloadingUbiquitousItem(at: inbox.appendingPathComponent(real))
                }
                continue
            }
            guard InboxImport.kind(of: file) != nil,
                  let attributes = try? fm.attributesOfItem(atPath: file.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? Int, size > 0,
                  let changed = attributes[.modificationDate] as? Date else { continue }
            let stamp = Stamp(size: size, changed: changed)
            now[file] = stamp
            if seen[file] == stamp { ready.append(file) }
        }
        seen = now
        return ready
    }
}

/// Makes one Inbox file into one note.
enum InboxImport {
    enum Kind { case text, image, audio }

    static let maxTextBytes = 1024 * 1024
    static let maxTitle = 60

    static func kind(of file: URL) -> Kind? {
        let ext = file.pathExtension.lowercased()
        if ["txt", "md", "markdown"].contains(ext) { return .text }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .image) { return .image }
        return type.conforms(to: .audio) ? .audio : nil
    }

    /// The same file gives the same ID on every Mac, so two Macs make one note, not two.
    static func id(name: String, data: Data) -> UUID {
        var hash = SHA256()
        hash.update(data: Data(name.precomposedStringWithCanonicalMapping.utf8))
        hash.update(data: Data([0]))
        hash.update(data: data)
        var b = Array(hash.finalize().prefix(16))
        b[6] = b[6] & 0x0F | 0x80 // UUID version 8: our own bits
        b[8] = b[8] & 0x3F | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    /// A short first line is the title. Otherwise the whole text is the body.
    static func split(_ text: String) -> (title: String, body: String) {
        let text = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let first = lines.first.map { String($0.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces) } ?? ""
        guard !first.isEmpty, first.count <= maxTitle else { return ("", text) }
        let rest = lines.count > 1 ? String(lines[1]).trimmingCharacters(in: .newlines) : ""
        return (first, rest)
    }

    /// Writes the note and attachment, reads both back, and only then deletes the original.
    /// `insert` writes the note. Returns false to try again later.
    static func run(_ file: URL, into folder: URL, insert: (Note) -> Void) throws -> Bool {
        let fm = FileManager.default
        guard let kind = kind(of: file), let data = read(file), !data.isEmpty else { return false }
        let id = id(name: file.lastPathComponent, data: data)
        let noteFile = folder.appendingPathComponent(NoteFile.name(for: id))
        // Another Mac already made it and it hasn't downloaded yet.
        if fm.fileExists(atPath: folder.appendingPathComponent(".\(noteFile.lastPathComponent).icloud").path) {
            try? fm.startDownloadingUbiquitousItem(at: noteFile)
            return false
        }

        var text: String?
        if kind == .text {
            if data.count <= maxTextBytes {
                text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
                if text == nil { return false } // not text we can read, so it stays put
            } // else too long for a note, so it goes in as an attachment
        }

        var parts: (title: String, body: String)
        var attachment: URL?
        if let text {
            parts = split(text)
            if parts.title.isEmpty, parts.body.isEmpty { return false }
        } else {
            let name = AttachmentLink.safeName(file.lastPathComponent)
            let path = try keep(data, named: name, for: id, in: folder)
            attachment = folder.appendingPathComponent(path)
            let title = kind == .image ? "Photo" : kind == .audio ? "Recording" : name
            parts = (title, AttachmentLink.markdown(name, path))
        }

        if !fm.fileExists(atPath: noteFile.path) {
            // The file's date, not now, so every Mac writes the same note.
            let date = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date ?? Date()
            insert(Note(id: id, title: parts.title, body: parts.body, color: Int(id.uuid.0) % palette.count,
                        updated: date, created: date))
        }

        guard let written = try? String(contentsOf: noteFile, encoding: .utf8), NoteFile.decode(written)?.id == id,
              attachment.map({ (try? Data(contentsOf: $0)) == data }) ?? true,
              read(file) == data else { return false }
        try fm.removeItem(at: file)
        return true
    }

    /// Reuses the copy a half-finished import left behind.
    private static func keep(_ data: Data, named name: String, for id: UUID, in folder: URL) throws -> String {
        let dir = Attachments.directory(for: id, in: folder)
        for existing in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        where (try? Data(contentsOf: dir.appendingPathComponent(existing))) == data {
            return "attachments/\(id.uuidString)/\(existing)"
        }
        return try Attachments.save(data, named: name, for: id, in: folder)
    }

    /// Refuses links, even ones swapped in after the scan.
    private static func read(_ file: URL) -> Data? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= Handoff.maxFileBytes * 2 else { return nil }
        return try? handle.readToEnd()
    }
}
