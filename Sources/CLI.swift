import Foundation

/// `note "text"` and `note mcp`. Runs without the app.
enum CLI {
    static let help = """
        Usage: note [--title TITLE] TEXT
               echo TEXT | note [--title TITLE]
               note mcp

        Writes a new note to your EdgeNotes folder. The app doesn't need to be running.

          --title TITLE  give the note a title
          --             treat everything after this as text
          -h, --help     show this help
          mcp            serve your notes to an AI tool (MCP over stdin and stdout)

        EDGENOTES_FOLDER=DIR uses DIR in place of your notes folder.
        """

    static func wanted(_ arguments: [String]) -> Bool {
        (arguments[0] as NSString).lastPathComponent == "note" || ["note", "mcp"].contains(arguments.dropFirst().first)
    }

    static func run(_ arguments: [String]) -> Int32 {
        let isLink = (arguments[0] as NSString).lastPathComponent == "note"
        // `EdgeNotes note x` carries the command name; `EdgeNotes mcp` is already the subcommand.
        let words = Array(arguments.dropFirst(!isLink && arguments[1] == "note" ? 2 : 1))
        if words == ["mcp"] {
            MCPServer().serve()
            return 0
        }
        do {
            guard let command = try parse(words) else {
                print(help)
                return 0
            }
            var text = command.text
            if text == nil, isatty(STDIN_FILENO) == 0 { text = try readInput() }
            if text == nil, command.title.isEmpty {
                print(help) // never sit waiting for someone to type
                return 0
            }
            // Blank lines around the text are the shell's, not the writer's.
            var body = Substring(text ?? "")
            while body.last?.isWhitespace == true { body.removeLast() }
            while body.first?.isNewline == true { body.removeFirst() }
            try NoteFolder().add(title: command.title, body: String(body))
            return 0
        } catch {
            FileHandle.standardError.write(Data("note: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    /// Nil means help was asked for.
    static func parse(_ words: [String]) throws -> (title: String, text: String?)? {
        var words = words[...]
        var title = ""
        var text: [String] = []
        while let word = words.popFirst() {
            if word == "--" {
                text += words
                break
            } else if word == "-h" || word == "--help" {
                return nil
            } else if word == "--title" {
                guard let value = words.popFirst() else { throw NoteFolder.Failure("--title needs a title after it.") }
                title = value
            } else if word.hasPrefix("--title=") {
                title = String(word.dropFirst("--title=".count))
            } else if word.count > 1, word.hasPrefix("-"), !word.contains(where: \.isWhitespace) {
                // "- milk" is text; "--titel" is a typo.
                throw NoteFolder.Failure("unknown option \(word). Run note --help, or put -- before the text.")
            } else {
                text.append(word)
            }
        }
        return (title, text.isEmpty ? nil : text.joined(separator: " "))
    }

    private static func readInput() throws -> String {
        var data = Data()
        while let chunk = try FileHandle.standardInput.read(upToCount: 65536), !chunk.isEmpty {
            data += chunk
            guard data.count < NoteFolder.maxBytes else { throw NoteFolder.Failure("The input is too long for a note.") }
        }
        guard let text = String(data: data, encoding: .utf8) else { throw NoteFolder.Failure("The input isn't UTF-8 text.") }
        return text
    }
}
