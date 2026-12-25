import Foundation

/// Ranks notes by their words and by meaning, keeping the index on disk up to date as it goes.
final class SearchEngine {
    // Ranking, tuned on small hand-written sets (see Tests/SearchTests.swift).
    /// Word-to-word likeness counts for most; the sentence model breaks ties.
    private let sentenceWeight: Float = 0.15
    /// Nothing below this is shown, so nonsense doesn't bring back notes.
    private let floor: Float = 0.32
    /// Nor anything far behind the best match.
    private let closeToBest: Float = 0.85
    private let mostByMeaning = 8
    /// Below this share of known words a chunk is probably not English.
    private let knownShare: Float = 0.4
    private let relatedFloor: Float = 0.5

    private let embedder: Embedder?
    private let file: URL
    private let lock = NSLock()
    private var index: VectorIndex
    private var loaded: Date?

    init(embedder: Embedder?, file: URL) {
        self.embedder = embedder
        self.file = file
        index = VectorIndex(model: embedder?.id ?? "")
    }

    /// The stored entries, for tests.
    var entries: [UUID: VectorIndex.Entry] { lock.withLock { index.notes } }

    // MARK: Index

    /// Brings the index in step with the notes. With `prune`, `notes` is the whole collection
    /// and anything else is dropped. Returns whether anything changed.
    @discardableResult
    func refresh(_ notes: [Note], prune: Bool) -> Bool {
        guard let embedder else { return false }
        lock.withLock { pickUp() }
        var changed = false
        for note in notes {
            let text = NoteSearch.text(of: note)
            let hash = VectorIndex.hash(text)
            if lock.withLock({ index.notes[note.id]?.hash }) == hash { continue }
            // One note at a time, so a search isn't kept waiting behind a whole rebuild.
            let entry = VectorIndex.Entry(hash: hash, chunks: VectorIndex.chunks(text).map { chunk($0, embedder) })
            lock.withLock { index.notes[note.id] = entry }
            changed = true
        }
        return lock.withLock {
            if prune {
                let keep = Set(notes.map(\.id))
                let count = index.notes.count
                index.notes = index.notes.filter { keep.contains($0.key) }
                changed = changed || count != index.notes.count
            }
            // Also write it back if the file has gone missing.
            if changed || loaded == nil || modified() == nil {
                index.save(to: file)
                loaded = modified()
            }
            return changed
        }
    }

    private func modified() -> Date? {
        try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
    }

    /// Reads the file if someone else has written it since. A damaged one is ignored and rebuilt.
    private func pickUp() {
        guard let date = modified(), date != loaded else { return }
        loaded = date
        guard let disk = VectorIndex.load(file, model: index.model) else { loaded = nil; return }
        index.notes.merge(disk.notes) { _, theirs in theirs } // hashes catch anything stale
    }

    private func chunk(_ text: String, _ embedder: Embedder) -> VectorIndex.Chunk {
        let words = VectorIndex.words(text)
        let known = words.filter { embedder.word($0) != nil }
        guard !known.isEmpty, Float(known.count) >= knownShare * Float(words.count) else {
            return VectorIndex.Chunk(words: words, vector: nil)
        }
        let vector = embedder.sentence(text).map { floats in floats.withUnsafeBufferPointer { Data(buffer: $0) } }
        return VectorIndex.Chunk(words: known, vector: vector)
    }

    // MARK: Search

    func search(_ query: String, in notes: [Note]) -> [Note] {
        let exact = NoteSearch.exact(query, in: notes)
        guard let embedder else { return exact }
        let wanted = VectorIndex.words(query).compactMap { embedder.word($0) }
        guard !wanted.isEmpty else { return exact }
        refresh(notes, prune: false)

        let sentence = embedder.sentence(query)
        let found = Set(exact.map(\.id))
        let entries = entries
        let scored: [(note: Note, score: Float)] = notes.compactMap { note in
            guard !found.contains(note.id), let entry = entries[note.id] else { return nil }
            let best = entry.chunks.map { score($0, wanted: wanted, sentence: sentence, embedder) }.max() ?? 0
            return best >= floor ? (note, best) : nil
        }.sorted { ($0.score, $0.note.updated) > ($1.score, $1.note.updated) }
        guard let top = scored.first?.score else { return exact }
        return exact + scored.prefix(mostByMeaning).filter { $0.score >= closeToBest * top }.map(\.note)
    }

    /// For each word asked for, its closest word in the chunk; plus how alike the two read as sentences.
    private func score(_ chunk: VectorIndex.Chunk, wanted: [[Float]], sentence: [Float]?, _ embedder: Embedder) -> Float {
        guard let stored = chunk.floats else { return 0 }
        let words = chunk.words.compactMap { embedder.word($0) }
        let byWord = wanted.map { want in words.map { dot(want, $0) }.max() ?? 0 }.reduce(0, +) / Float(wanted.count)
        let bySentence = sentence.map { dot($0, stored) } ?? byWord
        return (1 - sentenceWeight) * byWord + sentenceWeight * bySentence
    }

    // MARK: Related

    /// Ordinary words, whose average is what every note has in common. Taking it away leaves the topic.
    private static let ordinary = VectorIndex.words("""
        time person year way day man world life hand part child eye woman place work week case point government \
        company number group problem fact make know take see come think look want give use find tell ask feel try \
        leave call good first last long great little own other old right big high different small large early young \
        important few public bad same able today tomorrow morning buy list book water food house car phone money
        """)

    /// Up to `limit` notes that are really about the same thing, best first. Often none.
    /// Reads the index as it is; call `refresh` first.
    func related(to id: UUID, in notes: [Note], limit: Int = 3) -> [Note] {
        guard let embedder, let me = notes.first(where: { $0.id == id }) else { return [] }
        let entries = entries
        guard entries[id] != nil else { return [] }

        struct Profile { var words: Set<String>, meaning: [Float]?, sentence: [Float]? }
        func mean(_ vectors: [[Float]]) -> [Float]? {
            guard var sum = vectors.first else { return nil }
            for vector in vectors.dropFirst() { for i in sum.indices { sum[i] += vector[i] } }
            return normalized(sum)
        }
        var profiles: [UUID: Profile] = [:]
        var uses: [String: Int] = [:]
        for note in notes {
            guard let entry = entries[note.id] else { continue }
            let words = Set(entry.chunks.flatMap(\.words))
            for word in words { uses[word, default: 0] += 1 }
            let vectors = entry.chunks.contains { $0.vector != nil } ? words.compactMap { embedder.word($0) } : []
            profiles[note.id] = Profile(words: words,
                                        meaning: vectors.count >= 3 ? mean(vectors) : nil, // too little to go on
                                        sentence: mean(entry.chunks.compactMap(\.floats)))
        }
        guard let mine = profiles[id] else { return [] }

        // The average note, steadied by ordinary words while there are few notes.
        let meanings = profiles.values.compactMap(\.meaning)
        var background = mean(Self.ordinary.compactMap { embedder.word($0) })?.map { $0 * 10 }
        for meaning in meanings {
            if background == nil { background = meaning } else { for i in meaning.indices { background![i] += meaning[i] } }
        }
        let average = background.map { sum in sum.map { $0 / Float(meanings.count + 10) } }
        func topic(_ vector: [Float]) -> [Float] {
            average.flatMap { average in normalized(zip(vector, average).map { $0 - $1 }) } ?? vector
        }

        /// Rare words count for more.
        func weight(_ words: Set<String>) -> Float {
            words.reduce(0) { sum, word in
                let w = log(1 + Float(profiles.count) / Float(uses[word] ?? 1))
                return sum + w * w
            }
        }
        let myTags = Set(me.tags.map { $0.lowercased() })
        let myWeight = weight(mine.words)

        let scored: [(note: Note, score: Float)] = notes.compactMap { note in
            guard note.id != id, let other = profiles[note.id] else { return nil }
            var score: Float = 0
            if let a = mine.meaning, let b = other.meaning, let s = mine.sentence, let t = other.sentence {
                score += 0.5 * dot(s, t) + 0.5 * dot(topic(a), topic(b))
            }
            let shared = mine.words.intersection(other.words)
            if !shared.isEmpty { score += 0.5 * weight(shared) / (myWeight * weight(other.words)).squareRoot() }
            if !myTags.isDisjoint(with: note.tags.map { $0.lowercased() }) { score += 0.15 }
            return score >= relatedFloor ? (note, score) : nil
        }.sorted { ($0.score, $0.note.updated) > ($1.score, $1.note.updated) }
        return scored.prefix(limit).map(\.note)
    }
}
