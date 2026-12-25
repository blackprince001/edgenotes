import AppKit
import SwiftUI

final class SettingsController {
    unowned let app: AppDelegate
    init(app: AppDelegate) { self.app = app }

    private var window: NSWindow?

    func show() {
        if window == nil {
            let new = SettingsWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            new.title = "EdgeNotes Settings"
            new.styleMask = [.titled, .closable]
            new.isReleasedWhenClosed = false
            new.center()
            window = new
        }
        // EdgeNotes has no Dock icon, so it has to step forward itself.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Closes with Esc or ⌘W. The app's own ⌘W only puts notes away.
private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct SettingsView: View {
    @AppStorage("suggestTitles", store: prefs) private var titles = true
    @AppStorage("suggestTags", store: prefs) private var tags = true
    @AppStorage("findTodos", store: prefs) private var todos = true
    @AppStorage("lookUpLinks", store: prefs) private var links = true
    @State private var key = ""
    @State private var hasKey = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                heading("Tidying")
                Toggle("Suggest titles", isOn: $titles)
                Toggle("Suggest tags", isOn: $tags)
                Toggle("Mark notes with to-dos", isOn: $todos)
                Toggle("Look up links", isOn: $links)
                note("Looking up a link contacts the linked site, arXiv or GitHub.")
                note(Suggester.status)
            }

            VStack(alignment: .leading, spacing: 12) {
                heading("Claude API (optional)")
                if hasKey {
                    HStack {
                        Text("A key is saved in your Keychain.")
                        Spacer()
                        Button("Remove Key") {
                            APIKey.remove()
                            hasKey = APIKey.exists
                        }
                    }
                } else {
                    HStack {
                        SecureField("API key", text: $key)
                            .onSubmit(save)
                        Button("Save", action: save)
                            .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if let problem { note(problem) }
                note("With a key, open notes get a Summarise button. When you click it, the note's text, or the linked paper's address, is sent to Anthropic. Nothing is sent otherwise. Anthropic bills your account for each summary.")
            }
        }
        .padding(32)
        .frame(width: 420, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { hasKey = APIKey.exists }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.headline).accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        problem = APIKey.save(typed) ? nil : "The Keychain would not save the key."
        hasKey = APIKey.exists
        key = ""
    }
}
