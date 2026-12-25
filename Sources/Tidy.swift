import Combine
import Foundation

/// Tidies notes once they've gone quiet: link details, then a title and tags.
///
/// Only notes created or edited after the first run are touched. What has been looked at is
/// remembered on this Mac; what has been suggested is marked in the note, so it syncs.
final class Tidier {
    let store: Store
    private let defaults: UserDefaults
    private let quiet: TimeInterval
    private let suggest: (String) async -> Suggestion?
    private let lookUp: (URL) async -> LinkDetails?
    private var timer: DispatchWorkItem?
    private var working = false
    private var subs = Set<AnyCancellable>()

    init(store: Store, defaults: UserDefaults = prefs, quiet: TimeInterval = 3,
         suggest: @escaping (String) async -> Suggestion? = Suggester.suggest,
         lookUp: @escaping (URL) async -> LinkDetails? = LinkLookup.details) {
        self.store = store
        self.defaults = defaults
        self.quiet = quiet
        self.suggest = suggest
        self.lookUp = lookUp
    }

    private func on(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }

    private var seen: [String: String] {
        get { defaults.dictionary(forKey: "tidySeen") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "tidySeen") }
    }

    func start() {
        if defaults.object(forKey: "tidySince") == nil { defaults.set(Date(), forKey: "tidySince") }
        store.$notes.sink { [weak self] _ in self?.schedule() }.store(in: &subs)
        store.$openID.sink { [weak self] _ in self?.schedule() }.store(in: &subs)
        store.$browsingID.sink { [weak self] _ in self?.schedule() }.store(in: &subs)
    }

    private func schedule(after delay: TimeInterval? = nil) {
        timer?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.next() }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (delay ?? quiet), execute: work)
    }

    /// Takes one waiting note at a time.
    private func next() {
        guard !working else { return }
        let since = defaults.object(forKey: "tidySince") as? Date ?? Date()
        let seen = seen
        let waiting = store.notes.filter {
            !$0.archived && !$0.isEmpty && !$0.body.contains(VoiceNote.pending) && $0.updated > since && $0.id != store.openID && $0.id != store.browsingID
                && seen[$0.id.uuidString] != Tidy.contentHash($0)
        }
        guard let note = waiting.first(where: { Date().timeIntervalSince($0.updated) >= quiet }) else {
            if !waiting.isEmpty { schedule() }
            return
        }
        working = true
        Task { @MainActor in
            await tidy(note)
            working = false
            schedule()
        }
    }

    @MainActor private func tidy(_ note: Note) async {
        var found: [((url: URL, written: String), LinkDetails)] = []
        if on("lookUpLinks") {
            for link in Tidy.newLinks(note).prefix(3) {
                if let details = await lookUp(link.url) { found.append((link, details)) }
            }
        }

        let wantsTitle = on("suggestTitles") && note.title.isEmpty && !Tidy.isDone("title", in: note)
        let wantsTags = on("suggestTags") && note.tags.isEmpty && !Tidy.isDone("tags", in: note)
        var suggestion: Suggestion?
        if wantsTitle || wantsTags {
            if !Tidy.isThin(Tidy.prose(note)) {
                suggestion = await suggest(Tidy.withoutAttachments(Tidy.userText(note)))
            } else if let title = found.first?.1.title {
                suggestion = Suggestion(title: title, tags: []) // a bare link is named after its page
            }
        }

        // The user may have come back while we waited. Then their note is theirs; try again later.
        guard let current = store.note(note.id), store.openID != note.id, store.browsingID != note.id, current.updated == note.updated else { return }
        var tidied = current
        for (link, details) in found { Tidy.addDetails(details, for: link, to: &tidied) }
        Tidy.apply(title: wantsTitle ? suggestion?.title.flatMap(Tidy.cleanTitle) : nil,
                   tags: wantsTags ? Tidy.cleanTags(suggestion?.tags ?? []) : [], to: &tidied)
        seen[note.id.uuidString] = Tidy.contentHash(note)
        if tidied != current { store.update(note.id) { $0 = tidied } }
    }
}
