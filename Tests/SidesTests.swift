import XCTest
@testable import EdgeNotes

final class SidesTests: XCTestCase {
    private func note(_ title: String, other: Bool = false) -> Note {
        var note = Note(title: title)
        note.otherSide = other
        return note
    }

    func testEachDeckShowsItsOwnNotesInStoreOrder() {
        let notes = [note("a"), note("b", other: true), note("c"), note("d", other: true)]
        XCTAssertEqual(deckCards(notes, otherSide: false).map(\.title), ["a", "c"])
        XCTAssertEqual(deckCards(notes, otherSide: true).map(\.title), ["b", "d"])
    }

    func testEachDeckHasItsOwnLimit() {
        let notes = (0..<20).map { note("\($0)", other: $0 >= 10) }
        XCTAssertEqual(deckCards(notes, otherSide: false).count, 8)
        XCTAssertEqual(deckCards(notes, otherSide: true).first?.title, "10")
        XCTAssertEqual(deckCards(notes, otherSide: true).count, 8)
    }

    func testADraggedCardTakesItsPlaceByAge() {
        let notes = [note("new", other: true), note("dragged"), note("old", other: true)]
        let cards = deckCards(notes, otherSide: true, landing: notes[1].id)
        XCTAssertEqual(cards.map(\.title), ["new", "dragged", "old"])
    }

    func testTheSecondDeckSitsAcrossFromTheMainOne() {
        XCTAssertEqual(Edge.right.forDeck(otherSide: false), .right)
        XCTAssertEqual(Edge.right.forDeck(otherSide: true), .left)
        XCTAssertEqual(Edge.left.forDeck(otherSide: true), .right)
    }

    func testDropFollowsTheHalfOfTheScreen() {
        XCTAssertFalse(dropsOnOtherSide(x: 900, midX: 500, mainEdge: .right))
        XCTAssertTrue(dropsOnOtherSide(x: 100, midX: 500, mainEdge: .right))
        XCTAssertFalse(dropsOnOtherSide(x: 100, midX: 500, mainEdge: .left))
        XCTAssertTrue(dropsOnOtherSide(x: 900, midX: 500, mainEdge: .left))
    }

    func testMoveTitleNamesTheDestination() {
        XCTAssertEqual(moveTitle(from: .right), "Move to Left Side")
        XCTAssertEqual(moveTitle(from: .left), "Move to Right Side")
    }
}
