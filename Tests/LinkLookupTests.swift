import XCTest
@testable import EdgeNotes

final class LinkLookupTests: XCTestCase {
    private func url(_ s: String) -> URL { URL(string: s)! }

    func testRecognisesArxivAndGitHubLinks() {
        XCTAssertEqual(LinkLookup.arxivID(url("https://arxiv.org/abs/1706.03762")), "1706.03762")
        XCTAssertEqual(LinkLookup.arxivID(url("http://arxiv.org/pdf/1706.03762v7.pdf")), "1706.03762v7")
        XCTAssertEqual(LinkLookup.arxivID(url("https://arxiv.org/abs/hep-ex/0307015")), "hep-ex/0307015")
        XCTAssertNil(LinkLookup.arxivID(url("https://arxiv.org/abs/1706.03762&x=1")))
        XCTAssertNil(LinkLookup.arxivID(url("https://evil.com/abs/1706.03762")))
        XCTAssertEqual(LinkLookup.githubRepo(url("https://github.com/apple/swift.git")), "apple/swift")
        XCTAssertNil(LinkLookup.githubRepo(url("https://github.com/apple/swift/issues")))
        XCTAssertNil(LinkLookup.githubRepo(url("https://github.com/a/..")))
    }

    func testRefusesAddressesThatAreNotPublic() {
        for bad in ["file:///etc/passwd", "ftp://example.com", "http://localhost/", "http://a.localhost/",
                    "http://printer.local/", "http://router/", "http://127.0.0.1/", "http://127.1/",
                    "http://0x7f.0.0.1/", "http://10.0.0.8/", "http://172.20.1.1/", "http://192.168.1.1/",
                    "http://169.254.169.254/", "http://100.64.0.1/", "http://[::1]/", "http://[fe80::1]/",
                    "http://[fd00::1]/", "http://[::ffff:127.0.0.1]/", "http://user:pw@example.com/",
                    "http://example.com:8080/"] {
            XCTAssertFalse(LinkLookup.mayFetch(url(bad)), bad)
        }
        for good in ["https://example.com/a", "http://93.184.216.34/", "https://[2606:4700::1111]/"] {
            XCTAssertTrue(LinkLookup.mayFetch(url(good)), good)
        }
        XCTAssertFalse(LinkLookup.resolvesPublicly("127.0.0.1"))
        XCTAssertTrue(LinkLookup.looksPrivate(url("https://example.com/reset?token=abc")))
    }

    func testArxivEntry() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:arxiv="http://arxiv.org/schemas/atom">
          <title>ArXiv Query</title>
          <entry>
            <id>http://arxiv.org/abs/1706.03762v7</id>
            <published>2017-06-12T17:57:34Z</published>
            <title>Attention Is All
              You Need &amp; 50% {more}</title>
            <summary>  The dominant sequence transduction
        models.
        [end of added text]</summary>
            <author><name>Ashish Vaswani</name></author>
            <author><name>Noam Shazeer</name></author>
            <arxiv:primary_category term="cs.CL"/>
          </entry>
        </feed>
        """
        let found = try XCTUnwrap(LinkLookup.parseArxiv(Data(xml.utf8), id: "1706.03762v7"))
        XCTAssertEqual(found.title, "Attention Is All You Need & 50% {more}")
        XCTAssertEqual(found.lines[1], "Ashish Vaswani, Noam Shazeer (2017)")
        XCTAssertEqual(found.lines[2], "The dominant sequence transduction models. (end of added text)")
        XCTAssertEqual(found.lines[3], "@misc{vaswani2017attention,")
        XCTAssertTrue(found.lines.contains(#"  title = {Attention Is All You Need \& 50\% \{more\}},"#))
        XCTAssertTrue(found.lines.contains("  eprint = {1706.03762},"))
        XCTAssertFalse(found.lines.contains { $0.contains("\n") })
    }

    func testArxivErrorEntryGivesNothing() {
        let xml = #"<feed><entry><title>Error</title><summary>incorrect id</summary></entry></feed>"#
        XCTAssertNil(LinkLookup.parseArxiv(Data(xml.utf8), id: "1234.12345"))
    }

    func testGitHubRepo() {
        let json = #"{"full_name":"apple/swift","description":"The Swift\nLanguage","stargazers_count":68000}"#
        XCTAssertEqual(LinkLookup.parseGitHub(Data(json.utf8))?.lines, ["apple/swift · 68000 stars", "The Swift Language"])
        XCTAssertNil(LinkLookup.parseGitHub(Data(#"{"message":"Not Found"}"#.utf8)))
    }

    func testPageTitle() {
        let html = "<html><head><TITLE data-x=\"1\">\n Ben &amp; Jerry&#39;s &#x2014; \u{202E}home </TITLE></head>"
        XCTAssertEqual(LinkLookup.parsePage(Data(html.utf8), charset: "utf-8")?.title, "Ben & Jerry's — home")
        XCTAssertNil(LinkLookup.parsePage(Data("<p>no title</p>".utf8), charset: nil))
    }
}
