@testable import AmpX
import XCTest

/// DJ mode spec Revision 2 § Audio graph: B starts where A's mix-out downbeat is heard.
final class DeckSyncTests: XCTestCase {
    private func start(now: Double, target: Double = 60, rateA: Double = 1, rateB: Double = 1, incomingStart: Double = 0) -> DeckSync
        .Start
    {
        DeckSync.start(outgoingNow: now, outgoingTarget: target, outgoingRate: rateA, incomingRate: rateB, incomingStart: incomingStart)
    }

    func testDelayAtRateOne() {
        let start = self.start(now: 50)
        XCTAssertEqual(start.requestedDelay, 10, accuracy: 1e-12)
        XCTAssertEqual(start.incomingStart, 0)
    }

    func testDelayFollowsOutgoingRate() {
        XCTAssertEqual(self.start(now: 49.5, rateA: 1.05).requestedDelay, 10, accuracy: 1e-12)
    }

    /// `play(at:)` in front of an active time-pitch unit waits `requested / rateB` (measured on device), so the
    /// request is scaled by B's rate: 10 s at rate 1.05 is requested as 10.5 s.
    func testDelayScalesByIncomingRate() {
        XCTAssertEqual(self.start(now: 50, rateB: 1.05).requestedDelay, 10.5, accuracy: 1e-12)
        XCTAssertEqual(self.start(now: 50, rateA: 1.02, rateB: 0.97).requestedDelay, 10 / 1.02 * 0.97, accuracy: 1e-12)
    }

    /// Armed late (A already past its mix-out): B starts after the minimum lead, skipping what it would have played.
    func testLateStartSkipsIncomingAhead() {
        let start = self.start(now: 61, rateA: 1, rateB: 1.02, incomingStart: 8)
        XCTAssertEqual(start.requestedDelay, DeckSync.minimumLead * 1.02, accuracy: 1e-12)
        XCTAssertEqual(start.incomingStart, 8 + (1 + DeckSync.minimumLead) * 1.02, accuracy: 1e-12)
    }

    func testLeadShorterThanMinimumAlsoSkipsAhead() {
        let start = self.start(now: 59.99, rateA: 1, rateB: 1)
        XCTAssertEqual(start.requestedDelay, DeckSync.minimumLead, accuracy: 1e-12)
        XCTAssertEqual(start.incomingStart, DeckSync.minimumLead - 0.01, accuracy: 1e-9)
    }

    /// B's downbeat 20 ms before its file starts: B starts from 0, 20 ms of its own time later.
    func testNegativeIncomingStartDelaysB() {
        let start = self.start(now: 50, rateB: 1.05, incomingStart: -0.02)
        XCTAssertEqual(start.requestedDelay, 10.52, accuracy: 1e-9)
        XCTAssertEqual(start.incomingStart, 0)
    }

    func testNegativeIncomingStartLate() {
        XCTAssertEqual(self.start(now: 61, incomingStart: -0.02).incomingStart, 1.03, accuracy: 1e-9)
    }

    // MARK: - Where B belongs mid-blend

    private func grid(_ bpm: Double, start: Double = 0) throws -> MixGrid {
        try XCTUnwrap(MixGrid(segments: [RekordboxBeat(start: start, bpm: bpm, meter: "4/4", beat: 1)], duration: 300))
    }

    /// Two and a half beats past the mix-out, B is two and a half of its own beats past its start.
    func testIncomingTimeFollowsBeats() throws {
        let time = try DeckSync.incomingTime(
            atOutgoingTime: 60 + 2.5 * 60 / 128, outgoingStart: 60, incomingStart: 0.3, outgoingRate: 1,
            outgoingGrid: self.grid(128), incomingGrid: self.grid(125, start: 0.3)
        )
        XCTAssertEqual(time, 0.3 + 2.5 * 60 / 125, accuracy: 1e-9)
    }

    func testIncomingTimeHalfTempo() throws {
        let time = try DeckSync.incomingTime(
            atOutgoingTime: 60 + 32 * 60 / 174, outgoingStart: 60, incomingStart: 0, outgoingRate: 1,
            outgoingGrid: self.grid(174), incomingGrid: self.grid(87)
        )
        XCTAssertEqual(time, 16 * 60 / 87, accuracy: 1e-9)
    }
}
