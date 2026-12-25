import XCTest
@testable import EdgeNotes

final class VoiceTests: XCTestCase {
    private let now = Date()
    private func later(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }

    private func recording() -> VoiceState {
        var state = VoiceState()
        XCTAssertEqual(state.press(microphone: .granted, speech: .granted, now: now), .start)
        return state
    }

    func testKeyRepeatStartsOnlyOnce() {
        var state = recording()
        XCTAssertEqual(state.press(microphone: .granted, speech: .granted, now: later(1)), .none)
        XCTAssertEqual(state.release(now: later(2)), .finish)
        XCTAssertEqual(state.release(now: later(2)), .none)
    }

    func testAShortTapIsThrownAway() {
        var state = recording()
        XCTAssertEqual(state.release(now: later(0.3)), .discard)
    }

    func testReleaseDuringThePermissionPromptNeverStartsARecording() {
        var state = VoiceState()
        XCTAssertEqual(state.press(microphone: .undecided, speech: .undecided, now: now), .ask)
        XCTAssertEqual(state.press(microphone: .undecided, speech: .undecided, now: now), .none)
        XCTAssertEqual(state.release(now: later(1)), .none)
        XCTAssertEqual(state.answered(microphone: true), .none)
        XCTAssertEqual(state.phase, .idle)
    }

    func testDenialIsReported() {
        var state = VoiceState()
        XCTAssertEqual(state.press(microphone: .denied, speech: .granted, now: now), .denied)
        _ = state.press(microphone: .undecided, speech: .granted, now: now)
        XCTAssertEqual(state.answered(microphone: false), .denied)
    }

    func testSpeechDenialStillRecords() {
        var state = VoiceState()
        XCTAssertEqual(state.press(microphone: .granted, speech: .denied, now: now), .start)
    }

    func testTheLimitSavesOnceAndWaitsForTheKeys() {
        var state = recording()
        XCTAssertEqual(state.tick(now: later(VoiceState.maximum - 1)), .none)
        XCTAssertEqual(state.tick(now: later(VoiceState.maximum)), .finish)
        XCTAssertEqual(state.tick(now: later(VoiceState.maximum + 1)), .none)
        XCTAssertEqual(state.press(microphone: .granted, speech: .granted, now: now), .none)
        XCTAssertEqual(state.release(now: now), .none)
        XCTAssertEqual(state.press(microphone: .granted, speech: .granted, now: now), .start)
    }

    func testTranscriptNeverOverwritesTheUsersWords() {
        var note = Note(body: VoiceNote.body(link: "[Recording](a.m4a)"))
        VoiceNote.apply("hello", to: &note)
        XCTAssertEqual(note.body, "hello\n\n[Recording](a.m4a)")

        note = Note(body: "my own words")
        VoiceNote.apply("hello", to: &note)
        XCTAssertEqual(note.body, "my own words\n\nhello")
        VoiceNote.apply(nil, to: &note)
        XCTAssertEqual(note.body, "my own words\n\nhello")

        note = Note(body: VoiceNote.body(link: "x"))
        VoiceNote.apply(nil, to: &note)
        XCTAssertEqual(note.body, "\(VoiceNote.failed)\n\nx")
    }
}
