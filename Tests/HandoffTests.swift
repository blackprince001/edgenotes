import XCTest
@testable import EdgeNotes

final class HandoffTests: XCTestCase {
    private func parse(_ text: String) -> Handoff.Request? { Handoff.parse(URL(string: text)!) }

    func testWhatTheExtensionSendsComesOut() throws {
        let link = try XCTUnwrap(Handoff.addURL(title: "A & B", text: "1+1=2\nsecond #line", url: "https://example.com/?a=1&b=2"))
        XCTAssertEqual(Handoff.parse(link), .note(title: "A & B", body: "1+1=2\nsecond #line\n\nhttps://example.com/?a=1&b=2"))
    }

    func testOnlyAddIsUnderstood() {
        XCTAssertNil(parse("edgenotes://delete?title=a"))
        XCTAssertNil(parse("edgenotes://add/../x?title=a"))
        XCTAssertNil(parse("other://add?title=a"))
        XCTAssertNil(parse("edgenotes://add"))
    }

    func testOnlyWebLinksAreKept() {
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "edgenotes://add", "http:", "notaurl"] {
            XCTAssertNil(Handoff.parse(Handoff.addURL(title: "", text: "", url: bad)!), bad)
        }
    }

    func testLengthsAreCappedAndControlCharactersDropped() throws {
        let long = String(repeating: "a", count: 30_000)
        let link = try XCTUnwrap(Handoff.addURL(title: "x\ncolor: 3\u{0}" + long, text: long, url: ""))
        guard case .note(let title, let body)? = Handoff.parse(link) else { return XCTFail() }
        XCTAssertEqual(title.count, Handoff.maxTitle)
        XCTAssertFalse(title.contains("\n"))
        XCTAssertEqual(body.count, Handoff.maxText)
    }

    func testOnlyTheExtensionsOwnPasteboardsAreRead() {
        XCTAssertNil(parse("edgenotes://add?title=a&pasteboard=Apple%20CFPasteboard%20general"))
        XCTAssertNil(parse("edgenotes://add?pasteboard=\(Handoff.pasteboardPrefix)general"))
        let name = Handoff.pasteboardPrefix + UUID().uuidString
        XCTAssertEqual(parse("edgenotes://add?pasteboard=\(name)"), .files(title: "", body: "", pasteboard: name))
    }

    func testAttachmentNamesNeedNoEscaping() {
        XCTAssertEqual(AttachmentLink.safeName("../my (1) photo.png"), "my--1--photo.png")
        XCTAssertEqual(AttachmentLink.safeName(".env"), "env")
        XCTAssertEqual(AttachmentLink.markdown("a.pdf", "p"), "[a.pdf](p)")
    }
}
