@testable import AmpX
import XCTest

final class DeckTempoTests: XCTestCase {
    private func grid(_ bpm: Double, start: Double = 0) -> MixGrid? {
        MixGrid(segments: [RekordboxBeat(start: start, bpm: bpm, meter: "4/4", beat: 1)], duration: 600)
    }

    func testRangeCycles() {
        XCTAssertEqual(TempoRange.six.next, .ten)
        XCTAssertEqual(TempoRange.ten.next, .sixteen)
        XCTAssertEqual(TempoRange.sixteen.next, .six)
    }

    func testSliderTopIsMinus() {
        var tempo = DeckTempo()
        XCTAssertEqual(tempo.range, .ten)
        tempo.slider = -1
        XCTAssertEqual(tempo.rate, 0.9, accuracy: 1e-12)
        tempo.slider = 0.5
        XCTAssertEqual(tempo.rate, 1.05, accuracy: 1e-12)
    }

    func testStep() {
        var tempo = DeckTempo()
        tempo.range = .six
        tempo.step(0.05)
        XCTAssertEqual(tempo.percent, 0.05, accuracy: 1e-9)
    }

    func testCancelledSyncHoldsTheTempoUntilTheSliderMoves() {
        var tempo = DeckTempo()
        tempo.syncRate = 1.04
        tempo.cancelSync()
        XCTAssertEqual(tempo.rate, 1.04, accuracy: 1e-12)
        tempo.cancelSync()
        XCTAssertEqual(tempo.rate, 1.04, accuracy: 1e-12)
        tempo.moveSlider(to: 0)
        XCTAssertEqual(tempo.rate, 1, accuracy: 1e-12)
    }

    func testStepStartsFromTheHeldTempo() {
        var tempo = DeckTempo()
        tempo.syncRate = 1.04
        tempo.cancelSync()
        tempo.step(0.05)
        XCTAssertEqual(tempo.percent, 4.05, accuracy: 1e-9)
    }

    func testStepClampsAtRange() {
        var tempo = DeckTempo()
        tempo.slider = 0.999
        tempo.step(1)
        XCTAssertEqual(tempo.slider, 1)
    }

    func testBendMultiplies() {
        var tempo = DeckTempo()
        tempo.bend = 0.03
        XCTAssertEqual(tempo.rate, 1.03, accuracy: 1e-12)
        XCTAssertEqual(tempo.percent, 0, accuracy: 1e-12)
    }

    func testSyncRateOverridesSlider() {
        var tempo = DeckTempo()
        tempo.slider = 1
        tempo.syncRate = 1.02
        XCTAssertEqual(tempo.rate, 1.02, accuracy: 1e-12)
    }

    func testSyncRate() throws {
        let rate = try XCTUnwrap(BeatSync.rate(followerGrid: self.grid(120), followerTime: 30, leaderGrid: self.grid(124), leaderTime: 30, leaderRate: 1))
        XCTAssertEqual(rate, 124.0 / 120.0, accuracy: 1e-9)
        let slower = try XCTUnwrap(BeatSync.rate(followerGrid: self.grid(120), followerTime: 30, leaderGrid: self.grid(124), leaderTime: 30, leaderRate: 0.98))
        XCTAssertEqual(slower, 124.0 * 0.98 / 120.0, accuracy: 1e-9)
    }

    func testSyncNeedsBothGrids() {
        XCTAssertNil(BeatSync.rate(followerGrid: nil, followerTime: 0, leaderGrid: self.grid(124), leaderTime: 0, leaderRate: 1))
        XCTAssertNil(BeatSync.rate(followerGrid: self.grid(120), followerTime: 0, leaderGrid: nil, leaderTime: 0, leaderRate: 1))
    }

    func testPhaseOffset() throws {
        let leader = try XCTUnwrap(self.grid(120))
        let follower = try XCTUnwrap(self.grid(120))
        XCTAssertEqual(BeatSync.phaseOffset(followerGrid: follower, followerTime: 20.1, leaderGrid: leader, leaderTime: 10), -0.1, accuracy: 1e-9)
        XCTAssertEqual(BeatSync.phaseOffset(followerGrid: follower, followerTime: 20.4, leaderGrid: leader, leaderTime: 10), 0.1, accuracy: 1e-9)
    }
}
