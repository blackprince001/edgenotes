import AppKit

// The same binary is the `note` command and the MCP server.
if CLI.wanted(CommandLine.arguments) { exit(CLI.run(CommandLine.arguments)) }

// Two copies writing the same notes would undo each other's changes, so only one may run.
let lockDir = NotesFolder.isSandbox ? NotesFolder.current : FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("EdgeNotes", isDirectory: true)
try? FileManager.default.createDirectory(at: lockDir, withIntermediateDirectories: true)
let lock = open(lockDir.appendingPathComponent("running.lock").path, O_CREAT | O_RDWR, 0o644)
if lock < 0 || flock(lock, LOCK_EX | LOCK_NB) != 0 {
    NSLog("EdgeNotes: another copy is already running; quitting")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
