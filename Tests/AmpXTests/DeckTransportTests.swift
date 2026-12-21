@testable import AmpX
import XCTest

final class DeckTransportTests: XCTestCase {
    private let grid = MixGrid(segments: [RekordboxBeat(start: 0.5, bpm: 120, meter: "4/4", beat: 1)], duration: 300)

    private func cue(_ number: Int, _ start: Double, type: Int = 0) -> RekordboxCue {
        RekordboxCue(number: number, type: type, start: start, end: nil, name: "")
    }

    private func transport(cues: [RekordboxCue] = [], quantize: Bool = true, grid: MixGrid?? = nil) -> DeckTransport {
        DeckTransport(grid: grid ?? self.grid, duration: 300, cues: cues, quantize: quantize)
    }

    func testLoadPointIsTheEarliestCue() {
        XCTAssertEqual(self.transport(cues: [self.cue(-1, 12.3), self.cue(0, 0.5)]).cuePoint, 0.5)
        XCTAssertEqual(self.transport(cues: [self.cue(-1, 12.3), self.cue(0, 60)]).cuePoint, 12.3)
        XCTAssertEqual(self.transport(cues: [self.cue(-1, 12.3), self.cue(1, 0.2, type: 4)]).cuePoint, 12.3)
    }

    func testLoadPointFallsBackToFirstDownbeat() {
        XCTAssertEqual(self.transport().cuePoint, 0.5)
    }

    func testLoadPointWithoutGrid() {
        XCTAssertEqual(self.transport(grid: .some(nil)).cuePoint, 0)
    }

    func testHotCuesFromExport() {
        XCTAssertEqual(self.transport(cues: [self.cue(0, 0.5), self.cue(3, 60)]).hotCues, [1: 0.5, 4: 60])
    }

    func testCueWhilePausedSetsSnappedCue() {
        var deck = self.transport()
        XCTAssertEqual(deck.cueDown(position: 10.26, isPlaying: false), [.seek(10.5)])
        XCTAssertEqual(deck.cuePoint, 10.5)
    }

    func testCueWhilePausedWithoutQuantize() {
        var deck = self.transport(quantize: false)
        XCTAssertEqual(deck.cueDown(position: 10.26, isPlaying: false), [.seek(10.26)])
        XCTAssertEqual(deck.cuePoint, 10.26)
    }

    func testBackCue() {
        var deck = self.transport()
        _ = deck.cueDown(position: 10.5, isPlaying: false)
        _ = deck.cueUp()
        XCTAssertEqual(deck.cueDown(position: 42, isPlaying: true), [.pause, .seek(10.5)])
    }

    func testCueSamplerPlaysWhileHeld() {
        var deck = self.transport()
        XCTAssertEqual(deck.cueDown(position: 0.5, isPlaying: false), [.play])
        XCTAssertEqual(deck.cueUp(), [.pause, .seek(0.5)])
    }

    func testPlayDuringHeldCueLatches() {
        var deck = self.transport()
        _ = deck.cueDown(position: 0.5, isPlaying: false)
        _ = deck.playPressed(isPlaying: true)
        XCTAssertEqual(deck.cueUp(), [])
    }

    func testPlayToggles() {
        var deck = self.transport()
        XCTAssertEqual(deck.playPressed(isPlaying: false), [.play])
        XCTAssertEqual(deck.playPressed(isPlaying: true), [.pause])
    }

    func testShiftCue() {
        var deck = self.transport()
        XCTAssertEqual(deck.shiftCue(), [.seek(0)])
    }

    func testPadSetsThenJumps() {
        var deck = self.transport()
        XCTAssertEqual(deck.padPressed(2, position: 30.2, isPlaying: true), [])
        XCTAssertEqual(deck.hotCues[2], 30.0)
        XCTAssertEqual(deck.padPressed(2, position: 80, isPlaying: true), [.seek(30.0)])
    }

    func testPadJumpWhilePausedPlays() {
        var deck = self.transport(cues: [self.cue(0, 0.5)])
        XCTAssertEqual(deck.padPressed(1, position: 80, isPlaying: false), [.seek(0.5), .play])
    }

    func testQuantizedJumpKeepsBeatPhase() {
        var deck = self.transport(cues: [self.cue(0, 30)])
        XCTAssertEqual(self.seekTime(deck.padPressed(1, position: 80.1, isPlaying: true)), 30.1, accuracy: 1e-6)
        XCTAssertEqual(self.seekTime(deck.padPressed(1, position: 80.4, isPlaying: true)), 29.9, accuracy: 1e-6)
        deck.quantize = false
        XCTAssertEqual(deck.padPressed(1, position: 80.1, isPlaying: true), [.seek(30)])
    }

    private func seekTime(_ commands: [DeckCommand]) -> Double {
        guard commands.count == 1, case let .seek(time) = commands[0] else { return .nan }
        return time
    }

    func testShiftPadDeletes() {
        var deck = self.transport()
        _ = deck.padPressed(2, position: 30.2, isPlaying: true)
        deck.shiftPadPressed(2)
        XCTAssertNil(deck.hotCues[2])
    }

    func testNoGridNeverSnaps() {
        XCTAssertEqual(self.transport(grid: .some(nil)).snapped(7.77), 7.77)
    }
}
