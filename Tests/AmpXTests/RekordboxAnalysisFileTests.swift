@testable import AmpX
import XCTest

/// DJ mode spec Revision 2 § rekordbox phrases (reading).
final class RekordboxAnalysisFileTests: XCTestCase {
    private let highMood = RekordboxPhraseAnalysis(mood: 1, endBeat: 836, phrases: [
        RekordboxPhrase(beat: 1, kind: .intro), RekordboxPhrase(beat: 65, kind: .up), RekordboxPhrase(beat: 785, kind: .outro),
    ])

    func testHighMoodUnmasked() {
        let ext = ANLZTestData.ext(mood: 1, endBeat: 836, entries: [(1, 1), (65, 2), (785, 6)], masked: false)
        XCTAssertEqual(RekordboxAnalysisFile.phrases(ext: ext), self.highMood)
    }

    func testMaskedEqualsUnmasked() {
        for mood in 1 ... 3 {
            let entries = [(1, 1), (33, 5), (97, 10)]
            let plain = RekordboxAnalysisFile.phrases(ext: ANLZTestData.ext(mood: mood, endBeat: 400, entries: entries, masked: false))
            let masked = RekordboxAnalysisFile.phrases(ext: ANLZTestData.ext(mood: mood, endBeat: 400, entries: entries, masked: true))
            XCTAssertNotNil(plain, "mood \(mood)")
            XCTAssertEqual(masked, plain, "mood \(mood)")
        }
    }

    func testMidAndLowMoodOutroIsKindTen() throws {
        for mood in [2, 3] {
            let ext = ANLZTestData.ext(mood: mood, endBeat: 300, entries: [(1, 1), (129, 6), (257, 10)], masked: true)
            let analysis = try XCTUnwrap(RekordboxAnalysisFile.phrases(ext: ext))
            XCTAssertEqual(analysis.phrases.map(\.kind), [.intro, .verse, .outro], "mood \(mood)")
            XCTAssertEqual(analysis.mood, mood)
            XCTAssertEqual(analysis.endBeat, 300)
        }
    }

    func testEveryKindOfEachMood() throws {
        let high: [RekordboxPhraseKind] = [.intro, .up, .down, .other, .chorus, .outro, .other, .other, .other, .other]
        let others: [RekordboxPhraseKind] = [.intro, .verse, .verse, .verse, .verse, .verse, .verse, .bridge, .chorus, .outro]
        for (mood, kinds) in [(1, high), (2, others), (3, others)] {
            let ext = ANLZTestData.ext(mood: mood, endBeat: 400, entries: (1 ... 10).map { ($0 * 16, $0) }, masked: true)
            XCTAssertEqual(try XCTUnwrap(RekordboxAnalysisFile.phrases(ext: ext)).phrases.map(\.kind), kinds, "mood \(mood)")
        }
    }

    func testReadsFills() throws {
        // Inside its section, before it, on the next section's beat, and inside the last one.
        let ext = ANLZTestData.ext(
            mood: 1, endBeat: 129, entries: [(1, 1), (33, 2), (65, 5), (97, 5)], masked: true, fills: [0: 29, 1: 20, 2: 97, 3: 127]
        )
        XCTAssertEqual(try XCTUnwrap(RekordboxAnalysisFile.phrases(ext: ext)).phrases.map(\.fillBeat), [29, nil, nil, 127])
    }

    func testRejectsCorruptSections() {
        XCTAssertNil(RekordboxAnalysisFile.phrases(ext: ANLZTestData.ext(mood: 1, endBeat: 10, entries: [(1, 1)], masked: false, count: 5)))
        XCTAssertNil(RekordboxAnalysisFile.phrases(ext: ANLZTestData.ext(mood: 7, endBeat: 10, entries: [(1, 1)], masked: false)))
        XCTAssertNil(RekordboxAnalysisFile.phrases(ext: ANLZTestData.ext(mood: 1, endBeat: 10, entries: [], masked: false)))
        XCTAssertNil(RekordboxAnalysisFile.phrases(ext: ANLZTestData.file([ANLZTestData.section("PCOB", headerLength: 12, body: [0])])))
        XCTAssertNil(RekordboxAnalysisFile.phrases(ext: Data("PMAI".utf8)))
        XCTAssertNil(RekordboxAnalysisFile.phrases(ext: Data()))
    }

    func testFileNameAndFirstBeat() throws {
        let dat = ANLZTestData.dat(path: "?/Re\u{301}mix #1.mp3", firstBeat: (0.165, 127.5, 2))
        XCTAssertEqual(RekordboxAnalysisFile.fileName(dat: dat), "R\u{E9}mix #1.mp3")
        let beat = try XCTUnwrap(RekordboxAnalysisFile.firstBeat(dat: dat))
        XCTAssertEqual(beat.start, 0.165, accuracy: 0.0005)
        XCTAssertEqual(beat.bpm, 127.5)
        XCTAssertEqual(beat.beat, 2)
        XCTAssertNil(RekordboxAnalysisFile.firstBeat(dat: ANLZTestData.dat(path: "?/a.mp3", firstBeat: nil)))
    }

    // MARK: - Beat grid

    private func grid(_ beats: [(beat: Int, bpm: Double, ms: Int)]) -> [RekordboxBeat]? {
        RekordboxAnalysisFile.beatGrid(dat: ANLZTestData.dat(beats: beats))
    }

    func testSteadyGridIsOneSegment() {
        let beats = ANLZTestData.steadyBeats(64, bpm: 128, from: 165)
        XCTAssertEqual(self.grid(beats), [RekordboxBeat(start: 0.165, bpm: 128, meter: "4/4", beat: 1)])
    }

    func testTempoChangeStartsASegment() {
        let beats = ANLZTestData.steadyBeats(8, bpm: 120) + ANLZTestData.steadyBeats(8, bpm: 125, from: 4000)
        XCTAssertEqual(self.grid(beats), [
            RekordboxBeat(start: 0, bpm: 120, meter: "4/4", beat: 1), RekordboxBeat(start: 4, bpm: 125, meter: "4/4", beat: 1),
        ])
    }

    func testDriftOverTwoMillisecondsStartsASegment() {
        func late(by offset: Int) -> [(beat: Int, bpm: Double, ms: Int)] {
            ANLZTestData.steadyBeats(8, bpm: 120).map { $0.ms < 1500 ? $0 : (beat: $0.beat, bpm: $0.bpm, ms: $0.ms + offset) }
        }
        XCTAssertEqual(self.grid(late(by: 2))?.map(\.start), [0])
        XCTAssertEqual(self.grid(late(by: 3))?.map(\.start), [0, 1.503])
        XCTAssertEqual(self.grid(late(by: 3))?.last?.beat, 4)
    }

    func testBrokenBarOrderStartsASegment() {
        let beats = zip([1, 2, 3, 4, 1, 2, 1, 2], ANLZTestData.steadyBeats(8, bpm: 120)).map { (beat: $0, bpm: $1.bpm, ms: $1.ms) }
        XCTAssertEqual(self.grid(beats), [
            RekordboxBeat(start: 0, bpm: 120, meter: "4/4", beat: 1), RekordboxBeat(start: 3, bpm: 120, meter: "4/4", beat: 1),
        ])
    }

    func testBeatsThatDontAdvanceAreSkipped() throws {
        let beats = zip([1, 2, 3, 4, 1], [0, 500, 500, 400, 1000]).map { (beat: $0, bpm: 120.0, ms: $1) }
        XCTAssertEqual(try XCTUnwrap(self.grid(beats)).map(\.start), [0, 1])
    }

    func testNoBeatsIsEmptyAndDamageIsNil() {
        XCTAssertEqual(self.grid([]), [])
        let beats = ANLZTestData.steadyBeats(8, bpm: 120)
        XCTAssertNil(RekordboxAnalysisFile.beatGrid(dat: ANLZTestData.dat(beats: beats, count: 9)))
        XCTAssertNil(RekordboxAnalysisFile.beatGrid(dat: ANLZTestData.dat(beats: beats).dropLast(5)))
        XCTAssertNil(RekordboxAnalysisFile.beatGrid(dat: ANLZTestData.dat(path: "?/a.mp3", firstBeat: nil)))
        XCTAssertNil(RekordboxAnalysisFile.beatGrid(dat: Data()))
    }

    func testTrackPathIsNFC() {
        let nfd = "/Users/x/Music/DJ/Mu\u{301}sica/Re\u{301}mix #1.mp3"
        XCTAssertEqual(
            RekordboxAnalysisFile.trackPath(dat: ANLZTestData.dat(path: nfd)),
            "/Users/x/Music/DJ/M\u{FA}sica/R\u{E9}mix #1.mp3"
        )
        XCTAssertNil(RekordboxAnalysisFile.trackPath(dat: ANLZTestData.ext(mood: 1, endBeat: 1, entries: [(1, 1)], masked: false)))
    }

    func testPackRoundTrip() {
        let packed = RekordboxAnalysisFile.pack(self.highMood)
        XCTAssertEqual(RekordboxAnalysisFile.unpack(packed), self.highMood)
        XCTAssertNil(RekordboxAnalysisFile.unpack(Data([9]) + packed.dropFirst()))
        XCTAssertNil(RekordboxAnalysisFile.unpack(packed.dropLast()))

        let every = RekordboxPhraseAnalysis(
            mood: 2, endBeat: 400,
            phrases: RekordboxPhraseKind.allCases.enumerated().map { index, kind in
                RekordboxPhrase(beat: index * 32 + 1, kind: kind, fillBeat: index.isMultiple(of: 2) ? nil : index * 32 + 29)
            }
        )
        let packedEvery = RekordboxAnalysisFile.pack(every)
        XCTAssertEqual(packedEvery.first, 3)
        XCTAssertEqual(RekordboxAnalysisFile.unpack(packedEvery), every)
    }

    func testReadsVersionOne() {
        let stored = Data([1, 1, 0x44, 0x03, 1, 0, 1, 65, 0, 0, 0x11, 0x03, 2])
        let analysis = RekordboxAnalysisFile.unpack(stored)
        XCTAssertEqual(analysis?.endBeat, 836)
        XCTAssertEqual(analysis?.phrases.map(\.kind), [.intro, .other, .outro])
    }

    func testReadsVersionTwo() {
        let stored = Data([2, 1, 0x44, 0x03, 1, 0, 1, 65, 0, 3, 0x11, 0x03, 5])
        let analysis = RekordboxAnalysisFile.unpack(stored)
        XCTAssertEqual(analysis?.phrases.map(\.kind), [.intro, .up, .chorus])
        XCTAssertEqual(analysis?.phrases.map(\.fillBeat), [nil, nil, nil])
    }
}
