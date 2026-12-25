import Foundation

/// `note "text"` and `note mcp`. Runs without the app.
enum CLI {
    static func wanted(_ arguments: [String]) -> Bool {
        (arguments[0] as NSString).lastPathComponent == "note" || ["note", "mcp"].contains(arguments.dropFirst().first)
    }
    static func run(_ arguments: [String]) -> Int32 { 0 }
}
