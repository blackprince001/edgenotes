import Foundation

/// Files that belong to a note, kept in `attachments/<note id>/` beside the notes so they sync together.
/// Notes link to them with relative Markdown paths.
enum Attachments {
    private static func root(_ folder: URL) -> URL { folder.appendingPathComponent("attachments", isDirectory: true) }

    static func directory(for id: UUID, in folder: URL) -> URL {
        root(folder).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Saves data under a free name and returns its path relative to the notes folder.
    static func save(_ data: Data, named name: String, for id: UUID, in folder: URL) throws -> String {
        let fm = FileManager.default
        let dir = directory(for: id, in: folder)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = (name as NSString).lastPathComponent
        let stem = (safe as NSString).deletingPathExtension, ext = (safe as NSString).pathExtension
        var file = dir.appendingPathComponent(safe), n = 2
        while fm.fileExists(atPath: file.path) {
            file = dir.appendingPathComponent(ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)")
            n += 1
        }
        try data.write(to: file, options: .atomic)
        return "attachments/\(id.uuidString)/\(file.lastPathComponent)"
    }

    static func remove(for id: UUID, in folder: URL) {
        try? FileManager.default.removeItem(at: directory(for: id, in: folder))
    }

    /// Copies every note's attachments to a new notes folder, leaving files already there alone.
    static func copyAll(from old: URL, to new: URL) {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: root(old), includingPropertiesForKeys: nil) else { return }
        try? fm.createDirectory(at: root(new), withIntermediateDirectories: true)
        for dir in dirs { try? fm.copyItem(at: dir, to: root(new).appendingPathComponent(dir.lastPathComponent)) }
    }
}
