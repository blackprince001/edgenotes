import NaturalLanguage
import XCTest
@testable import EdgeNotes

/// Knows a handful of words, each belonging to a topic. Words of one topic count as alike.
private final class FakeEmbedder: Embedder {
    let id: String
    private(set) var embedded: [String] = []

    private static let topics = [
        ["attention", "linear", "context", "cheaper", "transformer"],
        ["apples", "bread", "milk", "groceries", "shopping"],
        ["dentist", "crown", "tooth", "appointment"],
        ["passport", "charger", "flight", "trip"],
    ]

    init(id: String = "fake-1") { self.id = id }

    func word(_ word: String) -> [Float]? {
        guard let topic = Self.topics.firstIndex(where: { $0.contains(word) }),
              let place = Self.topics[topic].firstIndex(of: word) else { return nil }
        var vector = [Float](repeating: 0, count: 24)
        vector[topic] = 1
        vector[4 + topic * 5 + place] = 0.5 // its own direction, so two words are alike but not the same
        return normalized(vector)
    }

    func sentence(_ text: String) -> [Float]? {
        embedded.append(text)
        var sum = [Float](repeating: 0, count: 24)
        for vector in VectorIndex.words(text).compactMap(word) {
            for i in sum.indices { sum[i] += vector[i] }
        }
        return normalized(sum)
    }
}

final class SearchTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("index.plist") }

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func note(_ body: String, title: String = "", age: TimeInterval = 0, tags: [String] = []) -> Note {
        var note = Note(title: title, body: body, updated: Date(timeIntervalSinceNow: -age))
        note.tags = tags
        return note
    }

    private let attention = "linear attention trick for long context"

    // MARK: Ranking

    func testEmptyQueryIsEverythingNewestFirst() {
        let old = note("a", age: 100), new = note("b")
        XCTAssertEqual(SearchEngine(embedder: FakeEmbedder(), file: file).search("  ", in: [old, new]), [new, old])
    }

    func testExactWordsRankAboveMeaningEvenWhenOlder() {
        let exact = note("see the shopping list", age: 500)
        let close = note("apples bread milk")
        let title = note("milk", title: "Shopping", age: 900)
        let found = SearchEngine(embedder: FakeEmbedder(), file: file).search("shopping", in: [close, exact, title])
        XCTAssertEqual(found, [title, exact, close])
    }

    func testMeaningFindsWhatWordsMiss() {
        let notes = [note(attention), note("apples bread milk")]
        XCTAssertEqual(NoteSearch.exact("that idea about cheaper attention", in: notes), [])
        let found = SearchEngine(embedder: FakeEmbedder(), file: file).search("that idea about cheaper attention", in: notes)
        XCTAssertEqual(found, [notes[0]])
    }

    func testUnrelatedAndUnknownWordsReturnNothing() {
        let engine = SearchEngine(embedder: FakeEmbedder(), file: file)
        let notes = [note(attention)]
        XCTAssertEqual(engine.search("apples", in: notes), [])
        XCTAssertEqual(engine.search("zzzz blorp", in: notes), [])
    }

    func testTextTheModelMostlyDoesNotKnowIsOnlySearchedByWord() {
        let french = note("pense à acheter du pain et du milk demain matin")
        let engine = SearchEngine(embedder: FakeEmbedder(), file: file)
        XCTAssertEqual(engine.search("bread", in: [french]), [])
        XCTAssertEqual(engine.search("milk", in: [french]), [french])
    }

    func testWithoutAModelItIsWordSearch() {
        let notes = [note("apples bread milk")]
        let engine = SearchEngine(embedder: nil, file: file)
        XCTAssertEqual(engine.search("milk", in: notes), notes)
        XCTAssertEqual(engine.search("shopping", in: notes), [])
    }

    func testChecklistItemsAndTagsAreSearched() {
        var list = note("", tags: ["errand"])
        list.items = [ChecklistItem(text: "apples"), ChecklistItem(text: "bread")]
        let engine = SearchEngine(embedder: FakeEmbedder(), file: file)
        XCTAssertEqual(engine.search("errand", in: [list]), [list])
        XCTAssertEqual(engine.search("groceries", in: [list]), [list])
    }

    // MARK: Chunking

    func testShortNoteIsOneChunk() {
        XCTAssertEqual(VectorIndex.chunks("apples\nbread"), ["apples bread"])
        XCTAssertEqual(VectorIndex.chunks("  \n "), [])
    }

    func testLongNotesSplitBetweenLinesAndLoseNothing() {
        let lines = (0..<30).map { line in (0..<25).map { "w\(line)x\($0)" }.joined(separator: " ") }
        let chunks = VectorIndex.chunks(lines.joined(separator: "\n"))
        XCTAssertEqual(chunks.count, 15)
        XCTAssertEqual(chunks.joined(separator: " "), lines.joined(separator: " "))
    }

    func testOneEndlessLineIsCutAndCapped() {
        let chunks = VectorIndex.chunks(Array(repeating: "word", count: 10_000).joined(separator: " "))
        XCTAssertEqual(chunks.count, VectorIndex.maxChunks)
        XCTAssertTrue(chunks.allSatisfy { $0.split(separator: " ").count == VectorIndex.chunkWords })
    }

    func testMeaningIsFoundDeepInALongNote() {
        let filler = (0..<200).map { _ in "apples bread milk" }.joined(separator: "\n")
        let long = note(filler + "\n" + Array(repeating: attention, count: 12).joined(separator: "\n"))
        let engine = SearchEngine(embedder: FakeEmbedder(), file: file)
        XCTAssertEqual(engine.search("transformer", in: [long]), [long])
    }

    // MARK: Index

    func testIndexIsReusedAcrossProcesses() {
        let notes = [note(attention), note("apples bread")]
        SearchEngine(embedder: FakeEmbedder(), file: file).refresh(notes, prune: true)
        let embedder = FakeEmbedder()
        let second = SearchEngine(embedder: embedder, file: file)
        XCTAssertFalse(second.refresh(notes, prune: true))
        XCTAssertEqual(embedder.embedded, [])
        XCTAssertEqual(second.entries.count, 2)
    }

    func testOnlyChangedNotesAreEmbeddedAgainAndDeletedOnesDropped() {
        var notes = [note(attention), note("apples bread"), note("dentist crown")]
        let embedder = FakeEmbedder()
        let engine = SearchEngine(embedder: embedder, file: file)
        engine.refresh(notes, prune: true)
        XCTAssertEqual(embedder.embedded.count, 3)
        notes[1].body = "apples bread milk"
        notes[0].color = 3 // not part of the text, so nothing to redo
        let gone = notes.removeLast().id
        XCTAssertTrue(engine.refresh(notes, prune: true))
        XCTAssertEqual(embedder.embedded.count, 4)
        XCTAssertNil(engine.entries[gone])
        XCTAssertNil(VectorIndex.load(file, model: embedder.id)?.notes[gone])
    }

    func testSearchingSomeNotesKeepsTheRest() {
        let notes = [note(attention), note("apples bread")]
        let engine = SearchEngine(embedder: FakeEmbedder(), file: file)
        engine.refresh(notes, prune: true)
        _ = engine.search("milk", in: [notes[1]])
        XCTAssertEqual(engine.entries.count, 2)
    }

    func testMissingAndDamagedIndexesAreRebuilt() throws {
        let notes = [note(attention)]
        let engine = SearchEngine(embedder: FakeEmbedder(), file: file)
        engine.refresh(notes, prune: true)
        try FileManager.default.removeItem(at: file)
        engine.refresh(notes, prune: true)
        XCTAssertEqual(VectorIndex.load(file, model: "fake-1")?.notes.count, 1)

        try Data("not a plist".utf8).write(to: file)
        XCTAssertNil(VectorIndex.load(file, model: "fake-1"))
        let fresh = SearchEngine(embedder: FakeEmbedder(), file: file)
        XCTAssertEqual(fresh.search("transformer", in: notes), notes)
        XCTAssertEqual(VectorIndex.load(file, model: "fake-1")?.notes.count, 1)
    }

    func testAnotherModelOrVersionStartsOver() throws {
        SearchEngine(embedder: FakeEmbedder(), file: file).refresh([note(attention)], prune: true)
        XCTAssertNil(VectorIndex.load(file, model: "fake-2"))
        var old = try XCTUnwrap(VectorIndex.load(file, model: "fake-1"))
        old.version = VectorIndex.version - 1
        old.save(to: file)
        XCTAssertNil(VectorIndex.load(file, model: "fake-1"))
    }

    // MARK: Related

    func testRelatedNotesShareATopicAndOthersAreLeftOut() {
        let a = note("apples bread milk"), b = note("shopping: milk and bread"), c = note("dentist crown tooth")
        let engine = SearchEngine(embedder: FakeEmbedder(), file: file)
        engine.refresh([a, b, c], prune: true)
        XCTAssertEqual(engine.related(to: a.id, in: [a, b, c]), [b])
        XCTAssertEqual(engine.related(to: c.id, in: [a, b, c]), [])
    }

    func testRelatedIsAtMostThree() {
        let notes = (0..<6).map { _ in note("apples bread milk") }
        let engine = SearchEngine(embedder: FakeEmbedder(), file: file)
        engine.refresh(notes, prune: true)
        let related = engine.related(to: notes[0].id, in: notes)
        XCTAssertEqual(related.count, 3)
        XCTAssertFalse(related.contains(notes[0]))
    }

    // MARK: All Notes

    func testFilterAndTag() {
        var archived = note("a", tags: ["x"])
        archived.archived = true
        let deck = note("b")
        XCTAssertEqual(NoteFilter.all.apply([archived, deck], tag: nil), [archived, deck])
        XCTAssertEqual(NoteFilter.deck.apply([archived, deck], tag: nil), [deck])
        XCTAssertEqual(NoteFilter.archived.apply([archived, deck], tag: nil), [archived])
        XCTAssertEqual(NoteFilter.all.apply([archived, deck], tag: "x"), [archived])
    }

    func testSnippetShowsTheMatchingLineAndNotTheTitleTwice() {
        let untitled = note("first line\nsecond line has milk")
        XCTAssertEqual(noteSnippet(untitled, query: ""), "second line has milk")
        XCTAssertEqual(noteSnippet(untitled, query: "first"), "first line")
        XCTAssertEqual(noteSnippet(note("only line", title: "T"), query: ""), "only line")
    }

    // MARK: Apple's model

    /// The ranking the app really ships with, on a small set of everyday notes.
    func testAppleEmbeddingsFindNotesByMeaning() throws {
        guard let embedder = AppleEmbedder() else { throw XCTSkip("No embeddings on this Mac") }
        let engine = SearchEngine(embedder: embedder, file: file)
        let notes = sampleNotes.map { note($0) }
        func first(_ query: String) -> String? { engine.search(query, in: notes).first?.body }

        XCTAssertEqual(first("that idea about cheaper attention"), attention)
        XCTAssertEqual(first("tooth appointment"), "call the dentist tuesday about the crown")
        XCTAssertEqual(first("internet login"), "guest network password is on the fridge")
        XCTAssertEqual(first("exercise schedule"), "5k training plan: intervals on wednesday, long run sunday")
        XCTAssertEqual(first("gardening"), "water the monstera and repot the basil")
        for nonsense in ["xqzv blorp", "asdfgh", "medieval castle siege", "mortgage of dragons"] {
            XCTAssertEqual(engine.search(nonsense, in: notes), [], nonsense)
        }
    }

    func testOtherLanguagesFallBackToWords() throws {
        guard let embedder = AppleEmbedder() else { throw XCTSkip("No embeddings on this Mac") }
        let engine = SearchEngine(embedder: embedder, file: file)
        let german = note("Zahnarzt am Dienstag anrufen wegen der Krone")
        XCTAssertEqual(engine.search("tooth appointment", in: [german]), [])
        XCTAssertEqual(engine.search("zahnarzt", in: [german]), [german])
        XCTAssertNil(engine.entries[german.id]?.chunks.first?.vector)
    }

    private var sampleNotes: [String] {
        [
            attention,
            "apples\n4x banana\noat milk\nbread",
            "passport\ncharger\nrain jacket\ncontact lenses",
            "call the dentist tuesday about the crown",
            "rent is due on the 3rd, transfer from savings",
            "blocked on CI runner, ask Sam for access",
            "she mentioned wanting a ceramic teapot",
            "5k training plan: intervals on wednesday, long run sunday",
            "guest network password is on the fridge",
            "The Making of the Atomic Bomb, Seeing Like a State",
            "crash when the deck is dragged to the second monitor",
            "blend tomatoes and scotch bonnet, parboil rice, steam with bay leaf",
            "flight to Accra lands 6am, book airport pickup",
            "open with the failure story, then the latency graphs",
            "cancel the unused streaming subscriptions",
            "water the monstera and repot the basil",
            "cache the key value tensors so decoding does not recompute them",
            "MOT expires in March, garage on Elm Street",
            "app that turns voice memos into tidy bullet points",
            "questions for the candidate: debugging approach, code review style",
        ]
    }

    // MARK: Speed

    /// EDGENOTES_PERF=1 swift test -c release -Xswiftc -enable-testing --filter testSpeed
    func testSpeedOverFiveHundredNotes() throws {
        guard ProcessInfo.processInfo.environment["EDGENOTES_PERF"] != nil else { throw XCTSkip("Set EDGENOTES_PERF=1") }
        // Real collections use thousands of different words, which is what costs time.
        let model = try XCTUnwrap(NLEmbedding.wordEmbedding(for: .english))
        var seen = Set<String>(), queue = ["time", "house", "code", "food", "travel", "music", "money"]
        while seen.count < 8000, !queue.isEmpty {
            for (near, _) in model.neighbors(for: queue.removeFirst(), maximumCount: 20) where seen.insert(near).inserted {
                queue.append(near)
            }
        }
        let vocabulary = Array(seen)
        var random = SystemRandomNumberGenerator()
        let notes = (0..<500).map { i in
            let length = i % 10 == 0 ? 400 : 40
            return note((0..<length).map { _ in vocabulary.randomElement(using: &random)! }.joined(separator: " "))
        }
        func time(_ label: String, _ work: () -> Void) {
            let start = Date()
            work()
            print(String(format: "PERF %@: %.0f ms", label, Date().timeIntervalSince(start) * 1000))
        }
        var engine: SearchEngine!
        time("first index of 500 notes") {
            engine = SearchEngine(embedder: AppleEmbedder(), file: file)
            engine.refresh(notes, prune: true)
        }
        let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0
        print("PERF index \(size / 1024) KB, \(engine.entries.values.reduce(0) { $0 + $1.chunks.count }) chunks, "
              + "\(vocabulary.count) words")
        // The words are already in the system's memory here; a really new process is slower.
        time("new engine: load model and index, one query") {
            _ = SearchEngine(embedder: AppleEmbedder(), file: file).search("cheaper attention for long context", in: notes)
        }
        for query in ["cheaper attention", "dentist", "monthly bills and saving money", "xqzv"] {
            time("warm query '\(query)'") { _ = engine.search(query, in: notes) }
        }
        time("related notes") { _ = engine.related(to: notes[0].id, in: notes) }
    }
}
