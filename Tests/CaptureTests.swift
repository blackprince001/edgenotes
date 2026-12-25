import AppKit
import XCTest
@testable import EdgeNotes

final class CaptureTests: XCTestCase {
    private var folder: URL!
    private var board: NSPasteboard!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        board = NSPasteboard(name: NSPasteboard.Name("edgenotes-test-\(UUID().uuidString)"))
    }

    override func tearDown() {
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }

    private func put(_ entries: [[NSPasteboard.PasteboardType: Data]]) {
        board.clearContents()
        board.writeObjects(entries.map { entry in
            let item = NSPasteboardItem()
            for (type, data) in entry { item.setData(data, forType: type) }
            return item
        })
    }

    private func body(_ items: [Capture.Item], typed: String = "", id: UUID = UUID()) throws -> String? {
        try Capture.fill(Note(id: id), typed: typed, items: items, in: folder)?.body
    }

    private func bitmap(_ type: NSBitmapImageRep.FileType) -> Data {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            .representation(using: type, properties: [:])!
    }

    private func file(_ name: String, _ data: Data = Data("x".utf8)) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testAWebAddressBecomesALink() throws {
        put([[.string: Data(" https://example.com/a?b=1\n".utf8)]])
        let items = Capture.items(from: board)
        XCTAssertEqual(items, [.link(URL(string: "https://example.com/a?b=1")!)])
        XCTAssertEqual(try body(items), "https://example.com/a?b=1")
        XCTAssertNil(Capture.link(in: "see https://example.com"))
        XCTAssertNil(Capture.link(in: "note:this"))
    }

    func testACopiedHyperlinkKeepsItsWords() {
        put([[.URL: Data("https://example.com".utf8), .string: Data("the paper".utf8)]])
        XCTAssertEqual(Capture.items(from: board), [.text("the paper\nhttps://example.com")])
    }

    func testTIFFIsSavedAsPNGAndLinked() throws {
        put([[.tiff: bitmap(.tiff)]])
        let id = UUID()
        XCTAssertEqual(try body(Capture.items(from: board), id: id), "![image.png](attachments/\(id)/image.png)")
        let saved = try Data(contentsOf: Attachments.directory(for: id, in: folder).appendingPathComponent("image.png"))
        XCTAssertEqual(saved.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }

    func testAPictureBesideTextStaysText() {
        put([[.string: Data("cells".utf8), .tiff: bitmap(.tiff)]])
        XCTAssertEqual(Capture.items(from: board), [.text("cells")])
    }

    func testImageFilesAreCopiedAndOtherFilesLinked() throws {
        let shot = try file("Screen Shot (1).png", bitmap(.png))
        let paper = try file("a [draft] (v2) #1.pdf")
        put([[.fileURL: Data(shot.absoluteString.utf8)], [.fileURL: Data(paper.absoluteString.utf8)]])
        let id = UUID()
        let text = try XCTUnwrap(body(Capture.items(from: board), typed: "read these", id: id))
        let parts = text.components(separatedBy: "\n\n")
        XCTAssertEqual(parts[0], "read these")
        XCTAssertEqual(parts[1], "![Screen Shot (1).png](attachments/\(id)/Screen%20Shot%20%281%29.png)")
        XCTAssertTrue(parts[2].hasPrefix(#"[a \[draft\] (v2) #1.pdf](file:///"#), parts[2])
        XCTAssertTrue(parts[2].hasSuffix("/a%20%5Bdraft%5D%20%28v2%29%20%231.pdf)"), parts[2])
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: Attachments.directory(for: id, in: folder).appendingPathComponent(paper.lastPathComponent).path))
    }

    func testCodeIsFenced() throws {
        let samples = [
            "def f(x):\n    y = x + 1\n    return y",
            "func a() {\n    print(1)\n}",
            "{\n  \"a\": 1,\n  \"b\": 2\n}",
            "const a = 1;\nconsole.log(a);",
            "SELECT *\nFROM t\nWHERE a = 1",
            "import os\nfor f in os.listdir():\n    print(f)",
        ]
        for code in samples { XCTAssertTrue(Capture.looksLikeCode(code), code) }
        XCTAssertEqual(try body([.text("a = 1\nb = 2\n")]), "```\na = 1\nb = 2\n```")
        XCTAssertEqual(Capture.fenced("x ``` y"), "````\nx ``` y\n````")
    }

    func testProseAndListsAreNotFenced() {
        let samples = [
            "Buy milk",
            "- apples\n- pears\n- [x] bananas",
            "1. call Ama (today)\n2. write report\n3. send it",
            "Dear all,\nFor example: we could meet.\nIf you can:\nlet me know.",
            "eggs;\nmilk;\nbread;",
            "Ideas\n  warmup -> decay\n  try (again) later",
            "Meeting notes\nimport the data tomorrow\nclass starts at 9",
            "```\na = 1\nb = 2\n```",
        ]
        for text in samples { XCTAssertFalse(Capture.looksLikeCode(text), text) }
    }

    func testVeryLongTextIsKeptInAFile() throws {
        let long = String(repeating: "word ", count: 50_000)
        let id = UUID()
        XCTAssertEqual(try body([.text(long)], id: id), "[pasted.txt](attachments/\(id)/pasted.txt)")
    }

    func testNothingMakesNoNote() throws {
        board.clearContents()
        XCTAssertEqual(Capture.items(from: board), [])
        XCTAssertNil(try body([], typed: "  \n"))
    }

    func testPreviewsStayInsideTheNotesOwnFolder() throws {
        let id = UUID()
        var note = try XCTUnwrap(Capture.fill(Note(id: id), typed: "", items: [.image(bitmap(.png), ext: "png")], in: folder))
        XCTAssertEqual(Capture.images(in: note, folder: folder).map(\.lastPathComponent), ["image.png"])

        let outside = try file("secret.png", bitmap(.png))
        let other = try Attachments.save(bitmap(.png), named: "o.png", for: UUID(), in: folder)
        try FileManager.default.createSymbolicLink(
            at: Attachments.directory(for: id, in: folder).appendingPathComponent("way-out.png"),
            withDestinationURL: outside)
        note.body = """
        ![a](\(outside.path)) ![b](attachments/\(id)/../../secret.png) ![c](attachments/\(id)/%2E%2E/%2E%2E/secret.png)
        ![d](\(other)) ![e](attachments/\(id)/way-out.png) ![f](https://example.com/x.png)
        """
        XCTAssertEqual(Capture.images(in: note, folder: folder), [])
    }

    func testAddPutsTheNoteOnTheDeck() throws {
        try XCTSkipUnless(NotesFolder.isSandbox, "needs EDGENOTES_FOLDER")
        let store = Store()
        let added = expectation(description: "added")
        Capture.add(typed: "from the box", to: store) { if $0 { added.fulfill() } }
        wait(for: [added], timeout: 1)
        let note = try XCTUnwrap(store.notes.first { $0.body == "from the box" })
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.folder.appendingPathComponent(NoteFile.name(for: note.id)).path))
        store.delete(note.id)
    }
}
