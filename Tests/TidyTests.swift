import XCTest
@testable import EdgeNotes

final class TidyTests: XCTestCase {
    func testSuggestionsFillOnlyWhatIsEmptyAndUndoStaysUndone() {
        var note = Note(title: "Mine", body: "text")
        Tidy.apply(title: "Theirs", tags: ["a", "b"], to: &note)
        XCTAssertEqual(note.title, "Mine")
        XCTAssertEqual(Tidy.suggestedTags(note), ["a", "b"])
        note.tags.append("own")
        Tidy.undoTags(&note)
        XCTAssertEqual(note.tags, ["own"])
        note.tags = []
        Tidy.apply(title: nil, tags: ["a"], to: &note)
        XCTAssertEqual(note.tags, [])
    }

    func testEditingTheTitleClearsTheMarkAndMarksSync() throws {
        var note = Note(body: "text")
        Tidy.apply(title: "Eval: seed 3", tags: ["eval"], to: &note)
        var back = try XCTUnwrap(NoteFile.decode(NoteFile.encode(note)))
        XCTAssertTrue(Tidy.titleWasSuggested(back))
        XCTAssertEqual(Tidy.suggestedTags(back), ["eval"])
        back.title = "Eval: seed 4"
        XCTAssertFalse(Tidy.titleWasSuggested(back))
        Tidy.undoTitle(&back)
        XCTAssertEqual(back.title, "Eval: seed 4")
    }

    func testAddedBlocksGoUnderTheLinkAndCanBeUndone() {
        let body = "see https://example.com/a\nand more"
        var note = Note(body: body)
        let link = Tidy.newLinks(note)[0]
        Tidy.addDetails(LinkDetails(title: "T", lines: ["T", Tidy.blockEnd]), for: link, to: &note)
        XCTAssertEqual(note.body, "see https://example.com/a\n[added by EdgeNotes]\nT\n(end of added text)\n[end of added text]\nand more")
        XCTAssertEqual(Tidy.userText(note), body)
        XCTAssertEqual(Tidy.contentHash(note), Tidy.contentHash(Note(body: body)))
        XCTAssertTrue(Tidy.hasUndoable(.link, in: note))
        Tidy.undoBlocks(.link, in: &note)
        XCTAssertEqual(note.body, body)
        XCTAssertTrue(Tidy.newLinks(note).isEmpty, "once per link, even after undo")
    }

    func testAnEditedBlockBelongsToTheUser() {
        var note = Note(body: "x")
        Tidy.insert(["summary"], kind: .link, in: &note)
        note.body = note.body.replacingOccurrences(of: "summary\n", with: "summary, and my thought\n")
        XCTAssertFalse(Tidy.hasUndoable(.link, in: note))
        let edited = note.body
        Tidy.undoBlocks(.link, in: &note)
        XCTAssertEqual(note.body, edited)
    }

    func testAttachmentLinksAreNotWriting() {
        let note = Note(body: "![a \\[b\\] c.png](attachments/1/a%20b.png)\n\n[Recording](attachments/1/voice.m4a) [x](file:///tmp/x.pdf)")
        XCTAssertEqual(Tidy.prose(note), "")
        XCTAssertEqual(Tidy.withoutAttachments("see [docs](https://a.com)"), "see [docs](https://a.com)")
    }

    @MainActor
    func testAVoiceNoteWaitsForItsWords() async throws {
        try XCTSkipUnless(NotesFolder.isSandbox, "set EDGENOTES_FOLDER to run")
        let store = Store()
        var note = Note(body: VoiceNote.body(link: "[Recording](attachments/1/voice.m4a)"))
        let suite = "tidy-voice-\(UUID())", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); store.delete(note.id) }
        let tidier = Tidier(store: store, defaults: defaults, quiet: 0.1,
                            suggest: { _ in Suggestion(title: "Wrong", tags: []) }, lookUp: { _ in nil })
        tidier.start()
        note.updated = Date() // notes from before the first run are left alone anyway
        store.insert(note)
        try await Task.sleep(for: .seconds(0.6))
        XCTAssertEqual(store.note(note.id)?.title, "")
        store.update(note.id) { VoiceNote.apply("we should try more warmup steps", to: &$0) }
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(store.note(note.id)?.title, "Wrong")
    }

    func testTodos() {
        for line in ["need to rerun the eval with seed 3", "- TODO: fix", "todo", "- [ ] charger",
                     "Remember to call mum", "I need to book flights", "don't forget the milk"] {
            XCTAssertTrue(Tidy.isTodo(line), line)
        }
        for line in ["we should talk", "need to?", "- [x] done", "mustard and bread", "todos are a good idea",
                     "the need to sleep", "[ ]", "apples"] {
            XCTAssertFalse(Tidy.isTodo(line), line)
        }
        XCTAssertTrue(Tidy.hasOpenTodos(Note(items: [ChecklistItem(text: "a")])))
        XCTAssertFalse(Tidy.hasOpenTodos(Note(items: [ChecklistItem(text: "a", done: true), ChecklistItem()])))
        var added = Note(body: "hi")
        Tidy.insert(["Need to read more."], kind: .link, in: &added)
        XCTAssertFalse(Tidy.hasOpenTodos(added))
    }

    func testModelOutputIsCleaned() {
        XCTAssertEqual(Tidy.cleanTitle(" \"Grocery\nList.\" "), "Grocery List")
        XCTAssertNil(Tidy.cleanTitle(" \n "))
        XCTAssertLessThanOrEqual(Tidy.cleanTitle(String(repeating: "word ", count: 30))!.count, 60)
        XCTAssertEqual(Tidy.cleanTags(["#Oat Milk", "a,b", "oat-milk", "", "x\ny", "five", "six"]),
                       ["oat-milk", "a-b", "x-y", "five"])
    }

    @MainActor
    func testANoteBeingEditedInAllNotesIsLeftAlone() async throws {
        try XCTSkipUnless(NotesFolder.isSandbox, "set EDGENOTES_FOLDER to run")
        let store = Store()
        let suite = "tidy-browsing-\(UUID())", defaults = UserDefaults(suiteName: suite)!
        var note = Note(body: "half a thought about seeds and warmup")
        defer { defaults.removePersistentDomain(forName: suite); store.delete(note.id) }
        let tidier = Tidier(store: store, defaults: defaults, quiet: 0.1,
                            suggest: { _ in Suggestion(title: "Seeds", tags: []) }, lookUp: { _ in nil })
        tidier.start()
        store.browsingID = note.id
        note.updated = Date()
        store.insert(note)
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(store.note(note.id)?.title, "")
        store.browsingID = nil
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(store.note(note.id)?.title, "Seeds")
    }

    /// The whole background pass, with stand-ins for the model and the network.
    /// Needs a throwaway notes folder: EDGENOTES_FOLDER=$(mktemp -d) swift test
    @MainActor
    func testQuietNotesAreTidiedOnce() async throws {
        try XCTSkipUnless(NotesFolder.isSandbox, "set EDGENOTES_FOLDER to run")
        let suite = "tidy-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = Store()
        let old = Note(body: "written before the first run", updated: Date().addingTimeInterval(-60))
        store.insert(old)

        var asked = 0
        let tidier = Tidier(store: store, defaults: defaults, quiet: 0.1,
                            suggest: { _ in asked += 1; return Suggestion(title: "Seed rerun.", tags: ["Eval"]) },
                            lookUp: { _ in LinkDetails(title: "A page", lines: ["A page"]) })
        tidier.start()
        let note = Note(body: "need to rerun the eval with seed 3\nhttps://example.com/run")
        let link = Note(body: "https://example.com/only")
        store.insert(note)
        store.insert(link)
        try await Task.sleep(for: .seconds(1.5))

        XCTAssertEqual(store.note(note.id)?.title, "Seed rerun")
        XCTAssertEqual(store.note(note.id)?.tags, ["eval"])
        XCTAssertTrue(store.note(note.id)!.body.contains("A page"))
        XCTAssertEqual(store.note(link.id)?.title, "A page")
        XCTAssertEqual(store.note(old.id)?.title, "")
        XCTAssertEqual(asked, 1)

        store.update(note.id) { Tidy.undoTitle(&$0) }
        store.update(note.id) { $0.body += "\nmore words here" }
        try await Task.sleep(for: .seconds(0.8))
        XCTAssertEqual(store.note(note.id)?.title, "")
        store.delete(note.id)
        store.delete(link.id)
        store.delete(old.id)
    }
}
