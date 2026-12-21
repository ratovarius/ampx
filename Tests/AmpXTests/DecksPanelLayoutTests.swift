@testable import AmpX
import XCTest

/// Practice Decks plan Task 8: the FLX4 top panel traced from the manual, in panel pixels.
final class DecksPanelLayoutTests: XCTestCase {
    private let layout = DecksPanelLayout()

    private func centre(_ control: DecksControl) throws -> CGPoint {
        let rect = try XCTUnwrap(self.layout.controls.first { $0.0 == control }?.1)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    func testDeckTwoIsDeckOneShifted() throws {
        let one = try self.centre(.deck(0, .play))
        let two = try self.centre(.deck(1, .play))
        XCTAssertEqual(two.x - one.x, 790, accuracy: 1e-9)
        XCTAssertEqual(two.y - one.y, 0, accuracy: 1e-9)
    }

    func testCueCentreFromTheManual() throws {
        let cue = try self.centre(.deck(0, .cue))
        XCTAssertEqual(cue.x, 265 - 208, accuracy: 1e-9)
        XCTAssertEqual(cue.y, 904 - 380, accuracy: 1e-9)
    }

    func testHitFindsControls() {
        XCTAssertEqual(self.layout.hit(CGPoint(x: 265 - 208, y: 904 - 380)), .deck(0, .cue))
        XCTAssertEqual(self.layout.hit(CGPoint(x: 669 - 208, y: 600 - 380)), .inactive("MIC LEVEL"))
        XCTAssertEqual(self.layout.hit(CGPoint(x: 417 - 208 + 790, y: 662 - 380)), .deck(1, .jog))
        XCTAssertEqual(self.layout.hit(CGPoint(x: 333 - 208, y: 932 - 380)), .deck(0, .pad(1)))
        XCTAssertEqual(self.layout.hit(CGPoint(x: 500 - 208, y: 988 - 380)), .deck(0, .pad(8)))
        XCTAssertNil(self.layout.hit(CGPoint(x: 2, y: 2)))
    }

    func testRoundControlsHitInsideTheirCircleOnly() {
        // The jog's bounding box corner is outside the wheel.
        XCTAssertNil(self.layout.hit(CGPoint(x: 417 - 208 - 170, y: 662 - 380 - 170)))
    }

    func testEveryControlLiesInsideThePanel() {
        let panel = CGRect(origin: .zero, size: DecksPanelLayout.size)
        for (control, rect) in self.layout.controls {
            XCTAssertTrue(panel.contains(rect), "\(control) \(rect)")
        }
    }

    func testNoTwoActiveControlsOverlap() {
        let active = self.layout.items.filter(\.isActive)
        for (index, first) in active.enumerated() {
            for second in active[(index + 1)...] {
                XCTAssertFalse(first.overlaps(second), "\(first.control) overlaps \(second.control)")
            }
        }
    }

    func testInactiveControls() {
        let inactive = Set(self.layout.items.filter { !$0.isActive }.map(\.label))
        XCTAssertTrue(inactive.isSuperset(of: [
            "IN", "OUT", "4 BEAT/EXIT", "PAD FX1", "BEAT JUMP", "SAMPLER", "MIC LEVEL", "SMART CFX", "SMART FADER",
        ]))
        XCTAssertFalse(inactive.contains("HOT CUE"))
        XCTAssertFalse(inactive.contains("BEAT SYNC"))
    }
}
