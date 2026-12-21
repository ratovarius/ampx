@testable import AmpX
import XCTest

/// Rehearse Transitions spec § Design: lead-in, resume point and the caption.
final class RehearsalPlanTests: XCTestCase {
    private func plan(_ kind: MixPlan.Kind = .beatmatched(rate: 1, transition: .crossfade), out: Double = 200, in incoming: Double = 10,
                      length: Double = 32, bars: Int = 32) -> MixPlan {
        MixPlan(kind: kind, outgoingStart: out, incomingStart: incoming, length: length, blendBars: bars, switchTime: out + length / 2)
    }

    func testLeadInStart() {
        XCTAssertEqual(RehearsalPlan.leadInStart(self.plan(), outgoingRate: 1), 170, accuracy: 1e-9)
        XCTAssertEqual(RehearsalPlan.leadInStart(self.plan(), outgoingRate: 1.05), 168.5, accuracy: 1e-9)
        XCTAssertEqual(RehearsalPlan.leadInStart(self.plan(out: 20), outgoingRate: 1), 0)
    }

    func testResumeJump() {
        XCTAssertEqual(RehearsalPlan.resumeJump(self.plan(), outgoingRate: 1, incomingRate: 1.02), 10 + 32 * 1.02 + 15.3, accuracy: 1e-9)
    }

    func testCaption() throws {
        let grid = try XCTUnwrap(MixGrid(segments: [RekordboxBeat(start: 0, bpm: 124, meter: "4/4", beat: 1)], duration: 400))
        let caption = RehearsalPlan.caption(
            index: 3, count: 19,
            a: Track(title: "A", artist: "X"), b: Track(title: "B", artist: "Y"),
            plan: self.plan(out: 216.8), method: .introOutro,
            aGrid: grid, aKey: "8A", bKey: "9A", aBPM: 124, bBPM: 125.5
        )
        XCTAssertEqual(caption, "3/19  A → B  out bar 113 · 8A → 9A (+1) · 124.0 → 125.5 (+1.2%) · Intro/Outro 32 bars")
    }

    func testCrossfadeCaptionWithoutData() {
        let caption = RehearsalPlan.caption(
            index: 1, count: 2,
            a: Track(title: "A", artist: "X"), b: Track(title: "B", artist: "Y"),
            plan: self.plan(.crossfade, out: 194, length: 6, bars: 0), method: .lastPhrase,
            aGrid: nil, aKey: nil, bKey: nil, aBPM: nil, bBPM: nil
        )
        XCTAssertEqual(caption, "1/2  A → B  out 3:14 · Crossfade 6 s")
    }
}
