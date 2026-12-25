import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = Store()
    lazy var decks = [Deck(store: store, otherSide: false), Deck(store: store, otherSide: true)]
    private var mainDeck: Deck { decks[0] }
    private func deck(otherSide: Bool) -> Deck { decks[otherSide ? 1 : 0] }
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
        buildDecks()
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
            .sink { [weak self] _ in self?.notesChanged() }
            .store(in: &subs)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.screenChanged()
        }

        // First run: open a note so there is something to see.
        if store.active.isEmpty { newNote() }

        // Clicking anywhere outside EdgeNotes, or switching to another app, puts the note away.
        installClickMonitor()
        watchActivation()
        watchWake()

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

    // MARK: Staying in step with the Mac

    private var clickMonitor: Any?
    /// When EdgeNotes last came to the front, or nil while it isn't there.
    private var activeSince: TimeInterval?

    /// Global monitors only see clicks meant for other apps, so clicks on a deck or note are safe.
    private func installClickMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closeNote()
        }
    }

    private func watchActivation() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.activeSince = ProcessInfo.processInfo.systemUptime
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let since = self.activeSince
            self.activeSince = nil
            if resignPutsNoteAway(activeSince: since, now: ProcessInfo.processInfo.systemUptime) { self.closeNote() }
        }
    }

    private func watchWake() {
        let names = [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification]
        for name in names {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.recover()
            }
        }
    }

    /// Sleep, lock and user switching can cut a drag or a slide off half way. Start again from what is true:
    /// the open note, if any, stays open with its text and size; everything in flight is forgotten.
    private func recover() {
        cancelCardDrag()
        if let panel = notePanel, panel.isVisible { rememberSize(of: panel) }
        spring.cancel()
        retracting = false
        decks.forEach { $0.reset() }
        buildDeckViews() // stale gesture and tracking state goes with the old views
        installClickMonitor()
        if let id = store.openID, let note = store.note(id), let panel = notePanel {
            outSide = note.otherSide
            store.hiddenCardID = id
            panel.orderFrontRegardless() // without taking the keyboard from whatever is in front
            if !NSScreen.screens.isEmpty { panel.setFrame(openFrame(for: id), display: true) }
        } else {
            notePanel?.orderOut(nil)
            store.openID = nil
            store.hiddenCardID = nil
        }
        refreshDeck()
    }

    // MARK: Decks

    private func buildDecks() {
        applySpaceBehaviour()
        for deck in decks {
            deck.wantsExpanded = { [weak self, unowned deck] in self?.wantsExpanded(deck) ?? false }
        }
        buildDeckViews()
    }

    private func buildDeckViews() {
        for deck in decks {
            let host = DeckHost(rootView: DeckView(
                store: store,
                deck: deck,
                open: { [weak self] id in self?.openNote(id) },
                add: { [weak self] in self?.newNote() },
                addChecklist: { [weak self] in self?.newChecklist() },
                drag: { [weak self] event in self?.dragDeck(event) },
                dragCard: { [weak self, unowned deck] id, event in self?.dragCard(id, from: deck, event) }
            ))
            host.sizingOptions = []
            host.onHover = { [weak self, unowned deck] inside in
                deck.hovering = inside
                self?.refreshDeck()
            }
            host.onMove = { [unowned deck] point in deck.pointerMoved(point) }
            host.edgeIsRight = { [unowned deck] in deck.edge != .left }
            deck.panel.contentView = host
        }
    }

    private let spring = WindowSpring()
    private var retracting = false
    private var confirmingDelete = false
    /// The side of the card whose note is out of the deck.
    private var outSide = false

    /// The main deck follows the pointer while dragged, then snaps to whichever side it was dropped nearer.
    /// The second deck swaps to the edge it left.
    private func dragDeck(_ event: DeckDrag) {
        let deck = mainDeck
        switch event {
        case .moved(let mouse):
            if deck.dragOffset == nil {
                closeNote()
                deck.hoveredID = nil
                deck.dragging = true
                deck.dragOffset = CGSize(width: mouse.x - deck.panel.frame.minX, height: deck.panel.frame.maxY - mouse.y)
            }
            guard let offset = deck.dragOffset else { return }
            deck.spring.cancel()
            deck.panel.setFrameTopLeftPoint(NSPoint(x: mouse.x - offset.width, y: mouse.y + offset.height))
        case .ended(let mouse):
            guard deck.dragOffset != nil else { return }
            deck.dragOffset = nil
            deck.dragging = false
            guard !NSScreen.screens.isEmpty else { return refreshDeck() }
            store.edge = mouse.x < screenArea.midX ? .left : .right
            let top = (screenArea.maxY - deck.panel.frame.maxY) / screenArea.height
            store.deckTop = min(max(top, 0), 0.6)
            decks.forEach { $0.settle() }
        }
    }

    /// Ends a deck drag whose release never arrived.
    private func dropStrayDeckDrag() {
        guard mainDeck.dragOffset != nil else { return }
        mainDeck.reset()
        refreshDeck()
    }

    @objc private func moveDeckLeft() { moveDeck(to: .left) }
    @objc private func moveDeckRight() { moveDeck(to: .right) }

    private func moveDeck(to edge: Edge) {
        guard store.edge != edge else { return }
        closeNote()
        store.edge = edge
        decks.forEach { $0.settle() }
    }

    // MARK: Dragging one card across

    private struct CardDrag {
        let id: UUID
        let source: Deck
        let panel: NSPanel
        /// From the pointer to the corner of the carried window.
        let offset: CGSize
    }

    private var cardDrag: CardDrag?
    private let cardSpring = WindowSpring()
    /// The window being sprung into place after a drop.
    private var settlingCard: NSPanel?
    private let cardMargin: CGFloat = 20 // room for the carried card's shadow

    private func dragCard(_ id: UUID, from source: Deck, _ event: DeckDrag) {
        switch event {
        case .moved(let mouse):
            if cardDrag == nil { liftCard(id, from: source, at: mouse) }
            guard let drag = cardDrag, drag.id == id else { return }
            drag.panel.setFrameOrigin(NSPoint(x: mouse.x + drag.offset.width, y: mouse.y + drag.offset.height))
            let other = dropsOnOtherSide(x: mouse.x, midX: screenArea.midX, mainEdge: store.edge)
            let landing = deck(otherSide: other) === drag.source ? nil : id
            let far = deck(otherSide: !drag.source.otherSide)
            guard far.landingID != landing else { return }
            far.landingID = landing
            refreshDeck()
        case .ended(let mouse):
            guard let drag = cardDrag, drag.id == id else { return }
            dropCard(drag, otherSide: dropsOnOtherSide(x: mouse.x, midX: screenArea.midX, mainEdge: store.edge))
        }
    }

    private func liftCard(_ id: UUID, from source: Deck, at mouse: NSPoint) {
        guard let note = store.note(id), let card = source.cardFrame(for: id) else { return }
        cancelCardDrag()
        closeNote()
        let frame = card.insetBy(dx: -cardMargin, dy: -cardMargin)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = spaceBehaviour
        panel.contentView = NSHostingView(rootView: DraggedCard(note: note, edge: source.edge))
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        cardDrag = CardDrag(id: id, source: source, panel: panel,
                            offset: CGSize(width: frame.minX - mouse.x, height: frame.minY - mouse.y))
        source.hoveredID = nil
        source.liftedID = id
        refreshDeck()
    }

    /// Puts the card in its new place, or springs it back to the old one.
    private func dropCard(_ drag: CardDrag, otherSide: Bool) {
        cardDrag = nil
        let target = deck(otherSide: otherSide)
        decks.forEach { $0.landingID = nil; $0.liftedID = nil }
        target.liftedID = drag.id
        if target !== drag.source { store.update(drag.id) { $0.otherSide = otherSide } }
        refreshDeck()
        settlingCard = drag.panel
        guard let card = target.cardFrame(for: drag.id) else { return finishSettling() }
        glide(drag.panel, to: card.insetBy(dx: -cardMargin, dy: -cardMargin), with: cardSpring) { [weak self] in
            self?.finishSettling()
        }
    }

    private func finishSettling() {
        cardSpring.cancel()
        guard let panel = settlingCard else { return }
        settlingCard = nil
        panel.orderOut(nil)
        decks.forEach { $0.liftedID = nil }
        refreshDeck()
    }

    /// Drops everything about a card in the air without moving its note.
    private func cancelCardDrag() {
        finishSettling()
        guard let drag = cardDrag else { return }
        cardDrag = nil
        drag.panel.orderOut(nil)
        decks.forEach { $0.landingID = nil; $0.liftedID = nil }
        refreshDeck()
    }

    /// Springs a window across, or just puts it there when Reduce Motion is on.
    private func glide(_ window: NSWindow, to frame: NSRect, with spring: WindowSpring, done: (() -> Void)? = nil) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            spring.cancel()
            window.setFrame(frame, display: true)
            done?()
        } else {
            spring.run(window, to: frame, response: 0.32, damping: 0.85, done: done)
        }
    }

    // MARK: Deck settings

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
        decks.forEach { $0.panel.collectionBehavior = spaceBehaviour }
        notePanel?.collectionBehavior = spaceBehaviour
    }

    @objc private func toggleHideInFullScreen() {
        hideInFullScreen.toggle()
        applySpaceBehaviour()
    }

    /// Tucks the decks away completely; the menu bar icon and ⌃⌥⌘H bring them back.
    private var deckHidden = false

    @objc private func toggleHidden() {
        deckHidden.toggle()
        if deckHidden {
            cancelCardDrag()
            dropStrayDeckDrag()
            closeNote()
        }
        decks.forEach { $0.hidden = deckHidden; $0.layout() }
        statusItem.button?.appearsDisabled = deckHidden
    }

    @objc private func toggleKeepOpen() {
        keepOpen.toggle()
        refreshDeck()
    }

    /// Fanned out while kept open, under the pointer, while dragging, or while a note is out of the deck.
    private func wantsExpanded(_ deck: Deck) -> Bool {
        keepOpen || deck.hovering || deck.dragging || deck.landingID != nil || deck.liftedID != nil
            || (store.hiddenCardID != nil && outSide == deck.otherSide)
    }

    private func refreshDeck() {
        decks.forEach { $0.refresh() }
    }

    private func notesChanged() {
        // A card being dragged can be deleted or pushed off its deck by another device; its gesture then never ends.
        if let drag = cardDrag, !drag.source.cards.contains(where: { $0.id == drag.id }) { cancelCardDrag() }
        followOpenNote()
        refreshDeck()
    }

    private func screenChanged() {
        guard !NSScreen.screens.isEmpty else { return }
        cancelCardDrag()
        refreshDeck()
        if let openID = store.openID, let panel = notePanel, panel.isVisible, !retracting, !spring.isRunning {
            panel.setFrame(openFrame(for: openID), display: true)
        }
    }

    /// Glides the open note across when it is moved to the other side.
    private func followOpenNote() {
        guard let id = store.openID, let note = store.note(id), note.otherSide != outSide,
              let panel = notePanel, panel.isVisible, !retracting, !NSScreen.screens.isEmpty else { return }
        rememberSize(of: panel)
        outSide = note.otherSide
        glide(panel, to: openFrame(for: id), with: spring)
    }

    private var noteSize: CGSize {
        let saved = prefs
        let width = saved.double(forKey: "noteWidth"), height = saved.double(forKey: "noteHeight")
        return CGSize(width: width > 0 ? width : 440, height: height > 0 ? height : 320)
    }

    private func edge(of id: UUID?) -> Edge {
        store.edge.forDeck(otherSide: id.flatMap(store.note)?.otherSide ?? outSide)
    }

    /// The inner (screen-facing) top corner of a note's card, or nil if it has no card in a deck.
    private func cardCorner(for id: UUID) -> NSPoint? {
        guard let note = store.note(id),
              let card = deck(otherSide: note.otherSide).cardFrame(for: id) else { return nil }
        return NSPoint(x: edge(of: id) == .right ? card.minX : card.maxX, y: card.maxY)
    }

    /// Where an open note rests: pulled clear of its deck, level with its card,
    /// the end nearest the screen edge tucked under the other cards.
    private func openFrame(for id: UUID) -> NSRect {
        let size = noteSize, area = screenArea
        let top = min(cardCorner(for: id)?.y ?? area.maxY - area.height * store.deckTop, area.maxY)
        let x = edge(of: id) == .right ? area.maxX - size.width + noteTuck : area.minX - noteTuck
        return NSRect(x: x, y: max(top - size.height, area.minY + 12), width: size.width, height: size.height)
    }

    /// Where a note sits when it is in the deck: exactly over its own card, and the same height.
    private func tuckedFrame(for id: UUID?, panel: NSWindow) -> NSRect {
        let width = panel.frame.width, area = screenArea
        let right = edge(of: id) == .right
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
        if bringAlertForward() { return }
        openNote(store.add().id)
    }

    @objc func newChecklist() {
        if bringAlertForward() { return }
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
        if bringAlertForward() { return }
        cancelCardDrag()
        dropStrayDeckDrag()
        if deckHidden { toggleHidden() } // opening a note brings the deck back
        let visible = notePanel?.isVisible == true
        let action = openAction(id, openID: store.openID, panelVisible: visible,
                                panelOnScreen: visible && panelIsOnScreen)
        // Clicking the open note's card puts it back in the deck.
        if action == .close { return closeNote() }
        if store.note(id)?.archived == true { store.update(id) { $0.archived = false } }
        lastID = id
        if NSApp.isActive, activeSince == nil { activeSince = ProcessInfo.processInfo.systemUptime }
        if action == .switchTo, let panel = notePanel {
            switchNote(to: id, in: panel)
        } else {
            present(id)
        }
        checkShown(id)
    }

    /// A forgotten alert or folder picker blocks every other click, so bring it to the front instead.
    private func bringAlertForward() -> Bool {
        guard let modal = NSApp.modalWindow else { return false }
        NSApp.activate(ignoringOtherApps: true)
        modal.makeKeyAndOrderFront(nil)
        return true
    }

    private var panelIsOnScreen: Bool {
        guard let panel = notePanel else { return false }
        return isOnScreen(panel.frame, screens: NSScreen.screens.map(\.frame))
    }

    private var shownCheck: DispatchWorkItem?

    /// After the slide, makes sure the note can actually be seen. If not, builds the window again, once.
    private func checkShown(_ id: UUID) {
        shownCheck?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.store.openID == id, !NSScreen.screens.isEmpty,
                  !(self.notePanel?.isVisible == true && self.panelIsOnScreen) else { return }
            NSLog("EdgeNotes: note did not show. visible=%d frame=%@ screens=%@ active=%d spring=%d hidden=%d",
                  self.notePanel?.isVisible == true ? 1 : 0, NSStringFromRect(self.notePanel?.frame ?? .zero),
                  NSScreen.screens.map { NSStringFromRect($0.frame) }.joined(separator: " "),
                  NSApp.isActive ? 1 : 0, self.spring.isRunning ? 1 : 0, self.deckHidden ? 1 : 0)
            self.spring.cancel()
            self.notePanel?.orderOut(nil)
            self.notePanel = nil
            let panel = self.makeNotePanel()
            panel.contentView = self.noteContent(for: id)
            panel.makeKeyAndOrderFront(nil)
            panel.setFrame(self.openFrame(for: id), display: true) // after ordering, so macOS doesn't nudge it
        }
        shownCheck = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: task)
    }

    /// Swaps the open note in place and glides the window level with the new card.
    /// No trip back into the deck, so switching feels instant.
    private func switchNote(to id: UUID, in panel: NSWindow) {
        retracting = false
        rememberSize(of: panel)
        if let old = store.openID, old != id { dropIfEmpty(old) }
        store.save()
        let side = store.note(id)?.otherSide ?? false
        let crossing = side != outSide
        outSide = side
        store.openID = id
        store.hiddenCardID = id
        refreshDeck()
        panel.contentView = noteContent(for: id)
        guard !NSScreen.screens.isEmpty else { return }
        panel.makeKeyAndOrderFront(nil)
        // From the other side, it slides out of its own deck rather than flying across the screen.
        if crossing {
            spring.cancel()
            panel.setFrame(tuckedFrame(for: id, panel: panel), display: true)
        }
        spring.run(panel, to: openFrame(for: id), response: crossing ? 0.32 : 0.22, damping: crossing ? 0.78 : 0.88)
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
        // Mid-slide, or with the screen gone, the window is not at its real size.
        guard !spring.isRunning, isOnScreen(panel.frame, screens: NSScreen.screens.map(\.frame)) else { return }
        prefs.set(panel.frame.width, forKey: "noteWidth")
        prefs.set(panel.frame.height, forKey: "noteHeight")
    }

    private func makeNotePanel() -> NotePanel {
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
        return panel
    }

    private func present(_ id: UUID) {
        guard let note = store.note(id) else { return refreshDeck() }
        let wasRetractingSameCard = retracting && notePanel?.isVisible == true && store.hiddenCardID == id
        retracting = false
        outSide = note.otherSide
        store.openID = id
        store.hiddenCardID = id
        refreshDeck()

        let panel = notePanel ?? makeNotePanel()
        panel.contentView = noteContent(for: id)
        // No screen to slide onto; waking puts the note up.
        guard !NSScreen.screens.isEmpty else { return }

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
        guard !NSScreen.screens.isEmpty else {
            spring.cancel()
            panel.orderOut(nil)
            retracting = false
            store.hiddenCardID = nil
            return then()
        }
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
