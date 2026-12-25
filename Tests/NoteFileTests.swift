import XCTest
@testable import EdgeNotes

final class NoteFileTests: XCTestCase {
    func testNewFieldsSurviveARoundTrip() throws {
        var note = Note(title: "Groceries", body: "apples\n---\npears")
        note.tags = ["home", "food"]
        note.otherSide = true
        let back = try XCTUnwrap(NoteFile.decode(NoteFile.encode(note)))
        XCTAssertEqual(back.body, note.body)
        XCTAssertEqual(back.tags, ["home", "food"])
        XCTAssertTrue(back.otherSide)
        XCTAssertEqual(back.created.timeIntervalSince(note.created), 0, accuracy: 0.002)
    }

    func testUnknownHeaderLinesAreKept() throws {
        let text = "---\nid: \(UUID().uuidString)\ntitle: A\nupdated: 2026-11-15T13:56:39Z\nmood: calm\n---\nhi"
        let note = try XCTUnwrap(NoteFile.decode(text))
        XCTAssertNotEqual(note.updated, .distantPast)
        XCTAssertEqual(note.created, note.updated)
        XCTAssertTrue(NoteFile.encode(note).contains("\nmood: calm\n"))
    }

    func testOldNotesJSONStillLoads() throws {
        let json = #"{"id":"\#(UUID().uuidString)","title":"A","body":"b","color":1,"archived":false,"updated":"2026-11-15T13:56:39Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(Note.self, from: Data(json.utf8)).title, "A")
    }

    func testAttachmentNamesNeverCollideOrEscape() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        XCTAssertEqual(try Attachments.save(Data(), named: "../../a.png", for: id, in: folder), "attachments/\(id)/a.png")
        XCTAssertEqual(try Attachments.save(Data(), named: "a.png", for: id, in: folder), "attachments/\(id)/a-2.png")
    }

    func testLongLabelsAreCutForTheMenu() {
        XCTAssertEqual(Note(title: "Blogs").menuLabel, "Blogs")
        let long = Note(body: "Writing a blog about how machines learn with the case of doing arithmetic").menuLabel
        XCTAssertEqual(long, "Writing a blog about how machines l…")
    }
}
