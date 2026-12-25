import AppKit
import UniformTypeIdentifiers

/// "Share → EdgeNotes". Collects what was shared and passes it to the app, which makes the note.
@objc(ShareViewController)
final class ShareViewController: NSViewController {
    private let label = NSTextField(wrappingLabelWithString: "Saving to EdgeNotes…")
    private lazy var close = NSButton(title: "Close", target: self, action: #selector(cancel))

    override func loadView() {
        label.alignment = .center
        close.keyEquivalent = "\r"
        close.isHidden = true
        let stack = NSStackView(views: [label, close])
        stack.orientation = .vertical
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 28, bottom: 28, right: 28)
        stack.widthAnchor.constraint(equalToConstant: 320).isActive = true
        view = stack
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        Task { @MainActor in
            do {
                try await share(items)
                extensionContext?.completeRequest(returningItems: nil)
            } catch {
                label.stringValue = (error as? Problem)?.rawValue ?? "Couldn't save this to EdgeNotes."
                close.isHidden = false
                view.window?.makeFirstResponder(close)
            }
        }
    }

    @objc private func cancel() {
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    private enum Problem: String, Error {
        case nothing = "There's nothing here EdgeNotes can save."
        case tooBig = "That's over 50 MB, too big for a note."
    }

    private typealias File = (name: String, data: Data)

    @MainActor
    private func share(_ items: [NSExtensionItem]) async throws {
        var texts: [String] = [], files: [File] = []
        var page = "", title = ""
        for item in items {
            title = item.attributedTitle?.string ?? item.attributedContentText?.string ?? title
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = try await url(from: provider, type: .fileURL) { files.append(try read(url)) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = try await url(from: provider, type: .url) { page = url.absoluteString }
                } else if let type = [UTType.image, .audio, .movie, .pdf]
                            .first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) {
                    files.append(try await load(provider, type: type))
                } else if provider.canLoadObject(ofClass: String.self) {
                    texts.append(try await string(from: provider))
                }
            }
        }

        let text = texts.joined(separator: "\n\n")
        // Without a page, the "title" is usually just the shared text again.
        if page.isEmpty || title == page { title = "" }
        title = String(title.prefix(Handoff.maxTitle))
        var body = text
        // Too long for a link: send it as a file so none of it is cut off.
        if text.count > Handoff.maxText {
            files.append(("Shared text.txt", Data(text.utf8)))
            body = ""
        }
        guard !body.isEmpty || !page.isEmpty || !files.isEmpty else { throw Problem.nothing }
        guard files.allSatisfy({ $0.data.count <= Handoff.maxFileBytes }) else { throw Problem.tooBig }

        var board: NSPasteboard?
        if !files.isEmpty {
            let new = NSPasteboard(name: .init(Handoff.pasteboardPrefix + UUID().uuidString))
            new.clearContents()
            new.writeObjects(files.map { file in
                let entry = NSPasteboardItem()
                entry.setData(file.data, forType: .init(Handoff.fileData))
                entry.setString(file.name, forType: .init(Handoff.fileName))
                return entry
            })
            board = new
        }
        guard let link = Handoff.addURL(title: title, text: body, url: page, pasteboard: board?.name.rawValue) else {
            throw Problem.nothing
        }
        do {
            // Sent to the app this extension lives in, not whoever else claims the scheme.
            let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let quietly = NSWorkspace.OpenConfiguration()
            quietly.activates = false
            _ = try await NSWorkspace.shared.open([link], withApplicationAt: app, configuration: quietly)
        } catch {
            board?.releaseGlobally()
            throw error
        }
    }

    private func url(from provider: NSItemProvider, type: UTType) async throws -> URL? {
        let item = try await provider.loadItem(forTypeIdentifier: type.identifier)
        return item as? URL ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
    }

    private func read(_ url: URL) throws -> File {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Checked before reading, so a huge file is never pulled into memory.
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size else { throw Problem.nothing } // a folder
        guard size <= Handoff.maxFileBytes else { throw Problem.tooBig }
        return (url.lastPathComponent, try Data(contentsOf: url))
    }

    private func load(_ provider: NSItemProvider, type: UTType) async throws -> File {
        // Keep the real format (png, m4a…) rather than the broad family.
        let exact = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: type) == true } ?? type.identifier
        let data: Data = try await withCheckedThrowingContinuation { done in
            _ = provider.loadDataRepresentation(forTypeIdentifier: exact) { data, error in
                if let data { done.resume(returning: data) } else { done.resume(throwing: error ?? Problem.nothing) }
            }
        }
        var name = provider.suggestedName ?? "Shared"
        if let ext = UTType(exact)?.preferredFilenameExtension, (name as NSString).pathExtension.isEmpty {
            name += ".\(ext)"
        }
        return (name, data)
    }

    private func string(from provider: NSItemProvider) async throws -> String {
        try await withCheckedThrowingContinuation { done in
            _ = provider.loadObject(ofClass: String.self) { text, error in
                if let text { done.resume(returning: text) } else { done.resume(throwing: error ?? Problem.nothing) }
            }
        }
    }
}
