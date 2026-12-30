@testable import AmpX
import XCTest

/// Automix window spec § Display: where the waveforms, beats and markers go.
final class AutomixPictureTests: XCTestCase {
    private let width: CGFloat = 448
    private let playheadX: CGFloat = 92
    /// A at 128 BPM from bar 176 (330 s) into B at 125 BPM, 16 bars, bass at bar 184.
    private let rate = 128.0 / 125
    private let bar = 1.875

    private func deck(_ bpm: Double) -> AutomixStatus.Deck {
        let grid = MixGrid(segments: [RekordboxBeat(start: 0.1, bpm: bpm, meter: "4/4", beat: 1)], duration: 375)
        return AutomixStatus.Deck(trackID: UUID(), url: nil, title: "", bpm: bpm, camelot: nil, grid: grid, duration: 375)
    }

    private var plan: MixPlan {
        MixPlan(
            kind: .beatmatched(rate: self.rate, transition: .bassSwap), outgoingStart: 330.1, incomingStart: 0.1,
            length: 16 * self.bar, blendBars: 16, switchTime: 330.1 + 8 * self.bar
        )
    }

    private func status(_ phase: AutomixStatus.Phase = .planned, plan: MixPlan?) -> AutomixStatus {
        var status = AutomixStatus()
        status.phase = phase
        status.now = self.deck(128)
        status.next = self.deck(125)
        status.plan = plan
        return status
    }

    private func picture(at time: Double, phase: AutomixStatus.Phase = .planned, plan: MixPlan?) -> AutomixPicture {
        let status = self.status(phase, plan: plan)
        return AutomixPicture(
            clock: MixClock(status: status, fileTime: time, rate: 1),
            width: self.width, playheadX: self.playheadX
        )
    }

    /// Drops at 335 s and 15.1 s in, on both tracks' own grids.
    private func marked(at time: Double, phase: AutomixStatus.Phase = .mixing, rate: Double = 1) -> AutomixPicture {
        var status = self.status(phase, plan: self.plan)
        let analysis = { (drop: Int) in
            RekordboxPhraseAnalysis(mood: 1, endBeat: 800, phrases: [.init(beat: 1, kind: .up), .init(beat: drop, kind: .chorus)])
        }
        status.now?.phrases = analysis(713)
        status.now?.vocals = [.init(start: 200, end: 210), .init(start: 340, end: 400)]
        status.next?.phrases = analysis(17)
        status.next?.vocals = [.init(start: 0, end: 5)]
        status.outgoingRate = rate
        return AutomixPicture(clock: MixClock(status: status, fileTime: time, rate: rate), width: self.width, playheadX: self.playheadX)
    }

    func testMarksSitAtTheirMoment() throws {
        for rate in [1, 1.02] {
            let picture = self.marked(at: 330.1, rate: rate)
            let playing = picture.marks(.playing)
            let drop = 0.1 + 712 * 60 / 128.0
            XCTAssertEqual(playing.drops.count, 1)
            XCTAssertEqual(try XCTUnwrap(playing.drops.first), picture.x(mixTime: (drop - 330.1) / rate), accuracy: 0.01)
            let next = picture.marks(.next)
            let nextDrop = (0.1 + 16 * 60 / 125.0 - 0.1) / self.rate
            XCTAssertEqual(try XCTUnwrap(next.drops.first), picture.x(mixTime: nextDrop), accuracy: 0.01)
        }
    }

    func testMarksEndWhereTheTrackDoes() throws {
        let picture = self.marked(at: 330.1)
        // Off to the left, and cut at the right edge of the view.
        let playing = picture.marks(.playing).vocals
        XCTAssertEqual(playing.count, 0, "340 s is past the right edge")
        // The next track sings from before its start.
        let next = try XCTUnwrap(picture.marks(.next).vocals.first)
        XCTAssertEqual(next.lowerBound, picture.x(mixTime: 0), accuracy: 0.01)
        XCTAssertEqual(next.upperBound, picture.x(mixTime: 4.9 / self.rate), accuracy: 0.01)
        // Late in the mix the playing track's vocals stop with it.
        let late = self.marked(at: 330.1 + 29)
        let vocals = try XCTUnwrap(late.marks(.playing).vocals.first)
        XCTAssertEqual(vocals.lowerBound, 0, accuracy: 0.01)
        XCTAssertEqual(vocals.upperBound, late.x(mixTime: 30), accuracy: 0.01)
    }

    // MARK: - Clicks

    /// 40 s before the mix at 330.1 s.
    func testAClickOnThePlayingTrackGoesToThatMoment() throws {
        let picture = self.picture(at: 290.1, plan: self.plan)
        for time in [285.1, 300, 320] {
            XCTAssertEqual(try XCTUnwrap(picture.clickTime(.playing, x: picture.x(mixTime: time - 330.1))), time, accuracy: 0.001)
        }
        XCTAssertNil(picture.clickTime(.next, x: picture.x(mixTime: -20)), "nothing plays below it yet")
    }

    func testAClickOnTheMixGoesTo15SecondsBeforeIt() throws {
        let picture = self.picture(at: 290.1, plan: self.plan)
        // From 2 s before the mix there is no time left to load the next track.
        for side in [AutomixPicture.Side.playing, .next] {
            for mixTime in [0.1, 5] {
                let time = try XCTUnwrap(picture.clickTime(side, x: picture.x(mixTime: mixTime)))
                XCTAssertEqual(time, 315.1, accuracy: 0.001)
            }
        }
        XCTAssertEqual(try XCTUnwrap(picture.clickTime(.playing, x: picture.x(mixTime: -1.5))), 315.1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(picture.clickTime(.playing, x: picture.x(mixTime: -2.5))), 327.6, accuracy: 0.001)
    }

    func testAClickNearATriangleGoesToItsDrop() throws {
        var status = self.status(plan: self.plan)
        status.now?.phrases = RekordboxPhraseAnalysis(
            mood: 1, endBeat: 800, phrases: [
                .init(beat: 1, kind: .up), .init(beat: 641, kind: .chorus), .init(beat: 700, kind: .down), .init(beat: 713, kind: .chorus),
            ]
        )
        let picture = AutomixPicture(
            clock: MixClock(status: status, fileTime: 290.1, rate: 1), width: self.width, playheadX: self.playheadX
        )
        let drop = 0.1 + 640 * 60 / 128.0
        let x = picture.x(mixTime: drop - 330.1)
        for offset: CGFloat in [-4.5, 0, 4.5] {
            XCTAssertEqual(try XCTUnwrap(picture.clickTime(.playing, x: x + offset, isOnDrops: true)), drop, accuracy: 0.001)
        }
        XCTAssertNotEqual(try XCTUnwrap(picture.clickTime(.playing, x: x + 6, isOnDrops: true)), drop, accuracy: 0.01)
        XCTAssertNotEqual(try XCTUnwrap(picture.clickTime(.playing, x: x + 4.5)), drop, accuracy: 0.01)
        let inTheMix = picture.x(mixTime: 0.1 + 712 * 60 / 128.0 - 330.1)
        XCTAssertEqual(try XCTUnwrap(picture.clickTime(.playing, x: inTheMix, isOnDrops: true)), 315.1, accuracy: 0.001)
    }

    func testClicksDoNothingDuringAMix() {
        let picture = self.picture(at: 340, phase: .mixing, plan: self.plan)
        for x in stride(from: CGFloat(0), through: self.width, by: 20) {
            XCTAssertNil(picture.clickTime(.playing, x: x))
            XCTAssertNil(picture.clickTime(.next, x: x))
        }
    }

    func testClicksWithoutAMixStayInTheTrack() throws {
        let picture = self.picture(at: 350, phase: .off, plan: nil)
        XCTAssertEqual(try XCTUnwrap(picture.clickTime(.playing, x: picture.x(mixTime: -10))), 365, accuracy: 0.001)
        XCTAssertNil(picture.clickTime(.playing, x: picture.x(mixTime: 5)), "past the end")
        XCTAssertNil(picture.clickTime(.next, x: picture.x(mixTime: -10)))
        let start = self.picture(at: 1, phase: .off, plan: nil)
        XCTAssertEqual(start.clickTime(.playing, x: 0), 0, "left of the start")
        var early = self.plan
        early = MixPlan(
            kind: early.kind, outgoingStart: 10, incomingStart: 0.1, length: early.length, blendBars: 16, switchTime: 10 + 8 * self.bar
        )
        let short = self.picture(at: 2, plan: early)
        XCTAssertEqual(short.clickTime(.next, x: short.x(mixTime: 1)), 0, "a mix less than 15 s in")
        var stopped = self.status(.stopped, plan: nil)
        stopped.now = nil
        let empty = AutomixPicture(clock: MixClock(status: stopped, fileTime: 0, rate: 1), width: self.width, playheadX: self.playheadX)
        XCTAssertNil(empty.clickTime(.playing, x: 200))
    }

    // MARK: - Marks

    func testTheNextTrackHasNoMarksWithoutAPlan() {
        var status = self.status(.off, plan: nil)
        status.next?.vocals = [.init(start: 0, end: 300)]
        let picture = AutomixPicture(clock: MixClock(status: status, fileTime: 340, rate: 1), width: self.width, playheadX: self.playheadX)
        XCTAssertTrue(picture.marks(.next).vocals.isEmpty)
    }

    func testMixStaysInView() {
        for seconds in stride(from: 300.0, through: 0, by: -10) {
            let x = self.picture(at: 330.1 - seconds, plan: self.plan).x(mixTime: 0)
            XCTAssertGreaterThanOrEqual(x, self.playheadX - 1e-6)
            XCTAssertLessThan(x, self.width)
        }
    }

    func testAhead() {
        XCTAssertEqual(self.picture(at: 330.1 - 20, plan: self.plan).ahead, 34, accuracy: 1e-9)
        XCTAssertEqual(self.picture(at: 340, phase: .mixing, plan: self.plan).ahead, 9)
        XCTAssertEqual(self.picture(at: 100, phase: .off, plan: nil).ahead, 70)
    }

    func testAheadIsContinuousAtMixStart() {
        let before = self.picture(at: 330.1 - 0.02, plan: self.plan).ahead
        let after = self.picture(at: 330.1 + 0.02, phase: .mixing, plan: self.plan).ahead
        XCTAssertEqual(before, after, accuracy: 0.05)
    }

    func testPlayheadIsNow() {
        let picture = self.picture(at: 335, phase: .mixing, plan: self.plan)
        XCTAssertEqual(picture.x(mixTime: 4.9), self.playheadX, accuracy: 1e-6)
        XCTAssertEqual(picture.mixTime(x: self.playheadX), 4.9, accuracy: 1e-9)
        XCTAssertEqual(picture.mixTime(x: self.width), 4.9 + 9, accuracy: 1e-9)
        XCTAssertEqual(picture.fileTime(.playing, mixTime: 4.9) ?? 0, 335, accuracy: 1e-9)
        XCTAssertEqual(picture.fileTime(.next, mixTime: 4.9) ?? 0, 0.1 + 4.9 * self.rate, accuracy: 1e-9)
    }

    /// B is drawn only from the mix's start, and A only up to its end.
    func testTracksAreDrawnWhereTheyPlay() {
        let picture = self.picture(at: 325, plan: self.plan)
        XCTAssertNil(picture.fileTime(.next, mixTime: -0.1))
        XCTAssertNil(picture.fileTime(.playing, mixTime: 30.1))
        XCTAssertNil(self.picture(at: 100, phase: .off, plan: nil).fileTime(.next, mixTime: -10))
    }

    /// The same moment, seen from A before the bass swap and from B after it.
    func testNothingMovesAtTheSwitch() {
        var status = self.status(.mixing, plan: self.plan)
        func picture(hasSwitched: Bool, _ time: Double, _ rate: Double) -> AutomixPicture {
            status.hasSwitched = hasSwitched
            return AutomixPicture(
                clock: MixClock(status: status, fileTime: time, rate: rate),
                width: self.width, playheadX: self.playheadX
            )
        }
        let before = picture(hasSwitched: false, 330.1 + 15, 1)
        let after = picture(hasSwitched: true, 0.1 + 15 * self.rate, self.rate)
        for time in [0.0, 10, 20, 24] {
            XCTAssertEqual(before.x(mixTime: time), after.x(mixTime: time), accuracy: 1e-6)
            for side in [CrossfadeReason.Side.playing, .next] {
                XCTAssertEqual(before.fileTime(side, mixTime: time) ?? 0, after.fileTime(side, mixTime: time) ?? 1, accuracy: 1e-6)
            }
        }
    }

    func testBeatsOfBothTracksShareLines() throws {
        let picture = self.picture(at: 345, phase: .mixing, plan: self.plan)
        let lines = picture.beatLines
        XCTAssertGreaterThan(lines.count, 20)
        XCTAssertEqual(lines.filter(\.isBar).count, lines.count / 4, accuracy: 1)
        let grid = try XCTUnwrap(self.deck(125).grid)
        for beat in 34 ..< 48 {
            let time = (grid.time(ofBeat: beat) - 0.1) / self.rate
            let x = picture.x(mixTime: time)
            XCTAssertTrue(lines.contains { abs($0.x - x) < 0.5 && $0.isBar == (beat % 4 == 0) }, "beat \(beat)")
        }
    }

    func testBeatLinesContinueWithTheNextTrackAfterTheMix() {
        let picture = self.picture(at: 330.1 + 28, phase: .mixing, plan: self.plan)
        let end = picture.x(mixTime: 30)
        XCTAssertGreaterThan(picture.beatLines.count { $0.x > end + 1 }, 10)
    }

    func testNoBeatLinesFarAway() {
        XCTAssertTrue(self.picture(at: 330.1 - 5.7, plan: self.plan).beatLines.isEmpty, "16.1 s ahead")
        XCTAssertFalse(self.picture(at: 330.1 - 5.5, plan: self.plan).beatLines.isEmpty, "15.9 s ahead")
    }

    func testGainAndBassFollowTheBlend() {
        let picture = self.picture(at: 325, plan: self.plan)
        let curve = BlendCurve(plan: self.plan)
        for progress in [0, 0.25, 0.5, 1] {
            let time = 30 * progress
            let gains = curve.gains(at: progress)
            XCTAssertEqual(picture.gain(.playing, mixTime: time), Double(gains.outgoing), accuracy: 1e-6)
            XCTAssertEqual(picture.gain(.next, mixTime: time), Double(gains.incoming), accuracy: 1e-6)
            XCTAssertEqual(picture.bassIsCut(.playing, mixTime: time + 0.01), progress >= 0.5)
            XCTAssertEqual(picture.bassIsCut(.next, mixTime: time + 0.01), progress < 0.5)
        }
        XCTAssertEqual(picture.gain(.playing, mixTime: -5), 1)
        XCTAssertFalse(picture.bassIsCut(.playing, mixTime: -5))
        XCTAssertEqual(picture.gain(.next, mixTime: 35), 1)
        XCTAssertFalse(picture.bassIsCut(.next, mixTime: 35))
    }
}
