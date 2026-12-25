import Combine
import SwiftUI

/// Keeps the search index up with the notes while the app runs, off the main thread.
/// Changes from other devices arrive through the store like any other.
final class SearchIndexer: ObservableObject {
    static let shared = SearchIndexer()

    /// Goes up each time the index has caught up.
    @Published private(set) var revision = 0
    private let queue = DispatchQueue(label: "work.pkab.edgenotes.index", qos: .utility)
    private var watching: AnyCancellable?

    func watch(_ store: Store) {
        guard watching == nil else { return }
        watching = store.$notes
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] notes in
                self?.queue.async {
                    NoteSearch.shared.refresh(notes, prune: true)
                    DispatchQueue.main.async { self?.revision += 1 }
                }
            }
    }
}

/// Puts the related notes under an open note's writing.
struct RelatedNotes: ViewModifier {
    let store: Store
    let id: UUID
    let toolbarShown: Bool
    let hasRoom: Bool

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            RelatedBar(store: store, id: id, toolbarShown: toolbarShown, hasRoom: hasRoom)
        }
    }
}

/// Two or three notes about the same thing, along the bottom of an open note.
private struct RelatedBar: View {
    @ObservedObject var store: Store
    let id: UUID
    /// The note's buttons sit below this bar. It holds its place when they tuck away,
    /// so it never moves out from under the pointer.
    let toolbarShown: Bool
    let hasRoom: Bool

    @ObservedObject private var indexer = SearchIndexer.shared
    @AppStorage("showRelated", store: prefs) private var show = true
    @State private var related: [UUID] = []

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 0) // keeps the task below alive while there is nothing to show
            let notes = related.compactMap { store.note($0) }
            if show, hasRoom, !notes.isEmpty {
                HStack(spacing: 6) {
                    ForEach(notes) { chip($0) }
                    Spacer(minLength: 0)
                    Button { show = false } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).padding(4)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.black.opacity(0.4))
                    .help("Hide related notes. Turn them back on in All Notes (⌥⌘L).")
                    .accessibilityLabel("Hide related notes")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .padding(.bottom, toolbarShown ? 0 : 32)
            }
        }
        .task(id: "\(show) \(indexer.revision)") {
            guard show else { return }
            indexer.watch(store)
            let notes = store.notes, id = id
            let found = await Task.detached { NoteSearch.shared.related(to: id, in: notes).map(\.id) }.value
            if !Task.isCancelled { related = found }
        }
    }

    private func chip(_ note: Note) -> some View {
        Button {
            // Next turn of the run loop: opening a note replaces this view.
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.openNote(note.id) }
        } label: {
            HStack(spacing: 4) {
                if note.archived { Image(systemName: "archivebox").font(.system(size: 9)) }
                Text(note.label).lineLimit(1).truncationMode(.tail)
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(noteColor(note.color), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.25)))
        }
        .buttonStyle(.plain)
        .help(note.archived ? "\(note.label) (archived; opening puts it back on the deck)" : note.label)
        .accessibilityLabel("Open related note \(note.label)")
    }
}
