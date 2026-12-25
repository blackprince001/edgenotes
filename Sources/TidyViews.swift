import SwiftUI

/// On a deck card whose note has something left to do.
struct TodoMarker: View {
    let note: Note
    @AppStorage("findTodos", store: prefs) private var find = true

    var body: some View {
        if find, Tidy.hasOpenTodos(note) {
            Image(systemName: "circle.inset.filled")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.black.opacity(0.65))
                .help("Has open to-dos")
                .accessibilityLabel("\(note.label) has open to-dos")
        }
    }
}

/// An open note's tags, what was added to it (with undo), and Summarise.
struct NoteExtras: View {
    @ObservedObject var store: Store
    let id: UUID
    @ObservedObject private var summaries = Summaries.shared
    @State private var adding = false
    @State private var newTag = ""
    @State private var hasKey = false
    @FocusState private var tagFocused: Bool

    var body: some View {
        let note = store.note(id) ?? Note()
        VStack(alignment: .leading, spacing: 6) {
            tags(note)
            actions(note)
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.black.opacity(0.55))
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .onAppear { hasKey = APIKey.exists }
    }

    private func tags(_ note: Note) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(note.tags, id: \.self) { tag in
                    HStack(spacing: 4) {
                        Text("#\(tag)")
                        Button { store.update(id) { $0.tags.removeAll { $0 == tag } } } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .help("Remove tag")
                        .accessibilityLabel("Remove tag \(tag)")
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.07), in: Capsule())
                }
                if adding {
                    TextField("tag", text: $newTag)
                        .textFieldStyle(.plain)
                        .frame(width: 90)
                        .focused($tagFocused)
                        .onSubmit(add)
                        .onChange(of: tagFocused) { _, focused in if !focused { add(); adding = false } }
                        .accessibilityLabel("New tag")
                } else {
                    Button { adding = true; DispatchQueue.main.async { tagFocused = true } } label: {
                        Label("Tag", systemImage: "plus")
                    }
                    .accessibilityLabel("Add a tag")
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func add() {
        let typed = newTag.split(separator: ",").compactMap { Tidy.cleanTag(String($0)) }
        newTag = ""
        guard !typed.isEmpty else { return }
        store.update(id) { note in
            for tag in typed where !note.tags.contains(tag) { note.tags.append(tag) }
        }
    }

    @ViewBuilder
    private func actions(_ note: Note) -> some View {
        let title = Tidy.titleWasSuggested(note), tags = !Tidy.suggestedTags(note).isEmpty
        let details = Tidy.hasUndoable(.link, in: note), summary = Tidy.hasUndoable(.summary, in: note)
        let canSummarise = hasKey && !note.isChecklist && !Tidy.userText(note).isEmpty
        if title || tags || details || summary {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    Text("Added for you. Undo:")
                    if title { undo("title") { Tidy.undoTitle(&$0) } }
                    if tags { undo("tags") { Tidy.undoTags(&$0) } }
                    if details { undo("link details") { Tidy.undoBlocks(.link, in: &$0) } }
                    if summary { undo("summary") { Tidy.undoBlocks(.summary, in: &$0) } }
                }
            }
            .scrollIndicators(.never)
        }
        if canSummarise {
            HStack(spacing: 12) { summarise(note) }
        }
        if let message = summaries.failed[id] {
            Text(message).lineLimit(3)
        }
    }

    private func undo(_ what: String, _ change: @escaping (inout Note) -> Void) -> some View {
        Button { store.update(id, change) } label: { Text(what).underline() }
            .help("Undo the added \(what)")
            .accessibilityLabel("Undo added \(what)")
    }

    @ViewBuilder
    private func summarise(_ note: Note) -> some View {
        if summaries.busy.contains(id) {
            Text("Summarising…")
        } else {
            Button { summaries.summarise(id, in: store, paper: nil) } label: {
                Label("Summarise", systemImage: "sparkles")
            }
            .help("Sends this note to Anthropic and adds a summary below it")
            if let paper = Tidy.links(in: Tidy.userText(note)).lazy.compactMap({ LinkLookup.arxivID($0.url) }).first,
               let pdf = URL(string: "https://arxiv.org/pdf/\(paper)") {
                Button { summaries.summarise(id, in: store, paper: pdf) } label: {
                    Label("Summarise paper", systemImage: "doc.text")
                }
                .help("Asks Claude to read the linked paper and adds a summary below the note")
            }
        }
    }
}
