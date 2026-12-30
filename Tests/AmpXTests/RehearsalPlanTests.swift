@testable import AmpX
import XCTest

/// Rehearse Transitions spec § Design: lead-in, resume point and the caption.
final class RehearsalPlanTests: XCTestCase {
    private func plan(
        _ kind: MixPlan.Kind = .beatmatched(rate: 1, transition: .crossfade),
        out: Double = 200,
        in incoming: Double = 10,
        length: Double = 32,
        bars: Int = 32
    ) -> MixPlan {
        MixPlan(kind: kind, outgoingStart: out, incomingStart: incoming, length: length, blendBars: bars, switchTime: out + length / 2)
    }

    func testLeadInStart() {
        XCTAssertEqual(RehearsalPlan.leadInStart(self.plan()), 170, accuracy: 1e-9)
        XCTAssertEqual(RehearsalPlan.leadInStart(self.plan(out: 20)), 0)
    }

    func testResumeJump() {
        XCTAssertEqual(RehearsalPlan.resumeJump(self.plan(), incomingRate: 1.02), 10 + 32 * 1.02 + 15.3, accuracy: 1e-9)
    }

    func testCaption() throws {
        let grid = try XCTUnwrap(MixGrid(segments: [RekordboxBeat(start: 0, bpm: 124, meter: "4/4", beat: 1)], duration: 400))
        let caption = RehearsalPlan.caption(
            index: 3, count: 19,
            a: .init(track: Track(title: "A", artist: "X"), key: "8A", bpm: 124),
            b: .init(track: Track(title: "B", artist: "Y"), key: "9A", bpm: 125.5),
            plan: self.plan(.beatmatched(rate: 1, transition: .bassSwap), out: 216.8), aGrid: grid
        )
        XCTAssertEqual(caption, "3/19  A → B  out bar 113 · 8A → 9A (+1) · 124.0 → 125.5 (+1.2%) · Bass Swap 32 bars")
    }

    func testCrossfadeCaptionWithoutData() {
        let caption = RehearsalPlan.caption(
            index: 1, count: 2,
            a: .init(track: Track(title: "A", artist: "X"), key: nil, bpm: nil),
            b: .init(track: Track(title: "B", artist: "Y"), key: nil, bpm: nil),
            plan: self.plan(.crossfade, out: 194, length: 6, bars: 0), aGrid: nil
        )
        XCTAssertEqual(caption, "1/2  A → B  out 3:14 · Crossfade 6 s")
    }
}
