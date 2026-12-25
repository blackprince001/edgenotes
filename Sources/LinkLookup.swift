import Foundation

/// What gets written under a link.
struct LinkDetails: Equatable {
    var title: String
    var lines: [String]
}

/// Fetches details about a link in a note.
///
/// Only plain GETs to public web addresses: no cookies or credentials, a short timeout and a size cap.
/// Everything fetched is flattened to single lines before it reaches a note.
enum LinkLookup {
    static var enabled: Bool { prefs.object(forKey: "lookUpLinks") as? Bool ?? true }

    /// The page title, or nil when lookups are off, offline, or the page has none.
    static func title(for url: URL) async -> String? { await details(for: url)?.title }

    static func details(for url: URL) async -> LinkDetails? {
        guard enabled, mayFetch(url), !looksPrivate(url) else { return nil }
        if let id = arxivID(url) { return await arxiv(id) }
        if let repo = githubRepo(url), let found = await github(repo) { return found }
        return await page(url)
    }

    // MARK: Which links

    static func arxivID(_ url: URL) -> String? {
        guard let host = url.host?.lowercased(), ["arxiv.org", "www.arxiv.org", "export.arxiv.org"].contains(host)
        else { return nil }
        var path = url.path
        guard let prefix = ["/abs/", "/pdf/", "/html/"].first(where: path.hasPrefix) else { return nil }
        path.removeFirst(prefix.count)
        if path.hasSuffix(".pdf") { path.removeLast(4) }
        let id = #"^(\d{4}\.\d{4,5}|[a-z-]+(\.[A-Z]{2})?/\d{7})(v\d+)?$"#
        return path.range(of: id, options: .regularExpression) == nil ? nil : path
    }

    static func githubRepo(_ url: URL) -> String? {
        guard let host = url.host?.lowercased(), ["github.com", "www.github.com"].contains(host) else { return nil }
        var parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        if parts[1].hasSuffix(".git") { parts[1].removeLast(4) }
        let name = #"^[A-Za-z0-9_.-]+$"#
        guard parts.allSatisfy({ $0.range(of: name, options: .regularExpression) != nil && $0 != "." && $0 != ".." })
        else { return nil }
        return parts.joined(separator: "/")
    }

    /// A link that carries a secret may do something when opened, so it is left alone.
    static func looksPrivate(_ url: URL) -> Bool {
        let secrets = ["token", "key", "apikey", "api_key", "auth", "code", "sig", "signature", "secret", "password"]
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.contains { secrets.contains($0.name.lowercased()) }
    }

    // MARK: Which addresses

    /// http or https to a named public host on the usual ports.
    static func mayFetch(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased()), url.user == nil, url.password == nil,
              [nil, 80, 443].contains(url.port), var host = url.host?.lowercased() else { return false }
        while host.hasSuffix(".") { host.removeLast() }
        if host.contains(":") { return isPublic(address: host) }
        guard host.contains("."), !["localhost", "local", "internal", "lan", "home.arpa"].contains(where: {
            host == $0 || host.hasSuffix("." + $0)
        }) else { return false }
        // Numbers in any spelling (127.1, 0x7f.0.0.1) are read the way the network stack reads them.
        var v4 = in_addr()
        if inet_aton(host, &v4) != 0 { return isPublic(v4: withUnsafeBytes(of: v4) { Array($0) }) }
        return true
    }

    static func isPublic(address: String) -> Bool {
        let bare = String(address.prefix { $0 != "%" })
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, bare, &v4) == 1 { return isPublic(v4: withUnsafeBytes(of: v4) { Array($0) }) }
        if inet_pton(AF_INET6, bare, &v6) == 1 { return isPublic(v6: withUnsafeBytes(of: v6) { Array($0) }) }
        return false
    }

    private static func isPublic(v4 b: [UInt8]) -> Bool {
        switch (b[0], b[1], b[2]) {
        case (0, _, _), (10, _, _), (127, _, _), (169, 254, _), (192, 168, _), (192, 0, 0), (192, 0, 2),
             (198, 51, 100), (203, 0, 113): return false
        case (100, 64...127, _), (172, 16...31, _), (198, 18...19, _): return false
        default: return b[0] < 224 // multicast and reserved
        }
    }

    private static func isPublic(v6 b: [UInt8]) -> Bool {
        // Addresses that carry an IPv4 one (mapped, NAT64) are only as public as it is.
        if b[0..<10].allSatisfy({ $0 == 0 }), b[10] == 0xff, b[11] == 0xff { return isPublic(v4: Array(b[12...])) }
        if b[0..<4] == [0x00, 0x64, 0xff, 0x9b] { return isPublic(v4: Array(b[12...])) }
        // Everything public is in 2000::/3, apart from 6to4 and documentation ranges.
        return b[0] & 0xe0 == 0x20 && !(b[0] == 0x20 && b[1] == 0x02) && !(b[0..<4] == [0x20, 0x01, 0x0d, 0xb8])
    }

    /// Every address the name points to must be public.
    static func resolvesPublicly(_ host: String) -> Bool {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0 else { return false }
        defer { freeaddrinfo(list) }
        var next = list, any = false
        while let info = next {
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(info.pointee.ai_addr, info.pointee.ai_addrlen, &name, socklen_t(name.count),
                              nil, 0, NI_NUMERICHOST) == 0, isPublic(address: String(cString: name)) else { return false }
            any = true
            next = info.pointee.ai_next
        }
        return any
    }

    // MARK: Fetching

    static let sizeCap = 512 * 1024

    private static func get(_ url: URL, accept: String, headers: [String: String] = [:]) async -> (Data, HTTPURLResponse)? {
        var request = URLRequest(url: url)
        request.setValue("EdgeNotes", forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        guard await Task.detached(operation: { resolvesPublicly(url.host ?? "") }).value else { return nil }
        return await Fetch().run(request)
    }

    /// One download, checked at every redirect.
    private final class Fetch: NSObject, URLSessionDataDelegate {
        private var data = Data()
        private var response: HTTPURLResponse?
        private var refused = false
        private var done: CheckedContinuation<(Data, HTTPURLResponse)?, Never>?

        func run(_ request: URLRequest) async -> (Data, HTTPURLResponse)? {
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            return await withCheckedContinuation {
                done = $0
                session.dataTask(with: request).resume()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            let allowed = request.url.map { mayFetch($0) && resolvesPublicly($0.host ?? "") } ?? false
            refused = refused || !allowed
            completionHandler(allowed ? request : nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let serverTrust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            completionHandler(serverTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            self.response = response as? HTTPURLResponse
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            data.append(chunk.prefix(sizeCap - data.count))
            if data.count >= sizeCap { dataTask.cancel() } // what we have is enough
        }

        /// The name could have pointed somewhere else by the time of the connection, so check where it went.
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            for hop in metrics.transactionMetrics where !hop.isProxyConnection {
                if let address = hop.remoteAddress, !isPublic(address: address) { refused = true }
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let complete = error == nil || data.count >= sizeCap
            done?.resume(returning: complete && !refused ? response.map { (data, $0) } : nil)
            done = nil
        }
    }

    // MARK: arXiv

    /// arXiv asks for one request every three seconds, one at a time.
    private actor Turns {
        private var next = Date.distantPast
        func wait() async {
            let start = max(next, Date())
            next = start.addingTimeInterval(3)
            try? await Task.sleep(for: .seconds(start.timeIntervalSinceNow))
        }
    }
    private static let arxivTurns = Turns()

    private static func arxiv(_ id: String) async -> LinkDetails? {
        guard let url = URL(string: "https://export.arxiv.org/api/query?id_list=\(id)") else { return nil }
        await arxivTurns.wait()
        guard let (data, response) = await get(url, accept: "application/atom+xml"), response.statusCode == 200
        else { return nil }
        return parseArxiv(data, id: id)
    }

    static func parseArxiv(_ data: Data, id: String) -> LinkDetails? {
        let reader = AtomEntry()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { return nil }
        let title = clean(reader.title, limit: 300)
        let authors = reader.authors.map { clean($0, limit: 80) }.filter { !$0.isEmpty }
        let year = String(reader.published.prefix(4))
        // A bad ID comes back as an entry titled "Error" with no authors.
        guard !title.isEmpty, !authors.isEmpty, Int(year) != nil else { return nil }
        let shown = authors.count > 8 ? authors.prefix(8).joined(separator: ", ") + " and others" : authors.joined(separator: ", ")
        let summary = clean(reader.summary, limit: 2000)
        let bib = bibtex(id: id, title: title, authors: authors, year: year, category: reader.category)
        return LinkDetails(title: title, lines: [title, "\(shown) (\(year))"] + (summary.isEmpty ? [] : [summary]) + bib)
    }

    static func bibtex(id: String, title: String, authors: [String], year: String, category: String) -> [String] {
        let base = id.replacingOccurrences(of: #"v\d+$"#, with: "", options: .regularExpression)
        let surname = authors.first?.split(separator: " ").last.map(String.init) ?? "arxiv"
        let word = title.split(separator: " ").first { $0.count > 3 }.map(String.init) ?? ""
        let key = (surname + year + word).folding(options: .diacriticInsensitive, locale: Locale(identifier: "en"))
            .lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let primary = category.filter { $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) }
        return [
            "@misc{\(key),",
            "  title = {\(escapeTeX(title))},",
            "  author = {\(authors.map(escapeTeX).joined(separator: " and "))},",
            "  year = {\(year)},",
            "  eprint = {\(base)},",
            "  archivePrefix = {arXiv},",
        ] + (primary.isEmpty ? [] : ["  primaryClass = {\(primary)},"]) + [
            "  url = {https://arxiv.org/abs/\(base)}",
            "}",
        ]
    }

    static func escapeTeX(_ text: String) -> String {
        text.map { c -> String in
            switch c {
            case "\\": return "\\textbackslash{}"
            case "~": return "\\textasciitilde{}"
            case "^": return "\\textasciicircum{}"
            case "{", "}", "%", "&", "$", "#", "_": return "\\\(c)"
            default: return String(c)
            }
        }.joined()
    }

    /// Reads the first entry of arXiv's Atom feed.
    private final class AtomEntry: NSObject, XMLParserDelegate {
        var title = "", summary = "", published = "", category = ""
        var authors: [String] = []
        private var inEntry = false, finished = false, text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            if name == "entry" { inEntry = !finished }
            if name == "arxiv:primary_category", inEntry { category = attributes["term"] ?? "" }
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard inEntry else { return }
            switch name {
            case "title": title = text
            case "summary": summary = text
            case "published": published = text
            case "name": authors.append(text)
            case "entry": inEntry = false; finished = true
            default: break
            }
        }
    }

    // MARK: GitHub

    /// Without a token GitHub allows 60 requests an hour. When they run out, wait for the reset.
    private static var githubPausedUntil = Date.distantPast

    private static func github(_ repo: String) async -> LinkDetails? {
        guard Date() >= githubPausedUntil, let url = URL(string: "https://api.github.com/repos/\(repo)"),
              let (data, response) = await get(url, accept: "application/vnd.github+json",
                                               headers: ["X-GitHub-Api-Version": "2026-03-10"]) else { return nil }
        if [403, 429].contains(response.statusCode), response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" {
            let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(Double.init)
            githubPausedUntil = reset.map(Date.init(timeIntervalSince1970:)) ?? Date().addingTimeInterval(3600)
        }
        return response.statusCode == 200 ? parseGitHub(data) : nil
    }

    static func parseGitHub(_ data: Data) -> LinkDetails? {
        struct Repo: Decodable {
            var full_name: String
            var description: String?
            var stargazers_count: Int
        }
        guard let repo = try? JSONDecoder().decode(Repo.self, from: data) else { return nil }
        let name = clean(repo.full_name, limit: 150)
        let about = clean(repo.description ?? "", limit: 400)
        let stars = repo.stargazers_count == 1 ? "1 star" : "\(repo.stargazers_count) stars"
        return LinkDetails(title: name, lines: ["\(name) · \(stars)"] + (about.isEmpty ? [] : [about]))
    }

    // MARK: Other pages

    private static func page(_ url: URL) async -> LinkDetails? {
        guard let (data, response) = await get(url, accept: "text/html"), response.statusCode == 200,
              response.mimeType?.contains("html") == true else { return nil }
        return parsePage(data, charset: response.textEncodingName)
    }

    static func parsePage(_ data: Data, charset: String?) -> LinkDetails? {
        var encoding = String.Encoding.utf8
        if let charset {
            let cf = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if cf != kCFStringEncodingInvalidId {
                encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            }
        }
        // Latin-1 reads any bytes, so a page cut off mid-character still has a title.
        guard let html = String(data: data, encoding: encoding) ?? String(data: data, encoding: .isoLatin1),
              let match = html.range(of: #"(?is)<title(\s[^>]*)?>.*?</title>"#, options: .regularExpression)
        else { return nil }
        let inner = html[match].drop { $0 != ">" }.dropFirst().dropLast("</title>".count)
        let title = clean(decodeEntities(String(inner)), limit: 200)
        return title.isEmpty ? nil : LinkDetails(title: title, lines: [title])
    }

    static func decodeEntities(_ text: String) -> String {
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
                     "ndash": "–", "mdash": "—", "hellip": "…", "rsquo": "’", "lsquo": "‘", "rdquo": "”",
                     "ldquo": "“", "middot": "·", "copy": "©"]
        var out = "", rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            rest = rest[amp...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else { out += "&"; rest = rest.dropFirst(); continue }
            let name = String(rest[rest.index(after: rest.startIndex)..<end])
            var value = named[name]
            if name.hasPrefix("#") {
                let digits = name.dropFirst()
                let code = digits.first?.lowercased() == "x" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                value = code.flatMap(Unicode.Scalar.init).map { String($0) }
            }
            out += value ?? String(rest[...end])
            rest = rest[rest.index(after: end)...]
        }
        return out + rest
    }

    /// One bounded line, safe to put in a note.
    private static func clean(_ text: String, limit: Int) -> String {
        let line = Tidy.defuse(Tidy.plain(text))
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }
}
