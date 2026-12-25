import AppKit
import Combine
import SwiftUI

/// Which notes the All Notes list shows.
enum NoteFilter: String, CaseIterable {
    case all = "All", deck = "On the deck", archived = "Archived"

    func apply(_ notes: [Note], tag: String?) -> [Note] {
        notes.filter { note in
            (self == .all || note.archived == (self == .archived))
                && (tag.map { note.tags.contains($0) } ?? true)
        }
    }
}

/// A line or so of the note for its row: the first line with a word searched for, else the first one
/// that isn't already showing as the title.
func noteSnippet(_ note: Note, query: String) -> String {
    let lines = (note.items.map { $0.map(\.text) } ?? note.body.split(whereSeparator: \.isNewline).map(String.init))
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    let words = query.lowercased().split(separator: " ")
    let hit = lines.first { line in words.contains { line.lowercased().contains($0) } }
    return hit ?? lines.first { $0 != note.label } ?? ""
}

final class AllNotesModel: ObservableObject {
    let store: Store
    @Published var query = ""
    @Published var filter = NoteFilter.all
    @Published var tag: String?
    @Published var selection: UUID? {
        didSet {
            if visible { store.browsingID = selection }
            if oldValue != selection { dropIfEmptied(oldValue) }
        }
    }
    /// Whether the window is open.
    var visible = false { didSet { store.browsingID = visible ? selection : nil } }
    @Published private(set) var results: [UUID] = []
    /// Goes up to send the keyboard to the search field.
    @Published var focusSearch = 0

    private let queue = DispatchQueue(label: "work.pkab.edgenotes.search", qos: .userInitiated)
    private var generation = 0
    private var subs = Set<AnyCancellable>()

    init(store: Store) {
        self.store = store
        // A new search starts from its best match; other changes keep the selection.
        Publishers.CombineLatest3($query.removeDuplicates(), $filter.removeDuplicates(), $tag.removeDuplicates())
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.update(selectFirst: true) }
            .store(in: &subs)
        store.$notes
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.update(selectFirst: false) }
            .store(in: &subs)
        update(selectFirst: true)
    }

    /// Meaning search can take a moment, so anything typed is searched off the main thread.
    private func update(selectFirst: Bool) {
        generation += 1
        let mine = generation
        let notes = filter.apply(store.notes, tag: tag), query = query
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return show(NoteSearch.exact("", in: notes), selectFirst: selectFirst)
        }
        queue.async { [weak self] in
            let found = NoteSearch.search(query, in: notes)
            DispatchQueue.main.async {
                if self?.generation == mine { self?.show(found, selectFirst: selectFirst) }
            }
        }
    }

    private func show(_ notes: [Note], selectFirst: Bool) {
        let ids = notes.map(\.id)
        if ids != results { results = ids }
        // A note being edited can stop matching; it stays beside the list until something else is picked.
        let gone = selection.map { store.note($0) == nil } ?? true
        if gone || (selectFirst && !ids.contains(where: { $0 == selection })) { selection = ids.first }
    }

    func move(by offset: Int) {
        guard !results.isEmpty else { return }
        let current = selection.flatMap { results.firstIndex(of: $0) }
        let next = current.map { min(max($0 + offset, 0), results.count - 1) } ?? 0
        selection = results[next]
    }

    /// Text deleted to nothing here has no file any more, so the note goes, as it would from the deck.
    func dropIfEmptied(_ id: UUID?) {
        if let id, id != store.openID, store.note(id)?.isEmpty == true { store.delete(id) }
    }
}

final class AllNotesController: NSObject, NSWindowDelegate {
    unowned let app: AppDelegate
    private var window: NSWindow?
    private var model: AllNotesModel?

    init(app: AppDelegate) { self.app = app }

    func show() {
        SearchIndexer.shared.watch(app.store)
        if window == nil { build() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        model?.visible = true
        model?.focusSearch += 1
    }

    private func build() {
        let model = AllNotesModel(store: app.store)
        let view = AllNotesView(
            model: model, store: model.store,
            open: { [weak self] id in self?.open(id) },
            newNote: { [weak self] in self?.app.newNote() },
            archive: { [weak self] id in self?.setArchived(id) },
            remove: { [weak self] id in self?.delete(id) },
            dismiss: { [weak self] in self?.window?.performClose(nil) }
        )
        let window = AllNotesWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        window.title = "All Notes"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentMinSize = NSSize(width: 640, height: 380)
        window.delegate = self
        window.center()
        if !NotesFolder.isSandbox { window.setFrameAutosaveName("AllNotes") }
        self.window = window
        self.model = model
    }

    func windowWillClose(_ notification: Notification) {
        model?.visible = false
        model?.dropIfEmptied(model?.selection)
        app.store.save()
    }

    private func open(_ id: UUID) {
        // Asking the app to open the note that is already out would put it away.
        if app.store.openID == id, let panel = app.notePanel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
        } else {
            app.openNote(id)
        }
    }

    /// Archives or brings back. The open note is put away first, the same way its own button does it.
    private func setArchived(_ id: UUID) {
        guard let note = app.store.note(id) else { return }
        if app.store.openID == id, !note.archived { return app.archiveNote() }
        app.store.update(id) { $0.archived.toggle() }
    }

    private func delete(_ id: UUID) {
        // The app's delete closes the note window, so only use it when this note is the one in it.
        if app.store.openID == id { return app.deleteNote(id) }
        guard let note = app.store.note(id) else { return }
        if !note.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Delete “\(note.label)”?"
            alert.informativeText = "This can't be undone."
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        app.store.delete(id)
    }
}

/// The app's hidden menu sends ⌘W to the deck's note, so this window takes it first.
private final class AllNotesWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

// MARK: - Views

struct AllNotesView: View {
    @ObservedObject var model: AllNotesModel
    @ObservedObject var store: Store
    var open: (UUID) -> Void
    var newNote: () -> Void
    var archive: (UUID) -> Void
    var remove: (UUID) -> Void
    var dismiss: () -> Void

    @AppStorage("showRelated", store: prefs) private var showRelated = true

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 300)
                .background(Color.primary.opacity(0.06)) // the tone, not a line, sets the list apart
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 640, minHeight: 380)
    }

    private var sidebar: some View {
        VStack(spacing: 10) {
            SearchField(text: $model.query, focus: model.focusSearch,
                        move: model.move(by:),
                        submit: { if let id = model.selection { open(id) } },
                        cancel: dismiss)
                .padding(.horizontal, 14)
                .padding(.top, 14)
            Picker("Show", selection: $model.filter) {
                ForEach(NoteFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 14)
            if let tag = model.tag {
                Button { model.tag = nil } label: {
                    Label("Tag: \(tag)", systemImage: "xmark.circle.fill").font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop filtering by tag \(tag)")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
            }
            list
            Toggle("Show related notes on open notes", isOn: $showRelated)
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            List(selection: $model.selection) {
                ForEach(model.results, id: \.self) { id in
                    if let note = store.note(id) {
                        row(note).listRowSeparator(.hidden)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: UUID.self) { ids in
                if let id = ids.first, let note = store.note(id) {
                    Button(note.archived ? "Unarchive and Open" : "Open on Deck") { open(id) }
                    Button(note.archived ? "Unarchive" : "Archive") { archive(id) }
                    Button("Delete…") { remove(id) }
                }
            } primaryAction: { ids in
                if let id = ids.first { open(id) }
            }
            .onDeleteCommand { if let id = model.selection { remove(id) } }
            .onChange(of: model.selection) { _, id in if let id { scroll.scrollTo(id) } }
            .overlay { if model.results.isEmpty { emptyList } }
        }
    }

    @ViewBuilder private var emptyList: some View {
        if store.notes.isEmpty {
            ContentUnavailableView {
                Label("No notes yet", systemImage: "note.text")
            } description: {
                Text("Press ⌥⌘N anywhere to write one.")
            } actions: {
                Button("New Note", action: newNote)
            }
        } else if !model.query.isEmpty {
            ContentUnavailableView("Nothing found", systemImage: "magnifyingglass",
                                   description: Text(model.filter == .all && model.tag == nil
                                       ? "Try other words."
                                       : "Try other words, or show all notes."))
        } else if model.filter == .archived {
            ContentUnavailableView("Nothing archived", systemImage: "archivebox",
                                   description: Text("Archiving a note takes it off the deck and keeps it here."))
        } else {
            ContentUnavailableView("No notes here", systemImage: "tray",
                                   description: Text("Choose All to see every note."))
        }
    }

    private func row(_ note: Note) -> some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 3)
                .fill(noteColor(note.color))
                .frame(width: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(note.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                let snippet = noteSnippet(note, query: model.query)
                if !snippet.isEmpty {
                    Text(snippet).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 6) {
                    if note.archived { Label("Archived", systemImage: "archivebox") }
                    Text(note.updated, format: .relative(presentation: .named))
                    tags(note)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    private func tags(_ note: Note) -> some View {
        ForEach(note.tags, id: \.self) { tag in
            Button { model.tag = tag } label: {
                Text("#\(tag)").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("Show notes tagged \(tag)")
            .accessibilityLabel("Filter by tag \(tag)")
        }
    }

    @ViewBuilder private var detail: some View {
        if let id = model.selection, let note = store.note(id) {
            NoteDetail(store: store, id: id) {
                VStack(alignment: .leading, spacing: 10) {
                    if !note.tags.isEmpty { HStack(spacing: 8) { tags(note) } }
                    if note.archived {
                        Text("Archived. Opening it puts it back on the deck.").font(.system(size: 12))
                    }
                    HStack(spacing: 10) {
                        Button(note.archived ? "Unarchive and Open" : "Open on Deck") { open(id) }
                        Button(note.archived ? "Unarchive" : "Archive") { archive(id) }
                        Spacer()
                        Button("Delete…") { remove(id) }
                    }
                }
            }
            .id(id)
        } else {
            Text(store.notes.isEmpty ? "Your notes will show here." : "Pick a note to read it.")
                .foregroundStyle(.secondary)
        }
    }
}

/// The selected note, editable through the same store as the deck, so the two can't disagree.
private struct NoteDetail<Footer: View>: View {
    @ObservedObject var store: Store
    let id: UUID
    @ViewBuilder var footer: Footer
    @FocusState private var focusedItem: UUID?

    private func text(_ path: WritableKeyPath<Note, String>) -> Binding<String> {
        Binding(
            get: { store.note(id)?[keyPath: path] ?? "" },
            // Text fields write back on focus too, which must not count as an edit.
            set: { value in
                if store.note(id)?[keyPath: path] != value { store.update(id) { $0[keyPath: path] = value } }
            }
        )
    }

    var body: some View {
        let note = store.note(id) ?? Note()
        VStack(alignment: .leading, spacing: 12) {
            TextField("Title", text: text(\.title))
                .textFieldStyle(.plain)
                .font(.custom("Excalifont", size: 24))
                .padding(.horizontal, 24)
                .padding(.top, 22)
            if note.isChecklist {
                ChecklistEditor(store: store, id: id, focused: $focusedItem)
                    .padding(.horizontal, 8)
            } else {
                TextEditor(text: text(\.body))
                    .font(noteFont(size: note.fontSize))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 19)
                    .accessibilityLabel("Note text")
            }
            footer
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
        }
        .foregroundStyle(.black.opacity(0.85))
        .tint(.black)
        .background(noteColor(note.color))
        .environment(\.colorScheme, .light)
    }
}

/// A search field that hands the arrow keys, Return and Esc on to the list.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    /// Goes up each time the field should take the keyboard.
    var focus: Int
    var move: (Int) -> Void
    var submit: () -> Void
    var cancel: () -> Void

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search words or meaning"
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Search notes")
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.focus != focus {
            context.coordinator.focus = focus
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField
        var focus = 0
        init(parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.insertNewline(_:)): parent.submit()
            case #selector(NSResponder.cancelOperation(_:)):
                if parent.text.isEmpty { parent.cancel() } else { parent.text = ""; control.stringValue = "" }
            default: return false
            }
            return true
        }
    }
}
