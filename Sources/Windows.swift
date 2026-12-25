import AppKit
import QuartzCore
import SwiftUI

final class NotePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class DeckHost: NSHostingView<DeckView> {
    var onHover: ((Bool) -> Void)?
    /// Pointer position measured from the top corner on the screen-edge side, or nil when it leaves.
    var onMove: ((CGPoint?) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    /// Which side the screen edge is on, so positions can be measured from it.
    var edgeIsRight: () -> Bool = { true }

    private func report(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let fromTop = isFlipped ? point.y : bounds.height - point.y
        onMove?(CGPoint(x: edgeIsRight() ? bounds.width - point.x : point.x, y: fromTop))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true); report(event) }
    override func mouseMoved(with event: NSEvent) { report(event) }
    override func mouseExited(with event: NSEvent) { onHover?(false); onMove?(nil) }
}

/// Moves a window with a damped spring. Starting a new run replaces the old one.
final class WindowSpring {
    private var timer: Timer?

    func cancel() { timer?.invalidate(); timer = nil }

    var isRunning: Bool { timer != nil }

    func run(_ window: NSWindow, to target: NSRect, response: Double, damping: Double,
             done: (() -> Void)? = nil) {
        cancel()
        let from = window.frame
        let start = CACurrentMediaTime()
        let omega = 2 * Double.pi / response
        let settle = response * (damping >= 1 ? 1.1 : 1.7)
        func mix(_ a: CGFloat, _ b: CGFloat, _ p: Double) -> CGFloat { a + (b - a) * p }
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            let t = CACurrentMediaTime() - start
            var p: Double
            if damping >= 1 {
                p = 1 - exp(-omega * t) * (1 + omega * t)
            } else {
                let wd = omega * (1 - damping * damping).squareRoot()
                p = 1 - exp(-damping * omega * t) * (cos(wd * t) + damping * omega / wd * sin(wd * t))
            }
            if t >= settle { p = 1 }
            // Width and height ease without overshoot; only the position springs.
            let q = min(p, 1)
            let height = mix(from.height, target.height, q)
            let top = mix(from.maxY, target.maxY, p)
            window.setFrame(NSRect(x: mix(from.minX, target.minX, p), y: top - height,
                                   width: mix(from.width, target.width, q), height: height), display: true)
            if t >= settle {
                timer.invalidate()
                self?.timer = nil
                done?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

/// The screen the decks and notes live on.
var screenArea: NSRect { NSScreen.screens.first?.visibleFrame ?? .zero }

/// One fan of cards at a screen edge: the main deck, or the second one across from it.
final class Deck: ObservableObject {
    /// Holds the notes marked for the side opposite the main deck.
    let otherSide: Bool
    @Published var expanded = false
    /// Card under the pointer; it lifts out a little.
    @Published var hoveredID: UUID?
    /// True while the whole deck is being dragged to a new place.
    @Published var dragging = false
    /// A card dragged over from the other deck, which would land here.
    @Published var landingID: UUID?
    /// A card being carried by the pointer; its place in the deck stays blank.
    @Published var liftedID: UUID?

    private let store: Store
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    let spring = WindowSpring()
    var hovering = false
    /// Where the pointer holds the deck while it is dragged.
    var dragOffset: CGSize?
    /// Hide Deck is on.
    var hidden = false
    /// Whether the cards should be fanned out; the app knows about notes and settings.
    var wantsExpanded: () -> Bool = { false }
    private var shrinkTask: DispatchWorkItem?

    init(store: Store, otherSide: Bool) {
        self.store = store
        self.otherSide = otherSide
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.worksWhenModal = true // so a click can bring a forgotten alert back into view
    }

    var edge: Edge { store.edge.forDeck(otherSide: otherSide) }
    var cards: [Note] { deckCards(store.active, otherSide: otherSide) }
    /// The second deck only has a window while there is something to put in it.
    private var isNeeded: Bool { !otherSide || !cards.isEmpty || landingID != nil }

    /// The deck hangs from a fixed point near the top of the screen and grows downward,
    /// so adding or removing a note never shifts the others.
    func frame(expanded: Bool) -> NSRect {
        let area = screenArea
        let count = deckCards(store.active, otherSide: otherSide, landing: landingID).count
        let size = CGSize(width: expanded ? deckWidth : 24,
                          height: deckHeight(count, expanded: expanded, plus: !otherSide))
        let top = area.maxY - area.height * store.deckTop
        return NSRect(x: edge == .right ? area.maxX - size.width : area.minX,
                      y: max(area.minY + 8, top - size.height),
                      width: size.width, height: size.height)
    }

    /// The screen rectangle of a note's whole card, part of it past the edge; nil if it has no card here.
    func cardFrame(for id: UUID) -> NSRect? {
        let cards = self.cards
        guard !NSScreen.screens.isEmpty, let index = cards.firstIndex(where: { $0.id == id }) else { return nil }
        let inset = (cardWidth - cardTuck) + CGFloat(index) * 2.5
        let area = screenArea
        let top = frame(expanded: true).maxY - deckTopPad - CGFloat(index) * deckStep(cards.count)
        return NSRect(x: edge == .right ? area.maxX - inset : area.minX + inset - cardWidth,
                      y: top - cardHeight, width: cardWidth, height: cardHeight)
    }

    /// Works out which card is under the pointer so it can lift.
    func pointerMoved(_ point: CGPoint?) {
        var hit: UUID?
        if let point, expanded {
            let notes = cards
            let step = deckStep(notes.count)
            for (index, note) in notes.enumerated() {
                let top = deckTopPad + CGFloat(index) * step
                let reach = cardWidth - cardTuck + CGFloat(index) * 2.5 + 14 // from the screen edge
                if point.y >= top, point.y < top + cardHeight, point.x <= reach { hit = note.id }
            }
        }
        if hoveredID != hit { hoveredID = hit }
    }

    func refresh() {
        let want = wantsExpanded()
        layout()
        guard want != expanded else { return }
        if want {
            DispatchQueue.main.async { [weak self] in self?.expanded = true }
        } else {
            expanded = false
            hoveredID = nil
        }
    }

    /// Grows at once; shrinks, or goes away, only after the cards have finished moving.
    func layout() {
        if hidden {
            shrinkTask?.cancel()
            panel.orderOut(nil)
            return
        }
        // With no screen (around sleep and wake) there is nothing to measure from.
        guard !NSScreen.screens.isEmpty, dragOffset == nil, !spring.isRunning else { return }
        shrinkTask?.cancel()
        shrinkTask = nil
        guard isNeeded else {
            if panel.isVisible {
                after(0.45) { deck in
                    deck.panel.orderOut(nil)
                    deck.hovering = false // no exit event comes from a window that has gone
                    deck.hoveredID = nil
                }
            }
            return
        }
        let want = frame(expanded: wantsExpanded())
        let current = panel.frame
        if !panel.isVisible {
            panel.setFrame(want, display: true)
            panel.orderFrontRegardless()
        } else if want.width < current.width || want.height < current.height {
            panel.setFrame(want.union(current), display: true)
            after(0.45) { deck in deck.panel.setFrame(deck.frame(expanded: deck.wantsExpanded()), display: true) }
        } else {
            panel.setFrame(want, display: true)
        }
    }

    private func after(_ delay: Double, _ work: @escaping (Deck) -> Void) {
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.dragOffset == nil, !self.spring.isRunning else { return }
            self.shrinkTask = nil
            work(self)
        }
        shrinkTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    /// Springs to where the deck now belongs, after it was dropped or its edge changed.
    func settle() {
        guard panel.isVisible, !hidden, !NSScreen.screens.isEmpty else { return layout() }
        shrinkTask?.cancel()
        spring.run(panel, to: frame(expanded: wantsExpanded()), response: 0.3, damping: 0.8) { [weak self] in
            self?.layout()
        }
    }

    /// Forgets a drag or slide that was cut off, by sleep for one, and never finished.
    func reset() {
        spring.cancel()
        shrinkTask?.cancel()
        shrinkTask = nil
        dragOffset = nil
        dragging = false
        hovering = false
        hoveredID = nil
        landingID = nil
        liftedID = nil
    }
}

// MARK: - Opening decisions

enum OpenAction: Equatable { case close, switchTo, present }

/// What clicking a note should do. Only a note the user can actually see is put away by a second click,
/// so no leftover state can turn a click into nothing.
func openAction(_ id: UUID, openID: UUID?, panelVisible: Bool, panelOnScreen: Bool) -> OpenAction {
    guard panelVisible, let openID else { return .present }
    return openID == id && panelOnScreen ? .close : .switchTo
}

/// Whether enough of a window is on some screen to be seen and used.
func isOnScreen(_ frame: NSRect, screens: [NSRect]) -> Bool {
    screens.contains {
        let seen = $0.intersection(frame)
        return seen.width >= 100 && seen.height >= 100
    }
}

/// Switching away puts the note away, but only if EdgeNotes had really been in front.
/// macOS can refuse an activation, or take it straight back, as a note opens.
func resignPutsNoteAway(activeSince: TimeInterval?, now: TimeInterval) -> Bool {
    guard let activeSince else { return false }
    return now - activeSince >= 0.5
}
