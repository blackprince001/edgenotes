import Foundation

/// Reads and writes note files directly, for the `note` command and the MCP server, which run without `Store`.
/// It only ever touches regular files directly inside `url`; symlinks are ignored.
struct NoteFolder {
    var url = NotesFolder.current

    /// Far beyond any real note; keeps a stray huge file out of memory.
    static let maxBytes = 5_000_000

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// Every note on this Mac, and how many iCloud hasn't downloaded yet (those are asked for).
    func all() throws -> (notes: [Note], waiting: Int) {
        var found: [UUID: (note: Note, file: URL)] = [:]
        var waiting = 0
        for name in try names() {
            if name.hasPrefix("."), name.hasSuffix(".\(NoteFile.fileExtension).icloud") {
                download(String(name.dropFirst().dropLast(".icloud".count)))
                waiting += 1
                continue
            }
            let file = url.appendingPathComponent(name)
            guard name.hasSuffix(".\(NoteFile.fileExtension)"), let note = read(file) else { continue }
            // A sync conflict can leave two files for one note: the one named after it wins.
            if found[note.id] == nil || name == NoteFile.name(for: note.id) { found[note.id] = (note, file) }
        }
        return (found.values.map(\.note), waiting)
    }

    func note(_ id: UUID) throws -> Note { try find(id).note }

    /// Writes a new note. Colours take turns, as they do on the deck.
    @discardableResult
    func add(title: String = "", body: String, color: Int? = nil) throws -> Note {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let count = try names().filter { $0.hasSuffix(".\(NoteFile.fileExtension)") }.count
        let note = Note(title: oneLine(title), body: body, color: color ?? count % palette.count)
        guard !note.isEmpty else { throw Failure("Nothing to save: the note is empty.") }
        try write(note, to: url.appendingPathComponent(NoteFile.name(for: note.id)))
        return note
    }

    /// Reads the note afresh, applies `change` and writes it back. Nothing is written if nothing changed.
    @discardableResult
    func update(_ id: UUID, _ change: (inout Note) -> Void) throws -> Note {
        let (old, file) = try find(id)
        var note = old
        change(&note)
        note.title = note.title == old.title ? old.title : oneLine(note.title)
        // Checklist items get new ids on every read, so compare what would be saved.
        guard NoteFile.encode(note) != NoteFile.encode(old) else { return old }
        guard !note.isEmpty else { throw Failure("That would leave the note empty. Archive it instead.") }
        // The app keeps whichever copy is newer, so this has to be later even if clocks disagree.
        note.updated = max(Date(), old.updated.addingTimeInterval(0.01))
        try write(note, to: file)
        return note
    }

    // MARK: Files

    private func names() throws -> [String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: url.path)
    }

    private func find(_ id: UUID) throws -> (note: Note, file: URL) {
        let name = NoteFile.name(for: id)
        let file = url.appendingPathComponent(name)
        if let note = read(file), note.id == id { return (note, file) }
        if FileManager.default.fileExists(atPath: url.appendingPathComponent(".\(name).icloud").path) {
            download(name)
            throw Failure("That note is still in iCloud. A download has been requested; try again in a moment.")
        }
        // Someone may have renamed the file.
        for other in try names() where other.hasSuffix(".\(NoteFile.fileExtension)") {
            let file = url.appendingPathComponent(other)
            if let note = read(file), note.id == id { return (note, file) }
        }
        throw Failure("No note has the id \(id.uuidString). Use search_notes or list_notes to find the right id.")
    }

    /// Nil for anything that isn't a readable note. O_NOFOLLOW refuses symlinks; O_NONBLOCK never waits on a pipe.
    private func read(_ file: URL) -> Note? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= Self.maxBytes,
              let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
        return NoteFile.decode(text)
    }

    private func write(_ note: Note, to file: URL) throws {
        var info = stat()
        if lstat(file.path, &info) == 0, info.st_mode & S_IFMT != S_IFREG {
            throw Failure("\(file.lastPathComponent) isn't a regular file, so it was left alone.")
        }
        let text = NoteFile.encode(note)
        // Never write something the app couldn't read back.
        guard text.utf8.count <= Self.maxBytes else { throw Failure("The note is too long.") }
        guard NoteFile.decode(text)?.id == note.id else { throw Failure("This text can't be saved as a note.") }
        try Data(text.utf8).write(to: file, options: .atomic)
    }

    private func download(_ name: String) {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url.appendingPathComponent(name))
    }

    /// A title is one header line.
    private func oneLine(_ title: String) -> String {
        title.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}
