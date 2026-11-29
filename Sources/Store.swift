import AppKit
import SwiftUI

/// Holds the notes and keeps them in step with a folder of Markdown files.
///
/// The folder is iCloud Drive by default, so every Mac signed in to the same
/// Apple ID sees the same notes, and the files open in the Files app on an iPhone.
/// Changes made on another device show up here when iCloud downloads them.
final class Store: ObservableObject {
    @Published var notes: [Note] = []
    @Published var expanded = false
    @Published var openID: UUID?
    /// Card under the pointer; it lifts out a little.
    @Published var hoveredID: UUID?
    /// Card whose note is out of the deck; the note window stands in for it.
    @Published var hiddenCardID: UUID?
    /// Which edge the deck is on, and how far down it hangs (a fraction of the screen height).
    @Published var edge = Edge(rawValue: UserDefaults.standard.string(forKey: "deckEdge") ?? "") ?? .right {
        didSet { UserDefaults.standard.set(edge.rawValue, forKey: "deckEdge") }
    }
    @Published var deckTop = UserDefaults.standard.object(forKey: "deckTop") as? Double ?? 0.14 {
        didSet { UserDefaults.standard.set(deckTop, forKey: "deckTop") }
    }
    /// True while the deck is being dragged to a new place.
    @Published var dragging = false

    @Published private(set) var folder: URL

    /// Notes changed here but not yet written.
    private var dirty = Set<UUID>()
    /// Notes known to have a file. One missing from disk was deleted on another device.
    private var onDisk = Set<UUID>()
    private var pending: DispatchWorkItem?
    private var watcher: DispatchSourceFileSystemObject?
    private var rescan: DispatchWorkItem?

    static var iCloudFolder: URL? {
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: drive.path) else { return nil }
        return drive.appendingPathComponent("EdgeNotes", isDirectory: true)
    }

    static var localFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EdgeNotes/Notes", isDirectory: true)
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "notesFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
        folder = saved ?? Store.iCloudFolder ?? Store.localFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        importOldFile()
        reload()
        watch()
    }

    var active: [Note] { notes.filter { !$0.archived } }
    var archived: [Note] { notes.filter { $0.archived } }

    func note(_ id: UUID) -> Note? { notes.first { $0.id == id } }

    // MARK: Changes

    func add(checklist: Bool = false) -> Note {
        let note = Note(color: notes.count % palette.count,
                        fontSize: UserDefaults.standard.object(forKey: "defaultFontSize") as? Double,
                        items: checklist ? [ChecklistItem()] : nil)
        notes.append(note)
        return note // written once it has some text
    }

    func update(_ id: UUID, _ change: (inout Note) -> Void) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        change(&notes[i])
        notes[i].updated = Date()
        dirty.insert(id)
        scheduleSave()
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        dirty.remove(id)
        onDisk.remove(id)
        try? FileManager.default.removeItem(at: url(for: id))
    }

    // MARK: Writing

    private func url(for id: UUID) -> URL { folder.appendingPathComponent(NoteFile.name(for: id)) }

    /// Writes 250 ms after the last change.
    private func scheduleSave() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Writes only the notes that changed. Empty notes are never written.
    func save() {
        pending?.cancel()
        for id in Array(dirty) {
            guard let note = note(id) else {
                dirty.remove(id)
                continue
            }
            if note.isEmpty {
                if onDisk.contains(id) {
                    try? FileManager.default.removeItem(at: url(for: id))
                    onDisk.remove(id)
                }
                dirty.remove(id)
                continue
            }
            do {
                try NoteFile.encode(note).write(to: url(for: id), atomically: true, encoding: .utf8)
                onDisk.insert(id)
                dirty.remove(id)
            } catch {
                NSLog("EdgeNotes: could not save \(id): \(error)")
            }
        }
    }

    // MARK: Reading

    /// Merges the folder into memory. The newer copy of each note wins.
    func reload() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        var found: [UUID: Note] = [:]
        for name in names {
            // iCloud keeps files it hasn't downloaded yet as ".<name>.icloud" placeholders.
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let real = String(name.dropFirst().dropLast(".icloud".count))
                try? fm.startDownloadingUbiquitousItem(at: folder.appendingPathComponent(real))
                continue
            }
            guard name.hasSuffix(".\(NoteFile.fileExtension)"),
                  let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8),
                  let note = NoteFile.decode(text) else { continue }
            found[note.id] = note
        }

        var merged: [Note] = []
        for var note in notes {
            if let disk = found.removeValue(forKey: note.id) {
                if !dirty.contains(note.id), disk.updated > note.updated { note = disk }
                onDisk.insert(note.id)
                merged.append(note)
            } else if onDisk.contains(note.id), !dirty.contains(note.id), note.id != openID {
                onDisk.remove(note.id) // deleted on another device
            } else {
                merged.append(note) // not written yet
            }
        }
        for note in found.values.sorted(by: { $0.updated < $1.updated }) {
            onDisk.insert(note.id)
            merged.append(note)
        }
        if merged != notes { notes = merged }
    }

    /// Rescans whenever a file in the folder is added, replaced or removed.
    private func watch() {
        watcher?.cancel()
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.rescan?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.reload() }
            self.rescan = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    /// Points the app at a different folder. Notes already here are copied across.
    func move(to newFolder: URL) {
        guard newFolder.standardizedFileURL != folder.standardizedFileURL else { return }
        save()
        folder = newFolder
        UserDefaults.standard.set(newFolder.path, forKey: "notesFolder")
        try? FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
        onDisk.removeAll()
        reload()
        dirty.formUnion(notes.map(\.id))
        save()
        watch()
    }

    /// Brings notes over from the single notes.json file used before folders.
    private func importOldFile() {
        let old = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EdgeNotes/notes.json")
        guard let data = try? Data(contentsOf: old) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let imported = try? decoder.decode([Note].self, from: data) else { return }
        for var note in imported where !note.isEmpty {
            note.archived = false // ⌘↩ used to archive by mistake; bring those notes back
            try? NoteFile.encode(note).write(to: url(for: note.id), atomically: true, encoding: .utf8)
        }
        try? FileManager.default.moveItem(at: old, to: old.appendingPathExtension("imported"))
    }
}
