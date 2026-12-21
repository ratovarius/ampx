@testable import AmpX
import Carbon.HIToolbox
import XCTest

/// Practice Decks plan Task 10: the keyboard, by physical key.
final class DecksKeyMapTests: XCTestCase {
    func testDeckKeys() {
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_Z)), .cue(0))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_Comma)), .play(1))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_0)), .hotCue(1, 4))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_1)), .hotCue(0, 1))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_A)), .jog(0, -0.03))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_P)), .tempoStep(1, 0.05))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_D)), .faderStep(0, -0.05))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_N)), .headphonesCue(1))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_I)), .sync(1))
    }

    func testMixerKeys() {
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_Tab)), .load(0))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_Backslash)), .load(1))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_Space)), .crossfaderCentre)
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_LeftArrow)), .crossfader(-0.05))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_DownArrow)), .browse(1))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_Return)), .loadIdle)
    }

    func testLowKeys() {
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_R)), .lowStep(0, -0.05))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_T)), .lowStep(0, 0.05))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_Y)), .lowStep(1, -0.05))
        XCTAssertEqual(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_U)), .lowStep(1, 0.05))
        XCTAssertEqual(DecksKeyMap.label(for: .mixer(.low(0))), "R T")
    }

    func testUnmappedKey() {
        XCTAssertNil(DecksKeyMap.action(keyCode: UInt16(kVK_ANSI_G)))
    }

    func testNoKeyMapsTwice() {
        XCTAssertEqual(Set(DecksKeyMap.bindings.map(\.keyCode)).count, DecksKeyMap.bindings.count)
    }

    func testLabels() {
        XCTAssertEqual(DecksKeyMap.label(for: .deck(0, .cue)), "Z")
        XCTAssertEqual(DecksKeyMap.label(for: .deck(1, .pad(4))), "0")
        XCTAssertEqual(DecksKeyMap.label(for: .deck(0, .jog)), "A S")
        XCTAssertEqual(DecksKeyMap.label(for: .mixer(.load(1))), "\\")
        XCTAssertNil(DecksKeyMap.label(for: .inactive("MIC LEVEL")))
    }
}
