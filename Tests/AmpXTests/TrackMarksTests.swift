@testable import AmpX
import XCTest

/// Waveforms spec § Drops: where a track's marks are, in seconds.
final class TrackMarksTests: XCTestCase {
    /// 120 BPM from 0 s: beat 1 is at 0 s, beat 33 at 16 s.
    private func grid(shift: Double = 0) -> MixGrid? {
        MixGrid(segments: [RekordboxBeat(start: 0, bpm: 120, meter: "4/4", beat: 1)], duration: 200, shift: shift)
    }

    private func phrases(_ phrases: (Int, RekordboxPhraseKind)...) -> RekordboxPhraseAnalysis {
        RekordboxPhraseAnalysis(mood: 1, endBeat: 400, phrases: phrases.map { RekordboxPhrase(beat: $0.0, kind: $0.1) })
    }

    private var track: RekordboxPhraseAnalysis {
        self.phrases((1, .intro), (33, .up), (65, .chorus), (97, .chorus), (129, .down), (161, .chorus))
    }

    func testADropStartsAChorusAfterAnotherSection() {
        let marks = TrackMarks(grid: self.grid(), phrases: self.track, vocals: nil, duration: 200)
        XCTAssertEqual(marks.drops, [32, 80])
    }

    func testAChorusAtTheStartIsNoDrop() {
        let phrases = self.phrases((1, .chorus), (33, .down))
        XCTAssertEqual(TrackMarks(grid: self.grid(), phrases: phrases, vocals: nil, duration: 200).drops, [])
    }

    func testSectionsJoinWhileTheEnergyStays() {
        let marks = TrackMarks(grid: self.grid(), phrases: self.track, vocals: nil, duration: 200)
        XCTAssertEqual(marks.sections, [
            .init(start: 0, isHigh: false), .init(start: 16, isHigh: true), .init(start: 64, isHigh: false), .init(start: 80, isHigh: true),
        ])
    }

    func testWithoutGridOnlyVocals() {
        let vocals = [VocalStretch(start: 10, end: 20)]
        let marks = TrackMarks(grid: nil, phrases: self.track, vocals: vocals, duration: 200)
        XCTAssertEqual(marks.drops, [])
        XCTAssertEqual(marks.sections, [])
        XCTAssertEqual(marks.vocals, vocals)
    }

    func testWithoutDataNothing() {
        XCTAssertEqual(TrackMarks(grid: self.grid(), phrases: nil, vocals: nil, duration: 200), .empty)
        XCTAssertEqual(TrackMarks(grid: nil, phrases: nil, vocals: [], duration: 0), .empty)
    }

    func testMarksPastTheEndAreLeftOut() {
        let vocals = [VocalStretch(start: 10, end: 20), VocalStretch(start: 60, end: 90), VocalStretch(start: 95, end: 99)]
        let marks = TrackMarks(grid: self.grid(), phrases: self.track, vocals: vocals, duration: 70)
        XCTAssertEqual(marks.drops, [32])
        XCTAssertEqual(marks.sections.map(\.start), [0, 16, 64])
        XCTAssertEqual(marks.vocals, [VocalStretch(start: 10, end: 20), VocalStretch(start: 60, end: 70)])
    }

    func testNothingStartsBeforeTheFile() {
        let phrases = self.phrases((1, .up), (2, .chorus))
        let marks = TrackMarks(grid: self.grid(shift: 0.6), phrases: phrases, vocals: nil, duration: 200)
        XCTAssertEqual(marks.sections, [.init(start: 0, isHigh: true)])
        XCTAssertEqual(marks.drops, [0])
    }
}
