import XCTest
@testable import EdgeNotes

/// Opening a note must work whatever was left behind by sleep, lock or a screen change.
final class OpenNoteTests: XCTestCase {
    private let id = UUID()

    func testASecondClickClosesOnlyANoteThatCanBeSeen() {
        XCTAssertEqual(openAction(id, openID: id, panelVisible: true, panelOnScreen: true), .close)
        XCTAssertEqual(openAction(id, openID: id, panelVisible: true, panelOnScreen: false), .switchTo)
        XCTAssertEqual(openAction(id, openID: id, panelVisible: false, panelOnScreen: false), .present)
    }

    func testNoLeftoverStateTurnsAClickIntoNothing() {
        for openID in [nil, id, UUID()] {
            for visible in [true, false] {
                for onScreen in [true, false] where !(openID == id && visible && onScreen) {
                    XCTAssertNotEqual(openAction(id, openID: openID, panelVisible: visible, panelOnScreen: onScreen), .close)
                }
            }
        }
        // A window left up with no note in it, as after a slide that was cut off.
        XCTAssertEqual(openAction(id, openID: nil, panelVisible: true, panelOnScreen: true), .present)
    }

    func testOnScreenNeedsEnoughOfTheWindow() {
        let screens = [NSRect(x: 0, y: 0, width: 1440, height: 900)]
        XCTAssertTrue(isOnScreen(NSRect(x: 1020, y: 300, width: 440, height: 320), screens: screens))
        XCTAssertFalse(isOnScreen(NSRect(x: -420, y: 300, width: 440, height: 320), screens: screens))
        XCTAssertFalse(isOnScreen(NSRect(x: 100, y: 100, width: 440, height: 320), screens: []))
    }

    func testARefusedOrReversedActivationLeavesTheNoteUp() {
        XCTAssertFalse(resignPutsNoteAway(activeSince: nil, now: 100))
        XCTAssertFalse(resignPutsNoteAway(activeSince: 99.9, now: 100))
        XCTAssertTrue(resignPutsNoteAway(activeSince: 90, now: 100))
    }
}
