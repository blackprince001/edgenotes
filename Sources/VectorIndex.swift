import CryptoKit
import Foundation

/// What is remembered about each note so that a search needn't embed it again.
/// It can always be rebuilt from the notes, so it lives in Caches on each Mac and is never synced.
struct VectorIndex: Codable, Equatable {
    /// Bump when chunking or the stored shape changes.
    static let version = 1

    struct Chunk: Codable, Equatable {
        /// The words that carry meaning, each once.
        var words: [String]
        /// The chunk's sentence vector, as raw floats.
        var vector: Data?

        var floats: [Float]? { vector.map { data in data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } } }
    }

    struct Entry: Codable, Equatable {
        var hash: String
        var chunks: [Chunk]
    }

    var version = VectorIndex.version
    var model: String
    var notes: [UUID: Entry] = [:]

    static var defaultFile: URL {
        // A development copy keeps its index apart from the real one.
        if let sandbox = NotesFolder.sandbox {
            let name = "edgenotes-search-\(hash(sandbox.standardizedFileURL.path).prefix(16))"
            return FileManager.default.temporaryDirectory.appendingPathComponent("\(name).plist")
        }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(NotesFolder.appID)/search-index.plist")
    }

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// nil if missing, damaged, or made by another version or model.
    static func load(_ file: URL, model: String) -> VectorIndex? {
        guard let data = try? Data(contentsOf: file),
              let index = try? PropertyListDecoder().decode(VectorIndex.self, from: data),
              index.version == version, index.model == model else { return nil }
        return index
    }

    /// Atomic, because the app and the MCP server may both be at it.
    func save(to file: URL) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(self).write(to: file, options: .atomic)
        } catch {
            NSLog("EdgeNotes: could not save the search index: \(error)")
        }
    }

    // MARK: Chunking

    static let chunkWords = 60
    /// Past this a note is still found by its exact words, just not by meaning.
    static let maxChunks = 50

    /// Splits text into runs of about `chunkWords` words, breaking between lines where it can.
    static func chunks(_ text: String) -> [String] {
        var chunks: [String] = []
        var current: [Substring] = []
        func flush() {
            if !current.isEmpty { chunks.append(current.joined(separator: " ")) }
            current = []
        }
        for line in text.split(whereSeparator: \.isNewline) {
            var rest = line.split(whereSeparator: \.isWhitespace)[...]
            if current.count + rest.count > chunkWords { flush() }
            while rest.count > chunkWords {
                chunks.append(rest.prefix(chunkWords).joined(separator: " "))
                rest = rest.dropFirst(chunkWords)
            }
            current += rest
        }
        flush()
        return Array(chunks.prefix(maxChunks))
    }

    /// Words that say little on their own.
    private static let stopwords: Set<String> = Set("""
        a an and are as at be been but by can did do does for from had has have he her him his how i if in into is it its \
        me my not of on one or our out she should so some than that the their them then there these they thing things \
        this those to too us was we were what when where which who why will with would you your about after before \
        just also get got need needs next new more most very
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func words(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count > 1 && $0.contains(where: \.isLetter) && !stopwords.contains($0) && seen.insert($0).inserted }
    }
}
