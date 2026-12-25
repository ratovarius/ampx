@testable import AmpX
import XCTest

/// Lights spec § The MIDI contract: the notes.
final class LightsLookTests: LightsTimelineTestCase {
    func testLookForEveryKind() {
        let expected: [RekordboxPhraseKind: LightsLook] = [
            .other: .groove, .intro: .groove, .outro: .groove, .verse: .groove,
            .up: .build, .chorus: .drop, .down: .breakdown, .bridge: .breakdown,
        ]
        for kind in RekordboxPhraseKind.allCases {
            XCTAssertEqual(LightsLook(kind), expected[kind], "\(kind)")
        }
        XCTAssertEqual([LightsLook.home, .groove, .build, .drop, .breakdown].map(\.rawValue), [61, 62, 63, 64, 65])
    }

    func testNoPhrasesIsGrooveAndNoGridIsHome() {
        XCTAssertEqual(LightsLook(deck: self.deck([(0, 120)]), beat: 40), .groove)
        XCTAssertEqual(LightsLook(deck: self.phrased([(33, .chorus)]), beat: 31.9), .groove, "before the first phrase")
        XCTAssertEqual(LightsLook(deck: self.phrased([(33, .chorus)]), beat: 32), .drop)
        XCTAssertEqual(LightsLook(deck: self.bare(), beat: 0), .home)
        let bare = self.bare()
        let messages = self.run(0.1 ..< 3) { self.playing(bare, at: $0, host: $0) }
        XCTAssertEqual(messages, [LightsMessage(kind: .noteOn(61), host: 0.1)])
    }

    func testLookChangesOnThePhraseBeat() {
        let deck = self.phrased([(1, .intro), (33, .up), (65, .chorus)])
        let messages = self.run(0.1 ..< 34) { self.playing(deck, at: $0, host: $0) }
        for (host, new, old) in [(16.0, UInt8(63), UInt8(62)), (32.0, 64, 63)] {
            let together = messages.filter { abs($0.host - host) < 1e-6 }.map(\.kind)
            XCTAssertEqual(together, [.clock, .noteOn(new), .noteOff(old), .noteOn(60)])
        }
        // With the Start, and with each change.
        XCTAssertEqual(self.hosts(.noteOn(60), messages).map { ($0 * 1000).rounded() }, [2000, 16000, 32000])
        XCTAssertEqual(self.hosts(.noteOff(60), messages).map { ($0 * 1000).rounded() }, [2050, 16050, 32050])
        XCTAssertEqual(self.hosts(.start, messages).count, 1)
    }

    func testDownbeatOnlyOnABarLine() {
        let deck = self.phrased([(1, .up), (35, .chorus)])
        let messages = self.run(0.1 ..< 20) { self.playing(deck, at: $0, host: $0) }
        XCTAssertEqual(self.hosts(.noteOn(64), messages).first ?? 0, 17, accuracy: 1e-6)
        XCTAssertEqual(self.hosts(.noteOn(60), messages).count, 1, "only with the Start")
    }

    func testSameLookSendsNothing() {
        let deck = self.phrased([(1, .up), (33, .chorus), (65, .chorus)])
        let messages = self.run(20 ..< 40) { self.playing(deck, at: $0, host: $0) }
        XCTAssertEqual(self.hosts(.noteOn(64), messages), [20])
        XCTAssertEqual(self.hosts(.noteOn(60), messages).count, 1, "only with the Start")
    }

    func testExactlyOneLookIsHeld() {
        let a = self.phrased([(1, .intro), (9, .up), (17, .chorus)])
        let b = self.phrased([(1, .intro), (17, .down), (33, .chorus)])
        let mix = Mix(a: a, b: b, rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap))
        let bare = self.bare()
        let messages = self.run(0.1 ..< 40) { host in
            switch host {
            case ..<30: mix.moment(host, switched: host >= 16.03)
            case ..<35: self.playing(b, at: host + 100, host: host)
            default: self.playing(bare, at: host - 35, host: host)
            }
        }
        for (host, notes) in self.held(messages) {
            XCTAssertEqual(notes.intersection(self.looks).count, 1, "\(notes) at \(host)")
        }
        XCTAssertEqual(Set(messages.map(\.kind)).intersection([.noteOn(61), .noteOn(62), .noteOn(63), .noteOn(64), .noteOn(65)]).count, 5)
    }

    // MARK: - Pause and stop

    func testPauseKeepsTheLook() {
        let deck = self.phrased([(1, .chorus)])
        let messages = self.run(0.1 ..< 60) { $0 < 5 ? self.playing(deck, at: $0, host: $0) : self.still(.paused, host: $0) }
        XCTAssertEqual(self.hosts(.stop, messages).count, 1)
        XCTAssertTrue(self.hosts(.noteOff(64), messages).isEmpty)
        XCTAssertTrue(self.timeline.isIdle)
    }

    /// Paused right after a Start, note 60 still ends.
    func testPauseEndsShortNotes() {
        let deck = self.deck([(0, 120)])
        var messages = self.run(0.1 ..< 2.01) { self.playing(deck, at: $0, host: $0) }
        messages += self.timeline.advance(to: 2.01, self.still(.paused, host: 2.01))
        XCTAssertFalse(self.timeline.isIdle)
        messages += self.run(2.015 ..< 2.1) { self.still(.paused, host: $0) }
        XCTAssertEqual(self.held(messages).last?.notes, [62])
        XCTAssertTrue(self.timeline.isIdle)
    }

    func testStopReleasesEverythingAfterTheGrace() {
        let mix = Mix(
            a: self.phrased([(1, .chorus)]), b: self.deck([(0, 120)]), rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        var messages = self.run(0.1 ..< 10) { mix.moment($0, switched: false) }
        XCTAssertEqual(self.held(messages).last?.notes, [64, 66])
        messages += self.run(10 ..< 10.45) { self.still(.stopped, host: $0) }
        XCTAssertEqual(self.hosts(.stop, messages).first ?? 0, 10, accuracy: 0.0201)
        XCTAssertEqual(self.held(messages).last?.notes, [64, 66])
        XCTAssertFalse(self.timeline.isIdle)
        messages += self.run(10.45 ..< 10.6) { self.still(.stopped, host: $0) }
        XCTAssertEqual(self.held(messages).last?.notes, [])
        XCTAssertEqual(self.hosts(.noteOff(64), messages).first ?? 0, 10.5, accuracy: 1e-6)
        XCTAssertTrue(self.timeline.isIdle)
    }

    func testNextTrackWithinTheGraceStaysLit() {
        let a = self.phrased([(1, .chorus)]), b = self.phrased([(1, .intro)])
        let messages = self.run(0.1 ..< 14) { host in
            switch host {
            case ..<10: self.playing(a, at: host, host: host)
            case ..<10.3: self.still(.stopped, host: host)
            case ..<10.9: self.still(.playing, host: host)
            default: self.playing(b, at: host - 10.3, host: host)
            }
        }
        XCTAssertTrue(self.held(messages).allSatisfy { $0.notes.intersection(self.looks).count == 1 })
        XCTAssertEqual(self.hosts(.noteOn(62), messages).first ?? 0, 10.9, accuracy: 0.0051)
    }

    func testReleaseLeavesNothingHeld() {
        let mix = Mix(
            a: self.deck([(0, 120)]), b: self.deck([(0, 120)]), rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        var messages = self.run(0.1 ..< 16.01) { mix.moment($0, switched: false) }
        XCTAssertEqual(self.held(messages).last?.notes, [62, 66, 67])
        messages += self.timeline.release(at: 16.03)
        XCTAssertEqual(self.held(messages).last?.notes, [])
        XCTAssertEqual(self.hosts(.stop, messages), [16.03])
        XCTAssertTrue(self.timeline.isIdle)
    }

    // MARK: - Mix notes

    func testMixNotes() {
        let mix = Mix(
            a: self.phrased([(1, .chorus)]), b: self.phrased([(1, .intro), (17, .down)]), rate: 1,
            kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        let messages = self.run(0.1 ..< 30) { mix.moment($0, switched: $0 >= 16.03) }
        XCTAssertEqual(self.hosts(.noteOn(66), messages).count, 1)
        XCTAssertEqual(self.hosts(.noteOn(66), messages).first ?? 0, 8, accuracy: 0.0251)
        XCTAssertEqual(self.hosts(.noteOff(66), messages).count, 1)
        XCTAssertEqual(self.hosts(.noteOff(66), messages).first ?? 0, 24, accuracy: 0.0251)
        XCTAssertEqual(self.hosts(.noteOn(67), messages).count, 1)
        XCTAssertEqual(self.hosts(.noteOn(67), messages).first ?? 0, 16, accuracy: 1e-6)
        XCTAssertEqual(self.hosts(.noteOff(67), messages).first ?? 0, 16.05, accuracy: 1e-6)
        // B's break starts on the switch.
        XCTAssertEqual(self.hosts(.noteOn(65), messages).first ?? 0, 16, accuracy: 1e-6)
        XCTAssertEqual(self.hosts(.noteOff(64), messages).count, 1)
    }

    func testBassSwapOnlyInABassSwap() {
        for kind in [MixPlan.Kind.beatmatched(rate: 1, transition: .crossfade), .crossfade] {
            self.timeline = LightsTimeline()
            let mix = Mix(a: self.deck([(0, 120)]), b: self.deck([(0, 120)]), rate: 1, kind: kind)
            let messages = self.run(0.1 ..< 20) { mix.moment($0, switched: $0 >= 16) }
            XCTAssertTrue(self.hosts(.noteOn(67), messages).isEmpty)
            XCTAssertEqual(self.hosts(.noteOn(66), messages).count, 1)
        }
    }

    func testBassSwapComesEarlyWithNext() {
        let mix = Mix(
            a: self.deck([(0, 120)]), b: self.deck([(0, 120)]), rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        let messages = self.run(0.1 ..< 20) { mix.moment($0, switched: $0 >= 12) }
        XCTAssertEqual(self.hosts(.noteOn(67), messages).count, 1)
        XCTAssertEqual(self.hosts(.noteOn(67), messages).first ?? 0, 12, accuracy: 0.0251)
    }

    /// Lights turned on after the bass swap: it isn't announced late.
    func testTurnedOnAfterTheSwitchSendsNoBassSwap() {
        let mix = Mix(
            a: self.deck([(0, 120)]), b: self.deck([(0, 120)]), rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        let messages = self.run(18.1 ..< 23) { mix.moment($0, switched: true) }
        XCTAssertTrue(self.hosts(.noteOn(67), messages).isEmpty)
        XCTAssertEqual(self.hosts(.noteOn(66), messages), [18.1])
    }
}
