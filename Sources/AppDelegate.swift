import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = Store()
    var deck: NSPanel!
    var notePanel: NotePanel?
    var statusItem: NSStatusItem!
    var lastID: UUID?
    var subs = Set<AnyCancellable>()

    // Each feature lives in its own file.
    lazy var capture = CaptureController(app: self)
    lazy var allNotes = AllNotesController(app: self)
    lazy var tidier = Tidier(store: store)
    lazy var voice = VoiceController(app: self)
    lazy var settings = SettingsController(app: self)
    lazy var inbox = Inbox(store: store)

    func applicationDidFinishLaunching(_ notification: Notification) {
        registerBundledFont()
        buildMainMenu()
        buildDeck()
        buildStatusItem()
        refreshDeck()

        HotKeys.install()
        HotKeys.register(key: kVK_ANSI_N, modifiers: cmdKey | optionKey) { [weak self] in self?.newNote() }
        HotKeys.register(key: kVK_ANSI_O, modifiers: cmdKey | optionKey) { [weak self] in self?.reopenLast() }
        HotKeys.register(key: kVK_ANSI_H, modifiers: cmdKey | optionKey | controlKey) { [weak self] in self?.toggleHidden() }
        HotKeys.register(key: kVK_Space, modifiers: optionKey | shiftKey) { [weak self] in self?.showCapture() }
        HotKeys.register(key: kVK_ANSI_L, modifiers: cmdKey | optionKey) { [weak self] in self?.showAllNotes() }
        HotKeys.register(key: kVK_ANSI_V, modifiers: cmdKey | optionKey | controlKey,
                         onRelease: { [weak self] in self?.voice.stop() }) { [weak self] in self?.voice.start() }
        tidier.start()
        inbox.start()

        store.$notes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.layoutDeck() }
            .store(in: &subs)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.layoutDeck(repositionOpenNote: true)
        }

        // First run: open a note so there is something to see.
        if store.active.isEmpty { newNote() }

        // Clicking anywhere outside EdgeNotes, or switching to another app, puts the note away.
        // Global monitors only see clicks meant for other apps, so clicks on the deck or note are safe.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closeNote()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.closeNote() }

        // Esc closes the open note; ⌘↩ completes it.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.notePanel?.isKeyWindow == true else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == UInt16(kVK_Escape) {
                self.closeNote()
                return nil
            }
            let isReturn = event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter)
            if isReturn, mods == .command {
                self.closeNote()
                return nil
            }
            return event
        }
    }

    func applicationWillTerminate(_ notification: Notification) { store.save() }

    // MARK: Deck

    private func buildDeck() {
        deck = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                       backing: .buffered, defer: false)
        deck.isOpaque = false
        deck.backgroundColor = .clear
        deck.hasShadow = false
        deck.level = .statusBar
        deck.hidesOnDeactivate = false
        applySpaceBehaviour()

        let host = DeckHost(rootView: DeckView(
            store: store,
            open: { [weak self] id in self?.openNote(id) },
            add: { [weak self] in self?.newNote() },
            addChecklist: { [weak self] in self?.newChecklist() },
            drag: { [weak self] event in self?.dragDeck(event) }
        ))
        host.sizingOptions = []
        host.onHover = { [weak self] inside in self?.setExpanded(inside) }
        host.onMove = { [weak self] point in self?.pointerMoved(point) }
        host.edgeIsRight = { [weak self] in self?.store.edge != .left }
        deck.contentView = host
        layoutDeck()
        deck.orderFrontRegardless()
    }

    private var hovering = false
    private let spring = WindowSpring()
    private let deckSpring = WindowSpring()
    private var dragOffset: CGSize?
    private var shrinkDeckTask: DispatchWorkItem?
    private var retracting = false
    private var confirmingDelete = false

    private var area: NSRect { NSScreen.screens.first?.visibleFrame ?? .zero }

    /// The deck follows the pointer while dragged, then snaps to whichever side it was dropped nearer.
    private func dragDeck(_ event: DeckDrag) {
        switch event {
        case .moved(let mouse):
            if dragOffset == nil {
                closeNote()
                store.hoveredID = nil
                store.dragging = true
                dragOffset = CGSize(width: mouse.x - deck.frame.minX, height: deck.frame.maxY - mouse.y)
            }
            guard let offset = dragOffset else { return }
            deckSpring.cancel()
            deck.setFrameTopLeftPoint(NSPoint(x: mouse.x - offset.width, y: mouse.y + offset.height))
        case .ended(let mouse):
            guard dragOffset != nil else { return }
            dragOffset = nil
            store.edge = mouse.x < area.midX ? .left : .right
            let top = (area.maxY - deck.frame.maxY) / area.height
            store.deckTop = min(max(top, 0), 0.6)
            store.dragging = false
            deckSpring.run(deck, to: deckFrame(expanded: wantsExpanded), response: 0.3, damping: 0.8) { [weak self] in self?.layoutDeck() }
        }
    }

    @objc private func moveDeckLeft() { moveDeck(to: .left) }
    @objc private func moveDeckRight() { moveDeck(to: .right) }

    private func moveDeck(to edge: Edge) {
        guard store.edge != edge else { return }
        closeNote()
        store.edge = edge
        deckSpring.run(deck, to: deckFrame(expanded: wantsExpanded), response: 0.3, damping: 0.8) { [weak self] in self?.layoutDeck() }
    }

    /// Cards stay fanned out at the edge all the time. On unless turned off from the menu.
    private var keepOpen: Bool {
        get { prefs.object(forKey: "keepOpen") as? Bool ?? true }
        set { prefs.set(newValue, forKey: "keepOpen") }
    }

    /// Leaves full-screen apps alone unless turned off from the menu.
    private var hideInFullScreen: Bool {
        get { prefs.object(forKey: "hideInFullScreen") as? Bool ?? true }
        set { prefs.set(newValue, forKey: "hideInFullScreen") }
    }

    /// Without .fullScreenAuxiliary, macOS keeps a window out of full-screen spaces by itself.
    private var spaceBehaviour: NSWindow.CollectionBehavior {
        hideInFullScreen ? [.canJoinAllSpaces, .stationary] : [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    private func applySpaceBehaviour() {
        deck.collectionBehavior = spaceBehaviour
        notePanel?.collectionBehavior = spaceBehaviour
    }

    @objc private func toggleHideInFullScreen() {
        hideInFullScreen.toggle()
        applySpaceBehaviour()
    }

    /// Tucks the deck away completely; the menu bar icon and ⌃⌥⌘H bring it back.
    private var deckHidden = false

    @objc private func toggleHidden() {
        deckHidden.toggle()
        if deckHidden {
            closeNote()
            deck.orderOut(nil)
        } else {
            deck.orderFrontRegardless()
        }
        statusItem.button?.appearsDisabled = deckHidden
    }

    @objc private func toggleKeepOpen() {
        keepOpen.toggle()
        refreshDeck()
    }

    private func setExpanded(_ inside: Bool) {
        hovering = inside
        refreshDeck()
    }

    /// Works out which card is under the pointer so it can lift.
    private func pointerMoved(_ point: CGPoint?) {
        var hit: UUID?
        if let point, store.expanded {
            let notes = Array(store.active.prefix(deckLimit))
            let step = deckStep(notes.count)
            for (index, note) in notes.enumerated() {
                let top = deckTopPad + CGFloat(index) * step
                let reach = cardWidth - cardTuck + CGFloat(index) * 2.5 + 14 // from the screen edge
                if point.y >= top, point.y < top + cardHeight, point.x <= reach { hit = note.id }
            }
        }
        if store.hoveredID != hit { store.hoveredID = hit }
    }

    /// Fanned out while kept open, under the pointer, while dragging, or while a note is out of the deck.
    private var wantsExpanded: Bool { keepOpen || hovering || store.hiddenCardID != nil || store.dragging }

    private func refreshDeck() {
        let expanded = wantsExpanded
        layoutDeck()
        guard expanded != store.expanded else { return }
        if expanded {
            DispatchQueue.main.async { [weak self] in self?.store.expanded = true }
        } else {
            store.expanded = false
            store.hoveredID = nil
        }
    }

    /// The deck hangs from a fixed point near the top of the screen and grows downward,
    /// so adding or removing a note never shifts the others.
    private func deckFrame(expanded: Bool) -> NSRect {
        let count = min(store.active.count, deckLimit)
        let size = CGSize(width: expanded ? deckWidth : 24, height: deckHeight(count, expanded: expanded))
        let top = area.maxY - area.height * store.deckTop
        return NSRect(x: store.edge == .right ? area.maxX - size.width : area.minX,
                      y: max(area.minY + 8, top - size.height),
                      width: size.width, height: size.height)
    }

    /// Grows at once; shrinks only after the cards have finished moving.
    private func layoutDeck(repositionOpenNote: Bool = false) {
        guard dragOffset == nil, !deckSpring.isRunning else { return }
        shrinkDeckTask?.cancel()
        shrinkDeckTask = nil
        let want = deckFrame(expanded: wantsExpanded)
        let current = deck.frame
        if current.width > 0, want.width < current.width || want.height < current.height {
            deck.setFrame(want.union(current), display: true)
            let task = DispatchWorkItem { [weak self] in
                guard let self, self.dragOffset == nil, !self.deckSpring.isRunning else { return }
                self.shrinkDeckTask = nil
                self.deck.setFrame(self.deckFrame(expanded: self.wantsExpanded), display: true)
            }
            shrinkDeckTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: task)
        } else {
            deck.setFrame(want, display: true)
        }
        if repositionOpenNote, let openID = store.openID, let panel = notePanel, panel.isVisible,
           !retracting, !spring.isRunning {
            panel.setFrame(openFrame(for: openID), display: true)
        }
    }

    private var noteSize: CGSize {
        let saved = prefs
        let width = saved.double(forKey: "noteWidth"), height = saved.double(forKey: "noteHeight")
        return CGSize(width: width > 0 ? width : 440, height: height > 0 ? height : 320)
    }

    /// The inner (screen-facing) top corner of a note's card, or nil if it has no card in the deck.
    private func cardCorner(for id: UUID) -> NSPoint? {
        let active = Array(store.active.prefix(deckLimit))
        guard let index = active.firstIndex(where: { $0.id == id }) else { return nil }
        let inset = (cardWidth - cardTuck) + CGFloat(index) * 2.5
        return NSPoint(x: store.edge == .right ? area.maxX - inset : area.minX + inset,
                       y: deckFrame(expanded: true).maxY - deckTopPad - CGFloat(index) * deckStep(active.count))
    }

    /// Where an open note rests: pulled clear of the deck, level with its card,
    /// the end nearest the screen edge tucked under the other cards.
    private func openFrame(for id: UUID) -> NSRect {
        let size = noteSize
        let top = min(cardCorner(for: id)?.y ?? area.maxY - area.height * store.deckTop, area.maxY)
        let x = store.edge == .right ? area.maxX - size.width + noteTuck : area.minX - noteTuck
        return NSRect(x: x, y: max(top - size.height, area.minY + 12), width: size.width, height: size.height)
    }

    /// Where a note sits when it is in the deck: exactly over its own card, and the same height.
    private func tuckedFrame(for id: UUID?, panel: NSWindow) -> NSRect {
        let width = panel.frame.width
        let right = store.edge == .right
        if let id, let corner = cardCorner(for: id) {
            return NSRect(x: right ? corner.x : corner.x - width, y: corner.y - cardHeight,
                          width: width, height: cardHeight)
        }
        return NSRect(x: right ? area.maxX - 20 : area.minX + 20 - width, y: panel.frame.maxY - cardHeight,
                      width: width, height: cardHeight)
    }

    // MARK: Notes

    @objc func showCapture() { capture.show() }
    @objc func showAllNotes() { allNotes.show() }
    @objc func showSettings() { settings.show() }

    @objc func newNote() {
        openNote(store.add().id)
    }

    @objc func newChecklist() {
        openNote(store.add(checklist: true).id)
    }

    @objc func reopenLast() {
        if let id = lastID, let note = store.note(id), !note.archived {
            openNote(id)
        } else if let note = store.active.max(by: { $0.updated < $1.updated }) {
            openNote(note.id)
        } else {
            newNote()
        }
    }

    func openNote(_ id: UUID) {
        if deckHidden { toggleHidden() } // opening a note brings the deck back
        // Clicking the open note's card puts it back in the deck.
        if store.openID == id, notePanel?.isVisible == true { return closeNote() }
        if store.note(id)?.archived == true { store.update(id) { $0.archived = false } }
        lastID = id
        if let panel = notePanel, panel.isVisible, store.openID != nil {
            switchNote(to: id, in: panel)
        } else {
            present(id)
        }
    }

    /// Swaps the open note in place and glides the window level with the new card.
    /// No trip back into the deck, so switching feels instant.
    private func switchNote(to id: UUID, in panel: NSWindow) {
        retracting = false
        rememberSize(of: panel)
        if let old = store.openID { dropIfEmpty(old) }
        store.save()
        store.openID = id
        store.hiddenCardID = id
        refreshDeck()
        panel.contentView = noteContent(for: id)
        panel.makeKeyAndOrderFront(nil)
        spring.run(panel, to: openFrame(for: id), response: 0.22, damping: 0.88)
    }

    private func noteContent(for id: UUID) -> NSView {
        NSHostingView(rootView: NoteView(
            store: store, id: id,
            close: { [weak self] in self?.closeNote() },
            archive: { [weak self] in self?.archiveNote() },
            remove: { [weak self] in self?.deleteNote(id) }
        ).id(id))
    }

    private func rememberSize(of panel: NSWindow) {
        guard !spring.isRunning else { return } // mid-slide the window is not at its real size
        prefs.set(panel.frame.width, forKey: "noteWidth")
        prefs.set(panel.frame.height, forKey: "noteHeight")
    }

    private func present(_ id: UUID) {
        guard store.note(id) != nil else { return refreshDeck() }
        let wasRetractingSameCard = retracting && store.hiddenCardID == id
        retracting = false
        store.openID = id
        store.hiddenCardID = id
        refreshDeck()

        if notePanel == nil {
            let panel = NotePanel(contentRect: NSRect(origin: .zero, size: noteSize),
                                  styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            panel.titlebarAppearsTransparent = true
            panel.titleVisibility = .hidden
            [.closeButton, .miniaturizeButton, .zoomButton].forEach {
                panel.standardWindowButton($0)?.isHidden = true
            }
            panel.isMovableByWindowBackground = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.minSize = NSSize(width: 300, height: 150)
            panel.collectionBehavior = spaceBehaviour
            notePanel = panel
        }
        guard let panel = notePanel else { return }
        panel.contentView = noteContent(for: id)

        // The note starts exactly over its card, which hides, so the card itself seems to slide out.
        if !wasRetractingSameCard {
            panel.setFrame(NSRect(origin: .zero, size: noteSize), display: false)
            panel.setFrame(tuckedFrame(for: id, panel: panel), display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        spring.run(panel, to: openFrame(for: id), response: 0.32, damping: 0.78)
    }

    /// Slides the note back onto its card, then hides the window and shows the card again.
    private func retract(_ panel: NSWindow, then: @escaping () -> Void) {
        retracting = true
        rememberSize(of: panel)
        let home = tuckedFrame(for: store.hiddenCardID, panel: panel)
        if let id = store.openID { dropIfEmpty(id) }
        store.openID = nil
        store.save()
        spring.run(panel, to: home, response: 0.22, damping: 1) { [weak self] in
            panel.orderOut(nil)
            self?.retracting = false
            self?.store.hiddenCardID = nil
            then()
        }
    }

    /// Takes the open note off the deck; it stays under Archived in the menu bar.
    /// An empty note is just closed, since there is nothing to keep.
    @objc func archiveNote() {
        guard let id = store.openID, let note = store.note(id) else { return }
        if !note.isEmpty { store.update(id) { $0.archived = true } }
        if lastID == id { lastID = nil }
        closeNote()
    }

    @objc func closeNote() {
        guard let panel = notePanel, panel.isVisible, !retracting, !confirmingDelete else { return }
        retract(panel) { [weak self] in self?.refreshDeck() }
    }

    private func dropIfEmpty(_ id: UUID) {
        if store.note(id)?.isEmpty == true { store.delete(id) }
    }

    func deleteNote(_ id: UUID) {
        guard let note = store.note(id) else { return }
        if !note.isEmpty {
            confirmingDelete = true
            let alert = NSAlert()
            alert.messageText = "Delete “\(note.label)”?"
            alert.informativeText = "This can't be undone."
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            let response = alert.runModal()
            confirmingDelete = false
            guard response == .alertFirstButtonReturn else { return }
        }
        retracting = false
        spring.cancel()
        notePanel?.orderOut(nil)
        store.openID = nil
        store.hiddenCardID = nil
        store.delete(id)
        refreshDeck()
    }

    // MARK: Menus

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "EdgeNotes")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: "New Note  ⌥⌘N", action: #selector(newNote), keyEquivalent: "").target = self
        menu.addItem(withTitle: "New Checklist", action: #selector(newChecklist), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quick Capture  ⇧⌥Space", action: #selector(showCapture), keyEquivalent: "").target = self
        menu.addItem(withTitle: "All Notes  ⌥⌘L", action: #selector(showAllNotes), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reopen Last Note  ⌥⌘O", action: #selector(reopenLast), keyEquivalent: "").target = self
        menu.addItem(.separator())
        for note in store.active { menu.addItem(item(for: note)) }
        if !store.archived.isEmpty {
            let sub = NSMenu()
            for note in store.archived { sub.addItem(item(for: note)) }
            let parent = NSMenuItem(title: "Archived", action: nil, keyEquivalent: "")
            parent.submenu = sub
            menu.addItem(.separator())
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        let left = menu.addItem(withTitle: "Deck on Left Edge", action: #selector(moveDeckLeft), keyEquivalent: "")
        left.target = self
        left.state = store.edge == .left ? .on : .off
        let right = menu.addItem(withTitle: "Deck on Right Edge", action: #selector(moveDeckRight), keyEquivalent: "")
        right.target = self
        right.state = store.edge == .right ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        let folderItem = NSMenuItem(title: "Notes Folder", action: nil, keyEquivalent: "")
        let folderMenu = NSMenu()
        let path = folderMenu.addItem(withTitle: store.folder.path.replacingOccurrences(
            of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"), action: nil, keyEquivalent: "")
        path.isEnabled = false
        folderMenu.addItem(withTitle: "Show in Finder", action: #selector(showFolder), keyEquivalent: "").target = self
        folderMenu.addItem(withTitle: "Choose Folder…", action: #selector(chooseFolder), keyEquivalent: "").target = self
        if let iCloud = NotesFolder.iCloud, iCloud.standardizedFileURL != store.folder.standardizedFileURL {
            folderMenu.addItem(withTitle: "Use iCloud Drive", action: #selector(useICloud), keyEquivalent: "").target = self
        }
        folderItem.submenu = folderMenu
        menu.addItem(folderItem)
        let hide = menu.addItem(withTitle: "Hide Deck  ⌃⌥⌘H", action: #selector(toggleHidden), keyEquivalent: "")
        hide.target = self
        hide.state = deckHidden ? .on : .off
        let fullScreen = menu.addItem(withTitle: "Hide in Full Screen", action: #selector(toggleHideInFullScreen),
                                      keyEquivalent: "")
        fullScreen.target = self
        fullScreen.state = hideInFullScreen ? .on : .off
        let keep = menu.addItem(withTitle: "Keep Deck Open", action: #selector(toggleKeepOpen), keyEquivalent: "")
        keep.target = self
        keep.state = keepOpen ? .on : .off
        menu.addItem(withTitle: "Quit EdgeNotes", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func showFolder() { NSWorkspace.shared.activateFileViewerSelecting([store.folder]) }

    @objc private func useICloud() {
        closeNote()
        if let iCloud = NotesFolder.iCloud { store.move(to: iCloud) }
    }

    @objc private func chooseFolder() {
        closeNote()
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        panel.message = "Notes are kept here as Markdown files. Your current notes are copied in."
        panel.directoryURL = store.folder
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { store.move(to: url) }
    }

    private func item(for note: Note) -> NSMenuItem {
        let title = note.progress.map { "\(note.menuLabel)  \($0)" } ?? note.menuLabel
        let item = NSMenuItem(title: title, action: #selector(menuOpen(_:)), keyEquivalent: "")
        if note.isChecklist { item.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "Checklist") }
        item.target = self
        item.representedObject = note.id
        return item
    }

    @objc private func menuOpen(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { openNote(id) }
    }

    // The menu bar is never shown, but it is what makes ⌘C, ⌘V, ⌘Z and ⌘W work in a note.
    private func buildMainMenu() {
        let main = NSMenu()

        let app = NSMenu()
        app.addItem(withTitle: "Quit EdgeNotes", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "EdgeNotes", action: nil, keyEquivalent: "").submenu = app

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "New Note", action: #selector(newNote), keyEquivalent: "n").target = self
        file.addItem(withTitle: "New Checklist", action: #selector(newChecklist), keyEquivalent: "N").target = self
        file.addItem(withTitle: "Close", action: #selector(closeNote), keyEquivalent: "w").target = self
        main.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = file

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit

        NSApp.mainMenu = main
    }
}
