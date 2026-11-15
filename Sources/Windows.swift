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
