@testable import AmpX
import XCTest

/// Automix sound spec § Blend, and the DJ mode spec's edge-case table.
final class MixPointsTests: XCTestCase {
    /// 128 BPM from 0 s: a bar is 1.875 s.
    private let bar = 1.875

    private func grid(_ bpm: Double = 128, duration: Double) -> MixGrid {
        MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: duration)!
    }

    private func phrases(endBeat: Int, _ entries: [(Int, RekordboxPhraseKind)]) -> RekordboxPhraseAnalysis {
        RekordboxPhraseAnalysis(mood: 1, endBeat: endBeat, phrases: entries.map { RekordboxPhrase(beat: $0.0, kind: $0.1) })
    }

    private func track(
        _ bpm: Double = 128,
        duration: Double = 375,
        trackClass: TrackClass = .steady,
        phrases: RekordboxPhraseAnalysis? = nil
    ) -> AutomixTrack {
        AutomixTrack(duration: duration, trackClass: trackClass, grid: self.grid(bpm, duration: duration), phrases: phrases)
    }

    private func settings(blend: Int = 16, transition: TransitionStyle = .crossfade) -> AutomixSettings {
        var settings = AutomixSettings()
        settings.blendBars = blend
        settings.transition = transition
        return settings
    }

    private func plan(
        _ a: AutomixTrack,
        _ b: AutomixTrack,
        position: Double = 0,
        settings: AutomixSettings? = nil
    ) -> MixPlan? {
        MixPoints.plan(outgoing: a, incoming: b, outgoingRate: 1, outgoingPosition: position, settings: settings ?? self.settings())
    }

    // MARK: - Content end

    func testContentEndPrefersPhraseEndBeat() {
        let a = self.track(phrases: self.phrases(endBeat: 513, [(1, .intro)]))
        XCTAssertEqual(MixPoints.contentEnd(a), 240, accuracy: 1e-9)
    }

    func testContentEndFallsBackToLastFullBar() {
        XCTAssertEqual(MixPoints.contentEnd(self.track(duration: 376)), 375, accuracy: 1e-9)
    }

    func testContentEndWithoutGridIsDuration() {
        XCTAssertEqual(MixPoints.contentEnd(.unknown(duration: 211)), 211)
    }

    // MARK: - Blend

    func testDefaultBlend() throws {
        let plan = try XCTUnwrap(self.plan(self.track(), self.track(duration: 300), settings: AutomixSettings()))
        XCTAssertEqual(plan.kind, .beatmatched(rate: 1, transition: .bassSwap))
        XCTAssertEqual(plan.blendBars, 16)
        XCTAssertEqual(plan.outgoingStart, 176 * self.bar, accuracy: 1e-9, "the last 16-bar boundary that fits")
        XCTAssertEqual(plan.length, 16 * self.bar, accuracy: 1e-9)
        XCTAssertEqual(plan.incomingStart, 0, accuracy: 1e-9)
        XCTAssertEqual(plan.switchTime, 184 * self.bar, accuracy: 1e-9)
    }

    func testBlendLengths() throws {
        for (blend, start, switchBar) in [(8, 192.0, 196.0), (32, 160, 176)] {
            let settings = self.settings(blend: blend, transition: .bassSwap)
            let plan = try XCTUnwrap(self.plan(self.track(), self.track(duration: 300), settings: settings))
            XCTAssertEqual(plan.blendBars, blend)
            XCTAssertEqual(plan.outgoingStart, start * self.bar, accuracy: 1e-9)
            XCTAssertEqual(plan.switchTime, switchBar * self.bar, accuracy: 1e-9)
        }
    }

    /// The beat correction can put B's first downbeat before its file starts; the plan keeps it so the bars still line up.
    func testIncomingDownbeatBeforeFileStart() throws {
        let grid = MixGrid(segments: [RekordboxBeat(start: 0.03, bpm: 128, meter: "4/4", beat: 1)], duration: 300, shift: 0.05)
        let b = AutomixTrack(duration: 300, trackClass: .steady, grid: grid, phrases: nil)
        XCTAssertEqual(try XCTUnwrap(self.plan(self.track(), b)).incomingStart, -0.02, accuracy: 1e-9)
    }

    // MARK: - Bass change

    /// The bar the bass changes at, for a 16-bar blend from bar 176 into a B whose intro lasts `introBars`.
    private func switchBar(introBars: Int, transition: TransitionStyle = .bassSwap) throws -> Double {
        let phrases = self.phrases(endBeat: 600, [(1, .intro), (introBars * 4 + 1, .other)])
        let b = self.track(duration: 300, phrases: phrases)
        let plan = try XCTUnwrap(self.plan(self.track(), b, settings: self.settings(transition: transition)))
        XCTAssertEqual(plan.outgoingStart, 176 * self.bar, accuracy: 1e-9)
        return plan.switchTime / self.bar
    }

    func testBassChangesAtIntroEnd() throws {
        XCTAssertEqual(try self.switchBar(introBars: 6), 182, accuracy: 1e-9)
    }

    func testIntroEndLimits() throws {
        XCTAssertEqual(try self.switchBar(introBars: 4), 180, accuracy: 1e-9)
        XCTAssertEqual(try self.switchBar(introBars: 12), 188, accuracy: 1e-9)
    }

    func testIntroEndTooCloseUsesMiddle() throws {
        XCTAssertEqual(try self.switchBar(introBars: 3), 184, accuracy: 1e-9)
        XCTAssertEqual(try self.switchBar(introBars: 13), 184, accuracy: 1e-9)
    }

    func testNoLeadingIntroUsesMiddle() throws {
        let b = self.track(duration: 300, phrases: self.phrases(endBeat: 600, [(1, .other), (25, .intro), (49, .other)]))
        let plan = try XCTUnwrap(self.plan(self.track(), b, settings: self.settings(transition: .bassSwap)))
        XCTAssertEqual(plan.switchTime, 184 * self.bar, accuracy: 1e-9)
    }

    func testCrossfadeSwitchesHalfway() throws {
        XCTAssertEqual(try self.switchBar(introBars: 6, transition: .crossfade), 184, accuracy: 1e-9)
    }

    /// B's intro is counted in B's bars, which are not A's in a half-tempo mix.
    func testOctaveMixUsesMiddle() throws {
        let b = self.track(87, duration: 600, phrases: self.phrases(endBeat: 600, [(1, .intro), (25, .other)]))
        let plan = try XCTUnwrap(self.plan(self.track(174), b, settings: self.settings(transition: .bassSwap)))
        XCTAssertEqual(plan.blendBars, 16)
        XCTAssertEqual(plan.switchTime - plan.outgoingStart, 8 * 240.0 / 174, accuracy: 1e-9)
    }

    // MARK: - Plain crossfade

    func testSetChangingOrNoGridGivesPlainCrossfade() throws {
        for trackClass in [TrackClass.set, .changing, .noGrid] {
            for (a, b) in [(self.track(trackClass: trackClass), self.track()), (self.track(), self.track(trackClass: trackClass))] {
                let plan = try XCTUnwrap(self.plan(a, b))
                XCTAssertEqual(plan.kind, .crossfade, "\(trackClass)")
                XCTAssertEqual(plan.length, 6, accuracy: 1e-9)
                XCTAssertEqual(plan.outgoingStart, MixPoints.contentEnd(a) - 6, accuracy: 1e-9)
                XCTAssertEqual(plan.incomingStart, 0)
            }
        }
    }

    func testUnknownTrackGivesPlainCrossfade() throws {
        let plan = try XCTUnwrap(self.plan(self.track(), .unknown(duration: 200)))
        XCTAssertEqual(plan.kind, .crossfade)
        let reverse = try XCTUnwrap(self.plan(.unknown(duration: 200), self.track()))
        XCTAssertEqual(reverse.kind, .crossfade)
        XCTAssertEqual(reverse.outgoingStart, 194, accuracy: 1e-9)
    }

    func testTempoOutsideClampGivesCrossfade() throws {
        XCTAssertEqual(try XCTUnwrap(self.plan(self.track(128), self.track(138))).kind, .crossfade)
    }

    func testHalfTempoTrackIsOctaveNormalised() throws {
        let plan = try XCTUnwrap(self.plan(self.track(174), self.track(87, duration: 600)))
        XCTAssertEqual(plan.kind, .beatmatched(rate: 1, transition: .crossfade))
    }

    // MARK: - Short incoming track

    func testShortIncomingShortensBlendToAThird() throws {
        let plan = try XCTUnwrap(self.plan(self.track(), self.track(duration: 30 * self.bar), settings: self.settings(blend: 32)))
        XCTAssertEqual(plan.blendBars, 8, "30 bars / 3 = 10, rounded down to 8")
    }

    /// The 4-bar limits follow the shortened blend, not the setting.
    func testShortIncomingChangesBassHalfway() throws {
        for (bars, blend) in [(30, 8), (15, 4)] {
            let phrases = self.phrases(endBeat: bars * 4 + 1, [(1, .intro), (25, .other)])
            let b = self.track(duration: Double(bars) * self.bar, phrases: phrases)
            let plan = try XCTUnwrap(self.plan(self.track(), b, settings: self.settings(blend: 32, transition: .bassSwap)))
            XCTAssertEqual(plan.blendBars, blend)
            XCTAssertEqual(plan.switchTime - plan.outgoingStart, Double(blend / 2) * self.bar, accuracy: 1e-9)
        }
    }

    func testVeryShortIncomingGivesCrossfade() throws {
        XCTAssertEqual(try XCTUnwrap(self.plan(self.track(), self.track(duration: 20))).kind, .crossfade)
    }

    // MARK: - Position already past the mix-out

    func testPositionPastMixOutGivesCrossfadeAtContentEnd() throws {
        let plan = try XCTUnwrap(self.plan(self.track(), self.track(), position: 355))
        XCTAssertEqual(plan.kind, .crossfade)
        XCTAssertEqual(plan.outgoingStart, 369, accuracy: 1e-9)
        XCTAssertEqual(plan.length, 6, accuracy: 1e-9)
    }

    func testPositionInsideLastSixSecondsCrossfadesOverRemaining() throws {
        let plan = try XCTUnwrap(self.plan(self.track(), self.track(), position: 371))
        XCTAssertEqual(plan.outgoingStart, 371, accuracy: 1e-9)
        XCTAssertEqual(plan.length, 4, accuracy: 1e-9)
    }

    func testUnderOneSecondLeftGivesNil() {
        XCTAssertNil(self.plan(self.track(), self.track(), position: 374.5))
    }

    // MARK: - Reasons (Automix window spec § Display)

    private func reason(_ a: AutomixTrack, _ b: AutomixTrack, position: Double = 0) -> CrossfadeReason? {
        self.plan(a, b, position: position)?.reason
    }

    func testReasonNotInLibrary() {
        XCTAssertEqual(self.reason(self.track(), .unknown(duration: 300)), .notInLibrary(.next))
    }

    func testReasonMissing() {
        XCTAssertEqual(self.reason(.unknown(duration: 300, source: .missing), self.track()), .missing(.playing))
    }

    func testReasonClasses() {
        for (trackClass, expected) in [
            (TrackClass.set, CrossfadeReason.djSet(.next)), (.changing, .changesTempo(.next)), (.noGrid, .noGrid(.next)),
        ] {
            XCTAssertEqual(self.reason(self.track(), self.track(trackClass: trackClass)), expected)
        }
        let withoutGrid = AutomixTrack(duration: 300, trackClass: .steady, grid: nil, phrases: nil)
        XCTAssertEqual(self.reason(self.track(), withoutGrid), .noGrid(.next))
    }

    func testReasonTempoTooFar() throws {
        guard case let .tempoTooFar(percent) = try XCTUnwrap(self.reason(self.track(128), self.track(140))) else {
            return XCTFail("expected tempoTooFar")
        }
        XCTAssertEqual(percent, 9.375, accuracy: 0.01)
    }

    func testReasonTooShort() {
        XCTAssertEqual(self.reason(self.track(duration: 20), self.track()), .tooShort(.playing))
        XCTAssertEqual(self.reason(self.track(), self.track(duration: 15)), .tooShort(.next))
    }

    func testReasonTooLate() {
        XCTAssertEqual(self.reason(self.track(), self.track(), position: 176 * self.bar + 1), .tooLate(bars: 16))
        XCTAssertEqual(self.reason(self.track(), .unknown(duration: 300), position: 371), .notInLibrary(.next))
    }

    func testPlayingTrackComesFirst() {
        XCTAssertEqual(self.reason(self.track(trackClass: .set), .unknown(duration: 300)), .djSet(.playing))
    }

    func testBeatmatchedHasNoReason() throws {
        XCTAssertNil(try XCTUnwrap(self.plan(self.track(), self.track())).reason)
    }

    // MARK: - Mix now (Automix window spec § MIX NOW)

    private func now(_ a: AutomixTrack, _ b: AutomixTrack, at position: Double, rate: Double = 1, blend: Int = 16) -> MixPlan? {
        MixPoints.planNow(outgoing: a, incoming: b, outgoingRate: rate, outgoingPosition: position, settings: self.settings(blend: blend))
    }

    func testNowStartsAtNextBarTwoSecondsAway() throws {
        for rate in [1, 1.05] {
            let plan = try XCTUnwrap(self.now(self.track(), self.track(), at: 10, rate: rate))
            XCTAssertEqual(plan.outgoingStart, 7 * self.bar, accuracy: 1e-9)
            XCTAssertEqual(plan.blendBars, 16)
            XCTAssertEqual(plan.length, 16 * self.bar, accuracy: 1e-9)
            XCTAssertEqual(plan.switchTime, 15 * self.bar, accuracy: 1e-9)
            XCTAssertNil(plan.reason)
        }
    }

    /// The 2 s are playback, which a faster track covers in fewer file seconds: 11.1 + 2 is before bar 7, 11.1 + 2 × 1.05 after.
    func testNowCountsPlaybackSeconds() throws {
        XCTAssertEqual(try XCTUnwrap(self.now(self.track(), self.track(), at: 11.1)).outgoingStart, 7 * self.bar, accuracy: 1e-9)
        let faster = try XCTUnwrap(self.now(self.track(), self.track(), at: 11.1, rate: 1.05))
        XCTAssertEqual(faster.outgoingStart, 8 * self.bar, accuracy: 1e-9)
    }

    func testNowShortensBlendToFit() throws {
        for (position, start, blend) in [(176.5, 178.0, 16), (188.5, 190, 8)] {
            let plan = try XCTUnwrap(self.now(self.track(), self.track(), at: position * self.bar, blend: 32))
            XCTAssertEqual(plan.outgoingStart, start * self.bar, accuracy: 1e-9)
            XCTAssertEqual(plan.blendBars, blend)
        }
    }

    func testNowTooCloseToEndCrossfades() throws {
        let plan = try XCTUnwrap(self.now(self.track(), self.track(), at: 194 * self.bar))
        XCTAssertEqual(plan.kind, .crossfade)
        XCTAssertEqual(plan.reason, .tooLate(bars: 8))
        XCTAssertEqual(plan.outgoingStart, 194 * self.bar + 2, accuracy: 1e-9)
    }

    func testNowUnmatchedCrossfades() throws {
        let plan = try XCTUnwrap(self.now(self.track(), .unknown(duration: 300), at: 10))
        XCTAssertEqual(plan.kind, .crossfade)
        XCTAssertEqual(plan.outgoingStart, 12, accuracy: 1e-9)
        XCTAssertEqual(plan.length, 6, accuracy: 1e-9)
        XCTAssertEqual(plan.switchTime, 15, accuracy: 1e-9)
        XCTAssertEqual(plan.reason, .notInLibrary(.next))
    }

    // MARK: - Vocals (better mixes spec § Vocal clashes)

    private func singing(_ stretches: [ClosedRange<Double>]?, bpm: Double = 128) -> AutomixTrack {
        var track = self.track(bpm)
        track.vocals = stretches?.map { VocalStretch(start: $0.lowerBound, end: $0.upperBound) }
        return track
    }

    /// `a` is the playing track's vocals; the next one sings from 0 to 60 s.
    private func assertPlan(
        _ a: ClosedRange<Double>,
        blend: Int = 16,
        position: Double = 0,
        _ start: Double,
        _ bars: Int,
        _ vocals: MixVocals?,
        line: UInt = #line
    ) throws {
        let plan = try XCTUnwrap(
            self.plan(self.singing([a]), self.singing([0 ... 60]), position: position, settings: self.settings(blend: blend))
        )
        XCTAssertEqual(plan.kind, .beatmatched(rate: 1, transition: .crossfade), line: line)
        XCTAssertEqual(plan.outgoingStart, start, accuracy: 1e-9, line: line)
        XCTAssertEqual(plan.blendBars, bars, line: line)
        XCTAssertEqual(plan.length, Double(bars) * self.bar, accuracy: 1e-9, line: line)
        XCTAssertEqual(plan.vocals, vocals, line: line)
    }

    func testNoClashKeepsThePlan() throws {
        try self.assertPlan(200 ... 329, 330, 16, nil)
    }

    func testMovesSixteenBarsEarlier() throws {
        try self.assertPlan(335 ... 350, 300, 16, .moved(bars: 16))
    }

    func testShortensBeforeMovingFar() throws {
        try self.assertPlan(302 ... 350, 360, 8, .shortened(bars: 8))
    }

    func testMovesThirtyTwoBars() throws {
        try self.assertPlan(302 ... 375, 270, 16, .moved(bars: 32))
    }

    func testLongBlendShortensToSixteen() throws {
        try self.assertPlan(242 ... 325, blend: 32, 330, 16, .shortened(bars: 16))
    }

    func testLongBlendMovesFortyEight() throws {
        try self.assertPlan(272 ... 375, blend: 32, 210, 32, .moved(bars: 48))
    }

    func testNeverMovesIntoTheFirstHalf() throws {
        try self.assertPlan(262 ... 375, blend: 32, 300, 32, .overlap)
    }

    func testSeekPastAMovedMix() throws {
        try self.assertPlan(335 ... 350, position: 305, 360, 8, .shortened(bars: 8))
    }

    /// The usual place has passed, the shortened mix's hasn't.
    func testShortenedMixLastsUntilItStarts() throws {
        for position in [0, 320, 331, 345, 359.9] {
            try self.assertPlan(302 ... 350, position: position, 360, 8, .shortened(bars: 8))
        }
        for position in [0, 299.9, 301, 329.9] {
            try self.assertPlan(242 ... 325, blend: 32, position: position, 330, 16, .shortened(bars: 16))
        }
    }

    func testPastEveryChoiceIsTooLate() throws {
        func assertTooLate(_ a: ClosedRange<Double>, blend: Int = 16, position: Double, line: UInt = #line) throws {
            let plan = try XCTUnwrap(
                self.plan(self.singing([a]), self.singing([0 ... 60]), position: position, settings: self.settings(blend: blend))
            )
            XCTAssertEqual(plan.reason, .tooLate(bars: blend), line: line)
            XCTAssertEqual(plan.outgoingStart, 369, accuracy: 1e-9, line: line)
            XCTAssertNil(plan.vocals, line: line)
        }
        try assertTooLate(335 ... 350, position: 361)
        try assertTooLate(200 ... 329, position: 331)
        try assertTooLate(262 ... 375, blend: 32, position: 301)
    }

    func testFourSecondsIsNotAClash() throws {
        try self.assertPlan(335 ... 339, 330, 16, nil)
        try self.assertPlan(335 ... 339.1, 300, 16, .moved(bars: 16))
    }

    func testClashCountsHeardSeconds() throws {
        func vocals(_ a: AutomixTrack, _ b: AutomixTrack, rate: Double = 1) throws -> MixVocals? {
            try XCTUnwrap(MixPoints.plan(
                outgoing: a, incoming: b, outgoingRate: rate, outgoingPosition: 0, settings: self.settings()
            )).vocals
        }
        let singing = self.singing([330 ... 375])
        XCTAssertNotNil(try vocals(singing, self.singing([10 ... 13.95], bpm: 132)), "slowed down, it lasts longer")
        XCTAssertNil(try vocals(singing, self.singing([10 ... 13.95])))
        XCTAssertNil(try vocals(self.singing([335 ... 339.1]), self.singing([0 ... 60]), rate: 1.05))
    }

    func testNoVocalDataIsNoClash() throws {
        for (a, b) in [([330.0 ... 375], nil), (nil, [0.0 ... 60])] as [([ClosedRange<Double>]?, [ClosedRange<Double>]?)] {
            let plan = try XCTUnwrap(self.plan(self.singing(a), self.singing(b)))
            XCTAssertEqual(plan.outgoingStart, 330, accuracy: 1e-9)
            XCTAssertNil(plan.vocals)
        }
    }

    func testMixNowOnlyWarns() throws {
        func now(_ a: ClosedRange<Double>) throws -> MixPlan {
            try XCTUnwrap(MixPoints.planNow(
                outgoing: self.singing([a]), incoming: self.singing([0 ... 60]), outgoingRate: 1, outgoingPosition: 100,
                settings: self.settings()
            ))
        }
        XCTAssertEqual(try now(100 ... 200).vocals, .overlap)
        XCTAssertEqual(try now(100 ... 200).outgoingStart, 103.125, accuracy: 1e-9)
        XCTAssertNil(try now(200 ... 300).vocals)
    }

    func testCrossfadeIsNotChecked() throws {
        let plan = try XCTUnwrap(self.plan(self.singing([330 ... 375]), self.singing([0 ... 60], bpm: 150)))
        XCTAssertEqual(plan.kind, .crossfade)
        XCTAssertNil(plan.vocals)
    }
}
