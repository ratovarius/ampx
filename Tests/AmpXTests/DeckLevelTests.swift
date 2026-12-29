@testable import AmpX
import XCTest

/// Better mixes spec § Loudness.
final class DeckLevelTests: XCTestCase {
    private func gain(_ gain: Double, peak: Double, _ replayGain: ReplayGain = ReplayGain(), mode: LevelMode = .automix) -> Float {
        DeckLevel(replayGain: replayGain, rekordbox: RekordboxLevel(gain: gain, peak: peak)).gain(mode)
    }

    func testRekordboxGain() {
        XCTAssertEqual(self.gain(1.5, peak: 0.5), 0.946, accuracy: 0.001)
    }

    func testBoostStopsAtThePeak() {
        XCTAssertEqual(self.gain(2.5, peak: 0.8), 1.25, accuracy: 0.001)
        XCTAssertEqual(self.gain(2, peak: 1.1), 1, accuracy: 0.001)
        XCTAssertEqual(self.gain(1.2, peak: 1.1), 0.757, accuracy: 0.001, "a cut is not a boost")
    }

    func testReplayGainStandsIn() {
        func gain(_ replayGain: ReplayGain) -> Float {
            DeckLevel(replayGain: replayGain).gain(.automix)
        }
        XCTAssertEqual(gain(ReplayGain(trackGainDB: 2, albumGainDB: -9, trackPeak: 0.4)), 1.995, accuracy: 0.001)
        XCTAssertEqual(gain(ReplayGain(trackGainDB: 2, trackPeak: 0.8)), 1.25, accuracy: 0.001)
    }

    func testNoDataPlaysFourDecibelsLower() {
        XCTAssertEqual(DeckLevel().gain(.automix), 0.631, accuracy: 0.001)
    }

    func testAutomixReplacesReplayGain() {
        let tag = ReplayGain(trackGainDB: -6, albumGainDB: -3)
        XCTAssertEqual(self.gain(1.5, peak: 0.5, tag), 0.946, accuracy: 0.001)
        XCTAssertEqual(self.gain(1.5, peak: 0.5, tag, mode: .replayGain(preferAlbum: false)), 0.501, accuracy: 0.001)
        XCTAssertEqual(self.gain(1.5, peak: 0.5, tag, mode: .replayGain(preferAlbum: true)), 0.708, accuracy: 0.001)
        XCTAssertEqual(self.gain(1.5, peak: 0.5, tag, mode: .off), 1)
    }

    func testRideIsEvenInDecibels() {
        var level = DeckLevel()
        level.startRide(from: 1)
        XCTAssertEqual(level.gain(.automix), 1, accuracy: 0.001)
        level.advanceRide(by: 15)
        XCTAssertEqual(level.gain(.automix), 0.794, accuracy: 0.001)
        XCTAssertTrue(level.isRiding)
        level.advanceRide(by: 15)
        XCTAssertEqual(level.gain(.automix), 0.631, accuracy: 0.001)
        XCTAssertFalse(level.isRiding)
        level.advanceRide(by: 15)
        XCTAssertEqual(level.gain(.automix), 0.631, accuracy: 0.001)
    }
}
