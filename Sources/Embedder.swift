import Foundation
import NaturalLanguage

/// Turns text into unit-length vectors whose dot product says how alike two pieces of text are.
protocol Embedder {
    /// Changes when the model changes, so stored vectors are thrown away.
    var id: String { get }
    /// nil for a word the model doesn't know.
    func word(_ word: String) -> [Float]?
    func sentence(_ text: String) -> [Float]?
}

/// Apple's on-device English embeddings. They ship with macOS, so nothing is ever downloaded.
///
/// NLContextualEmbedding (macOS 14) was measured too and not used: mean-pooled, its scores for
/// nonsense queries overlap those for good ones, so there is no floor to set, and it may need
/// an asset download.
final class AppleEmbedder: Embedder {
    private let words: NLEmbedding
    private let sentences: NLEmbedding
    private let lock = NSLock()
    private var cache: [String: [Float]?] = [:]
    let id: String

    init?() {
        guard let words = NLEmbedding.wordEmbedding(for: .english),
              let sentences = NLEmbedding.sentenceEmbedding(for: .english) else { return nil }
        self.words = words
        self.sentences = sentences
        id = "apple-en-\(words.revision)-\(sentences.revision)"
    }

    func word(_ word: String) -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        if let known = cache[word] { return known }
        let vector = words.vector(for: word).flatMap(unit)
        cache[word] = vector
        return vector
    }

    func sentence(_ text: String) -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        return sentences.vector(for: text.lowercased()).flatMap(unit)
    }

    private func unit(_ vector: [Double]) -> [Float]? {
        normalized(vector.map(Float.init))
    }
}

func normalized(_ vector: [Float]) -> [Float]? {
    let length = dot(vector, vector).squareRoot()
    return length > 0 ? vector.map { $0 / length } : nil
}

func dot(_ a: [Float], _ b: [Float]) -> Float {
    var sum: Float = 0
    for i in 0..<min(a.count, b.count) { sum += a[i] * b[i] }
    return sum
}
