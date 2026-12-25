import XCTest
@testable import EdgeNotes

final class InboxTests: XCTestCase {
    private var folder: URL!
    private var inbox: URL { InboxScanner.directory(in: folder) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Inbox"), withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func drop(_ name: String, _ text: String) throws -> URL {
        let file = inbox.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return file
    }

    private func write(_ note: Note) {
        try? NoteFile.encode(note).write(to: folder.appendingPathComponent(NoteFile.name(for: note.id)),
                                         atomically: true, encoding: .utf8)
    }

    private var notes: [Note] {
        (try! FileManager.default.contentsOfDirectory(atPath: folder.path)).filter { $0.hasSuffix(".md") }
            .compactMap { NoteFile.decode(try! String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8)) }
    }

    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    func testAShortFirstLineBecomesTheTitle() throws {
        XCTAssertEqual(InboxImport.split("# Milk\r\ntwo pints\n").title, "Milk")
        XCTAssertEqual(InboxImport.split("# Milk\r\ntwo pints\n").body, "two pints")
        let long = String(repeating: "word ", count: 30)
        XCTAssertEqual(InboxImport.split(long).title, "")
        let file = try drop("a.txt", "Milk\ntwo pints")
        XCTAssertTrue(try InboxImport.run(file, into: folder, insert: write))
        XCTAssertEqual(notes.map(\.title), ["Milk"])
        XCTAssertFalse(exists(file))
    }

    func testAFailedWriteKeepsTheOriginal() throws {
        let file = try drop("a.txt", "keep me")
        XCTAssertFalse(try InboxImport.run(file, into: folder) { _ in })
        XCTAssertTrue(exists(file))
    }

    func testCrashAfterTheAttachmentLeavesOneCopyAndOneNote() throws {
        let file = try drop("my photo.png", "not really a png")
        XCTAssertFalse(try InboxImport.run(file, into: folder) { _ in }) // "crashed" before the note
        XCTAssertTrue(try InboxImport.run(file, into: folder, insert: write))
        let note = try XCTUnwrap(notes.first)
        XCTAssertEqual(note.body, "![my-photo.png](attachments/\(note.id.uuidString)/my-photo.png)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: Attachments.directory(for: note.id, in: folder).path),
                       ["my-photo.png"])
    }

    func testCrashBeforeDeletingNeitherDuplicatesNorOverwrites() throws {
        let file = try drop("a.txt", "first")
        XCTAssertTrue(try InboxImport.run(file, into: folder, insert: write))
        var edited = try XCTUnwrap(notes.first)
        edited.body = "edited since"
        edited.title = ""
        write(edited)
        // The same file again: a second event, or another Mac's copy of the Inbox.
        let again = try drop("a.txt", "first")
        XCTAssertTrue(try InboxImport.run(again, into: folder) { _ in XCTFail("must not write") })
        XCTAssertEqual(notes.map(\.body), ["edited since"])
        XCTAssertFalse(exists(again))
    }

    func testTheIDDependsOnlyOnNameAndContents() {
        XCTAssertEqual(InboxImport.id(name: "a.txt", data: Data("x".utf8)), InboxImport.id(name: "a.txt", data: Data("x".utf8)))
        XCTAssertNotEqual(InboxImport.id(name: "a.txt", data: Data("x".utf8)), InboxImport.id(name: "b.txt", data: Data("x".utf8)))
        XCTAssertNotEqual(InboxImport.id(name: "a.txt", data: Data("x".utf8)), InboxImport.id(name: "a.txt", data: Data("y".utf8)))
    }

    func testOnlySettledRegularFilesAreReady() throws {
        var scanner = InboxScanner()
        let file = try drop("a.txt", "half")
        _ = try drop(".hidden.txt", "x")
        _ = try drop("notes.zip", "x")
        _ = try drop("empty.txt", "")
        try FileManager.default.createSymbolicLink(at: inbox.appendingPathComponent("link.txt"), withDestinationURL: file)
        XCTAssertEqual(scanner.ready(in: folder), [])
        _ = try drop("a.txt", "half and the rest")
        XCTAssertEqual(scanner.ready(in: folder), [])
        XCTAssertEqual(scanner.ready(in: folder).map(\.lastPathComponent), ["a.txt"])
        XCTAssertFalse(try InboxImport.run(inbox.appendingPathComponent("link.txt"), into: folder, insert: write))
    }

    func testTheInboxIsMadeButALinkedOneIsNotFollowed() throws {
        var scanner = InboxScanner()
        try FileManager.default.removeItem(at: inbox)
        _ = scanner.ready(in: folder)
        XCTAssertTrue(exists(inbox))

        try FileManager.default.removeItem(at: inbox)
        let elsewhere = folder.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: elsewhere.appendingPathComponent("a.txt"))
        try FileManager.default.createSymbolicLink(at: inbox, withDestinationURL: elsewhere)
        _ = scanner.ready(in: folder)
        XCTAssertEqual(scanner.ready(in: folder), [])

        // A notes folder that isn't there is not created.
        let missing = folder.appendingPathComponent("gone")
        _ = scanner.ready(in: missing)
        XCTAssertFalse(exists(missing))
    }
}
