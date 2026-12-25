import XCTest
@testable import EdgeNotes

final class CLITests: XCTestCase {
    private var folder: NoteFolder!

    override func setUpWithError() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folder = NoteFolder(url: url)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder.url)
    }

    private func file(_ id: UUID) -> URL { folder.url.appendingPathComponent(NoteFile.name(for: id)) }

    private func send(_ message: String) -> [String: Any]? { MCPServer(folder: folder).handle(Data(message.utf8)) }

    private func rpc(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
        return try XCTUnwrap(MCPServer(folder: folder).handle(data))
    }

    private func call(_ tool: String, _ arguments: [String: Any]) throws -> (text: String, isError: Bool) {
        let result = try XCTUnwrap(rpc("tools/call", ["name": tool, "arguments": arguments])["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        return (try XCTUnwrap(content[0]["text"] as? String), result["isError"] as? Bool ?? false)
    }

    private func code(_ reply: [String: Any]?) -> Int? { (reply?["error"] as? [String: Any])?["code"] as? Int }

    func testArguments() throws {
        XCTAssertEqual(try CLI.parse(["--title", "T", "try", "warmup"])?.text, "try warmup")
        XCTAssertEqual(try CLI.parse(["--title=T"])?.title, "T")
        XCTAssertEqual(try CLI.parse(["- milk"])?.text, "- milk")
        XCTAssertEqual(try CLI.parse(["--", "--help"])?.text, "--help")
        XCTAssertNil(try CLI.parse(["--help"]))
        XCTAssertThrowsError(try CLI.parse(["--titel", "x"]))
        XCTAssertThrowsError(try CLI.parse(["--title"]))
    }

    func testAwkwardTextKeepsTheHeaderWhole() throws {
        let note = try folder.add(title: "one\r\ntwo\n---", body: "---\nid: nope\n---\nend")
        let back = try folder.note(note.id)
        XCTAssertEqual(back.title, "one two ---")
        XCTAssertEqual(back.body, "---\nid: nope\n---\nend")
        XCTAssertThrowsError(try folder.add(body: "  \n "))
    }

    func testUpdateChangesOnlyWhatWasAskedAndKeepsTheRest() throws {
        let id = UUID()
        let later = "2099-01-01T00:00:00.000Z" // another Mac's clock running ahead
        try "---\nid: \(id)\ntitle: A\nupdated: \(later)\ntags: x, y\nside: other\nmood: calm\n---\nhello"
            .write(to: file(id), atomically: true, encoding: .utf8)
        let before = try folder.note(id)
        XCTAssertFalse(try call("update_note", ["id": id.uuidString, "title": "B"]).isError)
        let after = try folder.note(id)
        XCTAssertEqual(after.title, "B")
        XCTAssertEqual(after.body, "hello")
        XCTAssertEqual(after.tags, ["x", "y"])
        XCTAssertTrue(after.otherSide)
        XCTAssertEqual(after.extra, ["mood: calm"])
        XCTAssertGreaterThan(after.updated, before.updated)

        // Saying the same thing again leaves the file alone.
        let saved = try Data(contentsOf: file(id))
        _ = try call("update_note", ["id": id.uuidString, "title": "B"])
        XCTAssertEqual(try Data(contentsOf: file(id)), saved)
        XCTAssertTrue(try call("update_note", ["id": id.uuidString, "title": "", "body": ""]).isError)
    }

    func testChecklistTextLivesInItems() throws {
        var note = Note(title: "Shop")
        note.items = [ChecklistItem(text: "apples")]
        try NoteFile.encode(note).write(to: file(note.id), atomically: true, encoding: .utf8)
        XCTAssertTrue(try call("get_note", ["id": note.id.uuidString]).text.contains("- [ ] apples"))
        _ = try call("update_note", ["id": note.id.uuidString, "body": "- [x] apples\n- [ ] pears"])
        let back = try folder.note(note.id)
        XCTAssertEqual(back.items?.map(\.text), ["apples", "pears"])
        XCTAssertEqual(back.items?.first?.done, true)
        XCTAssertEqual(back.body, "")
    }

    func testSymlinksAreNeverFollowed() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: outside) }
        let note = Note(title: "secret", body: "outside the folder")
        try NoteFile.encode(note).write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: file(note.id), withDestinationURL: outside)
        XCTAssertTrue(try folder.all().notes.isEmpty)
        XCTAssertTrue(try call("update_note", ["id": note.id.uuidString, "body": "x"]).isError)
        XCTAssertEqual(try NoteFile.decode(String(contentsOf: outside, encoding: .utf8))?.body, "outside the folder")
    }

    func testNotesStillInICloudAreReportedNotOverwritten() throws {
        let id = UUID()
        try Data().write(to: folder.url.appendingPathComponent(".\(NoteFile.name(for: id)).icloud"))
        XCTAssertEqual(try folder.all().waiting, 1)
        XCTAssertTrue(try call("update_note", ["id": id.uuidString, "body": "x"]).text.contains("iCloud"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(id).path))
    }

    func testSearchListArchive() throws {
        let note = try folder.add(title: "Attention", body: String(repeating: "filler ", count: 100) + "sinks matter")
        for i in 0..<MCPServer.maxResults { try folder.add(body: "sinks \(i)") }
        let found = try call("search_notes", ["query": "sinks"]).text
        XCTAssertTrue(found.contains("Showing 20 of 21"))
        let one = try call("search_notes", ["query": "attention SINKS"]).text
        XCTAssertTrue(one.contains("sinks matter"))
        XCTAssertLessThan(one.components(separatedBy: "filler").count, 50, "a snippet, not the whole note")

        XCTAssertFalse(try call("archive_note", ["id": note.id.uuidString]).isError)
        XCTAssertTrue(try call("search_notes", ["query": "attention"]).text.contains("\"total\":0"))
        XCTAssertTrue(try call("search_notes", ["query": "attention", "include_archived": true]).text.contains("\"total\":1"))
        XCTAssertTrue(try call("list_notes", ["since": "2099-01-01"]).text.contains("\"total\":0"))
        XCTAssertTrue(try call("list_notes", ["since": "2000-01-01T00:00:00Z"]).text.contains("\"total\":20"))
        XCTAssertTrue(try call("list_notes", ["since": "last week"]).isError)
        XCTAssertTrue(try call("get_note", ["id": "../../etc/passwd"]).isError)
        XCTAssertTrue(try call("add_note", ["text": "wrong argument"]).isError)
    }

    func testProtocolErrors() throws {
        XCTAssertEqual(code(send("{nope")), -32700)
        XCTAssertEqual(code(send(String(repeating: "[", count: 100_000))), -32700)
        XCTAssertEqual(code(send("[]")), -32600)
        XCTAssertEqual(code(send(#"{"jsonrpc":"2.0","id":true,"method":"ping"}"#)), -32600)
        XCTAssertEqual(code(try rpc("nope", [:])), -32601)
        XCTAssertEqual(code(try rpc("tools/call", ["name": "delete_note"])), -32602)
        XCTAssertEqual(code(try rpc("tools/call", ["name": "get_note", "arguments": 1])), -32602)
        XCTAssertNil(send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        XCTAssertNil(send("  "))
    }

    func testBothProtocolEras() throws {
        let old = try XCTUnwrap(rpc("initialize", ["protocolVersion": "2025-06-18"])["result"] as? [String: Any])
        XCTAssertEqual(old["protocolVersion"] as? String, "2025-06-18")
        let unknown = try XCTUnwrap(rpc("initialize", ["protocolVersion": "1900-01-01"])["result"] as? [String: Any])
        XCTAssertEqual(unknown["protocolVersion"] as? String, "2025-11-25")
        XCTAssertNotNil(try rpc("ping", [:])["result"])

        func meta(_ version: String) -> [String: Any] {
            ["io.modelcontextprotocol/protocolVersion": version, "io.modelcontextprotocol/clientCapabilities": [String: Any]()]
        }
        let found = try XCTUnwrap(rpc("server/discover", ["_meta": meta("2026-07-28")])["result"] as? [String: Any])
        XCTAssertEqual(found["supportedVersions"] as? [String], ["2026-07-28"])
        let list = try XCTUnwrap(rpc("tools/list", ["_meta": meta("2026-07-28")])["result"] as? [String: Any])
        XCTAssertEqual(list["resultType"] as? String, "complete")
        XCTAssertNotNil(list["ttlMs"])
        XCTAssertEqual((list["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String },
                       ["add_note", "search_notes", "get_note", "update_note", "archive_note", "list_notes"])
        XCTAssertEqual(code(try rpc("tools/list", ["_meta": meta("1900-01-01")])), -32022)
        XCTAssertEqual(code(try rpc("ping", ["_meta": meta("2026-07-28")])), -32601)
        XCTAssertEqual(code(try rpc("server/discover", [:])), -32602)
    }
}
