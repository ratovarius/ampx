@testable import AmpX
import XCTest

/// Automix window spec § Display: the status and reasons tables.
final class AutomixReadoutTests: XCTestCase {
    private let bar = 1.875

    private func grid(_ bpm: Double) -> MixGrid? {
        MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: 375)
    }

    private func deck(_ title: String, bpm: Double = 128, camelot: String? = "8A") -> AutomixStatus.Deck {
        AutomixStatus.Deck(
            trackID: UUID(), url: URL(fileURLWithPath: "/Music/\(title).mp3"), title: "Artist - \(title)",
            bpm: bpm, camelot: camelot, grid: self.grid(bpm), duration: 375
        )
    }

    /// 128 BPM into 129.03: B plays at 0.992, 16 bars from bar 176 (330 s), bass at bar 184.
    private func beatmatched(rate: Double = 0.992, transition: TransitionStyle = .bassSwap, bars: Int = 16) -> MixPlan {
        MixPlan(
            kind: .beatmatched(rate: rate, transition: transition), outgoingStart: 330, incomingStart: 0,
            length: Double(bars) * self.bar, blendBars: bars, switchTime: 330 + Double(bars / 2) * self.bar
        )
    }

    private func crossfade(_ reason: CrossfadeReason, length: Double = 6) -> MixPlan {
        MixPlan(
            kind: .crossfade, outgoingStart: 369, incomingStart: 0, length: length, blendBars: 0,
            switchTime: 369 + length / 2, reason: reason
        )
    }

    private func readout(
        _ phase: AutomixStatus.Phase = .planned,
        plan: MixPlan? = nil,
        at time: Double,
        rate: Double = 1,
        next: AutomixStatus.Deck? = nil,
        easing: Double? = nil
    ) -> AutomixReadout {
        var status = AutomixStatus()
        status.phase = phase
        let now = self.deck("A")
        status.now = now
        status.next = next ?? self.deck("B", bpm: 128 / 0.992)
        status.plan = plan
        status.easing = easing
        return AutomixReadout(clock: MixClock(status: status, fileTime: time, rate: rate))
    }

    // MARK: - Status table

    func testPlanned() {
        let readout = self.readout(plan: self.beatmatched(), at: 270)
        XCTAssertEqual(readout.label, "MIX IN")
        XCTAssertEqual(readout.seconds, 60)
        XCTAssertEqual(readout.line, "16 BARS · BASS SWAP")
        XCTAssertEqual(readout.detail, "SAME KEY · NEXT TEMPO \u{2212}0.8%")
        XCTAssertEqual(readout.cells, 16)
        XCTAssertEqual(readout.filled, 0)
        XCTAssertEqual(readout.swapCell, 8)
        XCTAssertEqual(readout.lamp, .on)
        XCTAssertEqual(readout.lampText, "BEATMATCHED")
        XCTAssertFalse(readout.isWarning)
    }

    func testMixingCountsBars() {
        let readout = self.readout(.mixing, plan: self.beatmatched(), at: 330 + 5.7 * self.bar)
        XCTAssertEqual(readout.label, "BASS SWAP IN")
        XCTAssertEqual(readout.seconds, 5, "2.3 bars are 4.3 s")
        XCTAssertEqual(readout.line, "MIXING · BAR 6 OF 16")
        XCTAssertEqual(readout.detail, "TEMPO MATCHED 129.0 → 128.0")
        XCTAssertEqual(readout.filled, 5.7, accuracy: 1e-6)
        XCTAssertEqual(readout.swapCell, 8)
        XCTAssertEqual(readout.lampText, "BEATMATCHED")

        let after = self.readout(.mixing, plan: self.beatmatched(), at: 330 + 10 * self.bar)
        XCTAssertEqual(after.label, "MIX ENDS IN")
        XCTAssertEqual(after.seconds, 12)
        XCTAssertEqual(after.line, "MIXING · BAR 11 OF 16")
        let end = self.readout(.mixing, plan: self.beatmatched(), at: 330 + 16 * self.bar)
        XCTAssertEqual(end.line, "MIXING · BAR 16 OF 16")
    }

    func testShortBlendHasItsOwnCells() {
        let readout = self.readout(plan: self.beatmatched(bars: 12), at: 270)
        XCTAssertEqual(readout.cells, 12)
        XCTAssertEqual(readout.line, "12 BARS · BASS SWAP")
        XCTAssertEqual(readout.swapCell, 6)
    }

    func testEasingFillsCells() {
        let readout = self.readout(plan: self.beatmatched(), at: 20, rate: 0.992, easing: 0.25)
        XCTAssertEqual(readout.label, "MIX IN")
        XCTAssertEqual(readout.line, "BACK TO ITS OWN TEMPO")
        XCTAssertEqual(readout.detail, "126.98 → 128.00 BPM")
        XCTAssertEqual(readout.cells, 16)
        XCTAssertEqual(readout.filled, 4)
        XCTAssertNil(readout.swapCell)
        XCTAssertEqual(readout.lampText, "BEATMATCHED")
    }

    func testEasingBeforeAPlainCrossfadeKeepsItsLamp() {
        let readout = self.readout(plan: self.crossfade(.noGrid(.next)), at: 20, rate: 0.992, easing: 0.5)
        XCTAssertEqual(readout.line, "BACK TO ITS OWN TEMPO")
        XCTAssertEqual(readout.lamp, .warning)
        XCTAssertEqual(readout.lampText, "CROSSFADE")
        XCTAssertFalse(readout.isWarning)
    }

    func testPlainCrossfade() {
        let plan = self.crossfade(.notInLibrary(.next))
        let before = self.readout(plan: plan, at: 360)
        XCTAssertEqual(before.label, "MIX IN")
        XCTAssertEqual(before.seconds, 9)
        XCTAssertEqual(before.line, "6-SECOND CROSSFADE")
        XCTAssertEqual(before.lamp, .warning)
        XCTAssertEqual(before.lampText, "CROSSFADE")
        XCTAssertTrue(before.isWarning)
        XCTAssertNil(before.swapCell)
        let during = self.readout(.mixing, plan: plan, at: 372)
        XCTAssertEqual(during.label, "MIX ENDS IN")
        XCTAssertEqual(during.seconds, 3)
        XCTAssertEqual(during.filled, Double(during.cells) / 2, accuracy: 1e-9)
        XCTAssertEqual(self.readout(plan: self.crossfade(.djSet(.next), length: 4), at: 360).line, "4-SECOND CROSSFADE")
    }

    func testLastTrack() {
        let off = self.readout(.lastTrack(autoAdd: false), at: 300)
        XCTAssertEqual(off.label, "TRACK ENDS IN")
        XCTAssertEqual(off.seconds, 75)
        XCTAssertEqual(off.line, "LAST TRACK")
        XCTAssertEqual(off.detail, "AUTO-ADD IS OFF")
        XCTAssertEqual(off.lamp, .off)
        XCTAssertEqual(self.readout(.lastTrack(autoAdd: true), at: 300).detail, "NOTHING TO ADD")
    }

    func testOff() {
        let readout = self.readout(.off, at: 300)
        XCTAssertEqual(readout.label, "TRACK ENDS IN")
        XCTAssertEqual(readout.line, "AUTOMIX IS OFF")
        XCTAssertEqual(readout.detail, "TRACKS PLAY ONE AFTER ANOTHER")
        XCTAssertEqual(readout.lamp, .off)
        XCTAssertEqual(readout.lampText, "NOT MIXING")
    }

    func testStopped() {
        let readout = AutomixReadout(clock: MixClock(status: AutomixStatus(), fileTime: 0, rate: 1))
        XCTAssertEqual(readout.label, "")
        XCTAssertNil(readout.seconds)
        XCTAssertEqual(readout.line, "NOTHING PLAYING")
        XCTAssertEqual(readout.lamp, .off)
    }

    /// Under a second left before the content ends: there is no plan, and the tracks play one after another.
    func testNoRoomForAMix() {
        let readout = self.readout(at: 374.5)
        XCTAssertEqual(readout.label, "TRACK ENDS IN")
        XCTAssertEqual(readout.line, "TOO LATE TO MIX")
        XCTAssertEqual(readout.lamp, .off)
    }

    // MARK: - Reasons table

    func testReasonTexts() {
        let texts: [(CrossfadeReason, String)] = [
            (.notInLibrary(.playing), "THIS TRACK IS NOT IN THE LIBRARY"),
            (.notInLibrary(.next), "NEXT TRACK IS NOT IN THE LIBRARY"),
            (.missing(.next), "NEXT TRACK IS MARKED MISSING"),
            (.djSet(.next), "NEXT TRACK IS A DJ SET"),
            (.noGrid(.playing), "THIS TRACK HAS NO BEAT GRID"),
            (.changesTempo(.next), "NEXT TRACK CHANGES TEMPO"),
            (.tempoTooFar(percent: 9.375), "TEMPO TOO FAR: +9.4%"),
            (.tempoTooFar(percent: -7.04), "TEMPO TOO FAR: \u{2212}7.0%"),
            (.tooShort(.next), "NEXT TRACK IS TOO SHORT"),
            (.tooLate(bars: 16), "TOO LATE FOR 16 BARS"),
        ]
        for (reason, text) in texts {
            XCTAssertEqual(self.readout(plan: self.crossfade(reason), at: 300).detail, text)
        }
    }

    // MARK: - Details

    func testKeyDetail() {
        for (camelot, expected) in [
            ("8A", "SAME KEY · "), ("9A", "KEY +1 · "), ("7A", "KEY \u{2212}1 · "), ("8B", "RELATIVE KEY · "),
            ("3B", "8A → 3B · "), (nil, ""),
        ] as [(String?, String)] {
            let next = self.deck("B", bpm: 128, camelot: camelot)
            let readout = self.readout(plan: self.beatmatched(rate: 1), at: 270, next: next)
            XCTAssertEqual(readout.detail, expected + "NEXT TEMPO ±0.0%")
        }
    }

    func testCrossfadeStyleHasNoSwap() {
        let plan = self.beatmatched(transition: .crossfade)
        let before = self.readout(plan: plan, at: 270)
        XCTAssertEqual(before.line, "16 BARS · CROSSFADE")
        XCTAssertNil(before.swapCell)
        XCTAssertEqual(self.readout(.mixing, plan: plan, at: 331).label, "MIX ENDS IN")
    }

    func testCountdownRoundsUp() {
        XCTAssertEqual(self.readout(plan: self.beatmatched(), at: 330 - 61.2).seconds, 62)
        XCTAssertEqual(self.readout(plan: self.beatmatched(), at: 330 - 0.3).seconds, 1)
        XCTAssertEqual(self.readout(plan: self.beatmatched(), at: 330).seconds, 0)
    }

    // MARK: - Clock

    /// The bass swap makes B the live track mid-mix; the picture and the countdown don't move.
    func testMixTimeContinuousAcrossSwitch() {
        let rate = 127.0 / 128
        var status = AutomixStatus()
        status.phase = .mixing
        status.now = self.deck("A", bpm: 127)
        status.next = self.deck("B", bpm: 128)
        let bar = 240 / 127.0
        let plan = MixPlan(
            kind: .beatmatched(rate: rate, transition: .bassSwap), outgoingStart: 100, incomingStart: 0.2,
            length: 16 * bar, blendBars: 16, switchTime: 100 + 8 * bar
        )
        status.plan = plan
        let before = MixClock(status: status, fileTime: plan.switchTime, rate: 1)
        status.hasSwitched = true
        let after = MixClock(status: status, fileTime: 0.2 + 8 * 1.875, rate: rate)
        XCTAssertEqual(before.mixTime, 8 * bar, accuracy: 1e-9)
        XCTAssertEqual(before.mixTime, after.mixTime, accuracy: 0.001)
    }

    func testMixTimeCountsPlaybackSeconds() {
        var status = AutomixStatus()
        status.phase = .planned
        status.now = self.deck("A")
        status.plan = self.beatmatched()
        let clock = MixClock(status: status, fileTime: 319.5, rate: 1.05)
        XCTAssertEqual(clock.mixTime, -10, accuracy: 1e-9)
    }

    /// The display's tempo is the one being played.
    func testTempoIsWhatPlays() {
        var status = AutomixStatus()
        status.now = self.deck("A", bpm: 128)
        status.next = self.deck("B", bpm: 125)
        status.plan = self.beatmatched(rate: 1.024)
        func clock(_ phase: AutomixStatus.Phase, _ deck: AutomixStatus.Deck?, _ time: Double, _ rate: Double) -> MixClock {
            status.phase = phase
            status.hasSwitched = deck?.trackID == status.next?.trackID
            return MixClock(status: status, fileTime: time, rate: rate)
        }
        XCTAssertEqual(clock(.planned, status.now, 20, 0.992).tempo(.playing) ?? 0, 126.976, accuracy: 1e-9)
        XCTAssertEqual(clock(.planned, status.now, 300, 1).tempo(.next) ?? 0, 125, accuracy: 1e-9)
        XCTAssertEqual(clock(.mixing, status.now, 331, 1).tempo(.next) ?? 0, 128, accuracy: 1e-9)
        XCTAssertEqual(clock(.mixing, status.next, 20, 1.024).tempo(.playing) ?? 0, 128, accuracy: 1e-9)
        XCTAssertEqual(clock(.mixing, status.next, 20, 1.024).tempo(.next) ?? 0, 128, accuracy: 1e-9)
    }

    /// Better mixes spec § Vocal clashes.
    func testVocalTexts() {
        let mixing = "TEMPO MATCHED 129.0 → 128.0"
        for (vocals, planned, isWarning, during) in [
            (MixVocals.moved(bars: 32), "MOVED 32 BARS EARLIER: VOCALS", false, mixing),
            (.shortened(bars: 8), "SHORTENED TO 8 BARS: VOCALS", false, mixing),
            (.overlap, "VOCALS OVERLAP", true, "VOCALS OVERLAP"),
        ] {
            var plan = self.beatmatched()
            plan.vocals = vocals
            let before = self.readout(plan: plan, at: 270)
            XCTAssertEqual(before.detail, planned)
            XCTAssertEqual(before.isWarning, isWarning)
            XCTAssertEqual(before.lamp, .on)
            XCTAssertEqual(before.lampText, "BEATMATCHED")
            let mix = self.readout(.mixing, plan: plan, at: 335)
            XCTAssertEqual(mix.detail, during)
            XCTAssertEqual(mix.isWarning, isWarning)
        }
    }
}
