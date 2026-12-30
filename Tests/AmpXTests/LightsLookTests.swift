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
        XCTAssertEqual([LightsLook.home, .groove, .build, .drop, .breakdown, .dropB].map(\.rawValue), [61, 62, 63, 64, 65, 68])
    }

    func testNoPhrasesIsGrooveAndNoGridIsHome() {
        XCTAssertEqual(self.scene(self.deck([(0, 120)]), 40).look, .groove)
        XCTAssertNil(self.scene(self.deck([(0, 120)]), 40).accent)
        XCTAssertEqual(self.scene(self.phrased([(33, .chorus)]), 31.9).look, .groove, "before the first phrase")
        XCTAssertEqual(self.scene(self.phrased([(33, .chorus)]), 32).look, .drop)
        XCTAssertEqual(self.scene(self.bare(), 0).look, .home)
        XCTAssertNil(self.scene(self.bare(), 0).accent)
        let bare = self.bare()
        let messages = self.run(0.1 ..< 3) { self.playing(bare, at: $0, host: $0) }
        XCTAssertEqual(messages, [LightsMessage(kind: .noteOn(61), host: 0.1)])
    }

    private func scene(_ deck: Deck, _ beat: Double) -> LightsScene {
        LightsScene(deck: deck, beat: beat)
    }

    func testDropsAlternate() {
        let deck = self.phrased([(1, .chorus), (33, .chorus), (65, .down), (97, .chorus), (129, .chorus)])
        let looks = [0, 31.9, 32, 64, 96, 128].map { self.scene(deck, $0).look }
        XCTAssertEqual(looks, [.drop, .drop, .dropB, .breakdown, .drop, .dropB])
    }

    func testBuildEndIsTheLastEightBeatsBeforeADrop() {
        let deck = self.phrased([(1, .up), (33, .chorus), (65, .up), (97, .down), (129, .up), (133, .chorus)])
        XCTAssertEqual([23.9, 24, 31.9, 32].map { self.scene(deck, $0).accent }, [nil, .buildEnd, .buildEnd, nil])
        XCTAssertNil(self.scene(deck, 95).accent, "leads into a break")
        XCTAssertEqual([127.9, 128, 131.9, 132].map { self.scene(deck, $0).accent }, [nil, .buildEnd, .buildEnd, nil], "a short build")
        let split = self.phrased([(1, .up), (29, .up), (33, .chorus)])
        XCTAssertEqual([23.9, 24, 28].map { self.scene(split, $0).accent }, [nil, .buildEnd, .buildEnd])
    }

    func testFillLastsUntilTheSectionEnds() {
        let deck = self.phrased([(1, .chorus), (33, .up), (65, .chorus)], fills: [0: 29, 1: 53])
        XCTAssertEqual([27.9, 28, 31.9, 32].map { self.scene(deck, $0).accent }, [nil, .fill, .fill, nil])
        XCTAssertEqual([52, 55.9, 56, 63.9].map { self.scene(deck, $0).accent }, [.fill, .fill, .buildEnd, .buildEnd])
    }

    /// The music can go on after rekordbox's last section.
    func testFillEndsWithTheLastSection() {
        let deck = self.phrased([(1, .chorus)], fills: [0: 29], endBeat: 33)
        XCTAssertEqual([28, 31.9, 32].map { self.scene(deck, $0).accent }, [.fill, .fill, nil])
    }

    func testPsytranceGenres() {
        for genre in ["Psy-Trance", "Psychedelic", "trance"] {
            XCTAssertTrue(self.scene(self.phrased([(1, .intro)], genre: genre), 0).isPsytrance, genre)
        }
        for genre in [nil, "", "Techno", "Hard Trance"] as [String?] {
            XCTAssertFalse(self.scene(self.phrased([(1, .intro)], genre: genre), 0).isPsytrance, genre ?? "none")
        }
    }

    func testLookChangesOnThePhraseBeat() {
        let deck = self.phrased([(1, .intro), (33, .up), (65, .down)])
        let messages = self.run(0.1 ..< 34) { self.playing(deck, at: $0, host: $0) }
        for (host, new, old) in [(16.0, UInt8(63), UInt8(62)), (32.0, 65, 63)] {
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
        let deck = self.phrased([(1, .up), (33, .verse), (65, .intro)])
        let messages = self.run(20 ..< 40) { self.playing(deck, at: $0, host: $0) }
        XCTAssertEqual(self.hosts(.noteOn(62), messages), [20])
        XCTAssertEqual(self.hosts(.noteOn(60), messages).count, 1, "only with the Start")
    }

    func testExactlyOneLookIsHeld() {
        let a = self.phrased([(1, .intro), (9, .up), (17, .chorus), (25, .chorus)], fills: [1: 11, 2: 21, 3: 29])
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
            XCTAssertFalse(notes.isSuperset(of: [69, 70]), "at \(host)")
        }
        XCTAssertTrue(Set(messages.map(\.kind)).isSuperset(of: [.noteOn(68), .noteOn(69), .noteOn(70)]))
        XCTAssertEqual(Set(messages.map(\.kind)).intersection([.noteOn(61), .noteOn(62), .noteOn(63), .noteOn(64), .noteOn(65)]).count, 5)
    }

    // MARK: - Accents

    func testBuildEndLeadsIntoTheDrop() {
        let deck = self.phrased([(1, .up), (33, .chorus), (65, .chorus)])
        let messages = self.run(0.1 ..< 34) { self.playing(deck, at: $0, host: $0) }
        XCTAssertEqual(self.hosts(.noteOn(69), messages).map { ($0 * 1000).rounded() }, [12000])
        let drop = messages.filter { abs($0.host - 16) < 1e-6 }.map(\.kind)
        XCTAssertEqual(drop, [.clock, .noteOn(64), .noteOff(63), .noteOff(69), .noteOn(60)])
        let second = messages.filter { abs($0.host - 32) < 1e-6 }.map(\.kind)
        XCTAssertEqual(second, [.clock, .noteOn(68), .noteOff(64), .noteOn(60)])
    }

    /// Both accents strobe: they can't stay on while Lightkey's beat stands still.
    func testPauseStopAndSeekReleaseTheAccentAtOnce() {
        let deck = self.phrased([(1, .up), (33, .chorus)], genre: "Trance")
        let moments: [(after: (Double) -> LightsMoment, held: Set<UInt8>)] = [
            ({ self.still(.paused, host: $0) }, [63, 71, 73]), ({ self.still(.stopped, host: $0) }, [63, 71]),
            ({ self.playing(deck, at: $0 - 12, host: $0) }, [63, 71]),
        ]
        for (after, held) in moments {
            self.timeline = LightsTimeline()
            var messages = self.run(0.1 ..< 14.4) { self.playing(deck, at: $0, host: $0) }
            XCTAssertEqual(self.held(messages).last?.notes, [63, 69, 71])
            messages += self.run(14.4 ..< 14.5, after)
            XCTAssertEqual(self.held(messages).last?.notes, held)
            XCTAssertEqual(self.hosts(.noteOff(69), messages).first ?? 0, 14.4, accuracy: 0.0201)
        }
    }

    /// Lightkey's sequences only fall on the beat when their note does.
    func testAccentWaitsForTheBeatAfterASeek() {
        let deck = self.phrased([(1, .up), (33, .chorus)])
        let messages = self.run(12.7 ..< 16.5) { self.playing(deck, at: $0, host: $0) }
        XCTAssertEqual(self.hosts(.noteOn(63), messages), [12.7])
        XCTAssertEqual(self.hosts(.noteOn(69), messages).map { ($0 * 1000).rounded() }, [14000])
    }

    func testNotesNeverComeEarly() {
        let deck = self.phrased([(1, .chorus), (17, .chorus), (33, .up), (65, .chorus)], fills: [1: 29])
        // Easing back to its own tempo, a little slower at every step.
        func file(_ host: Double) -> (time: Double, rate: Double) {
            host < 40 ? (host * 1.04 - host * host * 0.0005, 1.04 - host * 0.001) : (40.8 + host - 40, 1)
        }
        let messages = self.run(0.1 ..< 36) { self.playing(deck, at: file($0).time, rate: file($0).rate, host: $0) }
        let clocks = Set(self.hosts(.clock, messages))
        for (note, beats) in [(UInt8(68), [16.0, 64]), (69, [56]), (70, [28])] {
            let hosts = self.hosts(.noteOn(note), messages)
            XCTAssertTrue(clocks.isSuperset(of: hosts), "\(note)")
            XCTAssertEqual(hosts.count, note == 68 ? 1 : beats.count, "\(note)")
            for (host, beat) in zip(hosts, beats) {
                XCTAssertEqual(file(host).time, beat / 2, accuracy: 0.001, "\(note)")
            }
        }
    }

    // MARK: - Pause and stop

    func testPauseKeepsTheLook() {
        let deck = self.phrased([(1, .chorus)])
        let messages = self.run(0.1 ..< 60) { $0 < 5 ? self.playing(deck, at: $0, host: $0) : self.still(.paused, host: $0) }
        XCTAssertEqual(self.hosts(.stop, messages).count, 1)
        XCTAssertEqual(self.held(messages).last?.notes, [64, 73])
        XCTAssertTrue(self.hosts(.noteOff(64), messages).allSatisfy { $0 < 5 })
        XCTAssertTrue(self.timeline.isIdle)
    }

    /// Paused right after a Start, note 60 still ends.
    func testPauseEndsShortNotes() {
        let deck = self.deck([(0, 120)])
        var messages = self.run(0.1 ..< 2.01) { self.playing(deck, at: $0, host: $0) }
        messages += self.timeline.advance(to: 2.01, self.still(.paused, host: 2.01))
        XCTAssertFalse(self.timeline.isIdle)
        messages += self.run(2.015 ..< 2.1) { self.still(.paused, host: $0) }
        XCTAssertEqual(self.held(messages).last?.notes, [62, 73])
        XCTAssertTrue(self.timeline.isIdle)
    }

    func testStopReleasesEverythingAfterTheGrace() {
        let mix = Mix(
            a: self.phrased([(1, .chorus)], genre: "Trance"), b: self.deck([(0, 120)]), rate: 1,
            kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        var messages = self.run(0.1 ..< 10) { mix.moment($0, switched: false) }
        XCTAssertEqual(self.held(messages).last?.notes, [64, 66, 71])
        messages += self.run(10 ..< 10.45) { self.still(.stopped, host: $0) }
        XCTAssertEqual(self.hosts(.stop, messages).first ?? 0, 10, accuracy: 0.0201)
        XCTAssertEqual(self.held(messages).last?.notes, [64, 66, 71])
        XCTAssertFalse(self.timeline.isIdle)
        messages += self.run(10.45 ..< 10.6) { self.still(.stopped, host: $0) }
        XCTAssertEqual(self.held(messages).last?.notes, [])
        XCTAssertEqual(self.hosts(.noteOff(64), messages).last ?? 0, 10.5, accuracy: 1e-6)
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
            a: self.deck([(0, 120)]), b: self.phrased([(1, .up), (25, .chorus)], genre: "Trance"), rate: 1,
            kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        var messages = self.run(0.1 ..< 16.01) { mix.moment($0, switched: false) }
        XCTAssertEqual(self.held(messages).last?.notes, [60, 63, 66, 67, 69, 71])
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
        XCTAssertEqual(self.hosts(.noteOff(64), messages).filter { $0 > 8 }.count, 1)
    }

    func testMixSwitchesTheWholeScene() {
        let mix = Mix(
            a: self.phrased([(1, .chorus), (65, .down)], fills: [0: 29], genre: "Trance"),
            b: self.phrased([(1, .intro), (17, .down)], genre: "Techno"), rate: 1,
            kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        let messages = self.run(0.1 ..< 23) { mix.moment($0, switched: $0 >= 16.03) }
        XCTAssertEqual(self.held(messages.filter { $0.host < 15.999 }).last?.notes, [64, 66, 70, 71])
        let after = self.held(messages).filter { $0.host >= 15.999 }.map { $0.notes.intersection([62, 63, 64, 65, 68, 69, 70, 71]) }
        XCTAssertTrue(after.allSatisfy { $0 == [65] }, "\(after)")
        XCTAssertEqual(self.hosts(.noteOff(70), messages).map { ($0 * 1000).rounded() }, [16000])
    }

    /// The player calls the next track live a moment before its first bar line: nothing of the bar before it shows.
    func testAnEarlySwitchWaitsForTheBarLine() {
        let mix = Mix(
            a: self.phrased([(1, .chorus), (65, .down)], fills: [0: 29], genre: "Trance"),
            b: self.phrased([(1, .intro), (17, .down)], genre: "Techno"), rate: 1,
            kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        // At 15.965 the switch itself is the next clock.
        for (isOver, switched) in [(false, 15.93), (true, 15.93), (false, 15.965)] {
            let name = "from \(switched), over: \(isOver)"
            self.timeline = LightsTimeline()
            let messages = self.run(0.1 ..< 23) {
                isOver && $0 >= switched
                    ? self.playing(mix.b, at: mix.timeB($0), host: $0) : mix.moment($0, switched: $0 >= switched)
            }
            for kind in [LightsMessage.Kind.noteOn(65), .noteOff(64), .noteOff(70), .noteOff(71), .noteOn(67)] {
                // The drop starts over with the beat, at 2 s.
                let hosts = self.hosts(kind, messages).filter { $0 > 8 }
                XCTAssertEqual(hosts.map { ($0 * 1000).rounded() }, [16000], "\(kind) \(name)")
            }
            XCTAssertTrue(self.hosts(.noteOn(62), messages).isEmpty, name)
            XCTAssertEqual(self.hosts(.start, messages).count, 1)
        }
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
        let messages = self.run(0.1 ..< 20) { mix.moment($0, next: 12) }
        XCTAssertEqual(self.hosts(.noteOn(67), messages).count, 1)
        XCTAssertEqual(self.hosts(.noteOn(67), messages).first ?? 0, 12.02, accuracy: 0.0251)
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
