@testable import AmpX
import XCTest

/// Lights spec § Behaviour: the beat clock.
final class LightsTimelineTests: LightsTimelineTestCase {
    func testTwentyFourClocksPerBeat() {
        let deck = self.deck([(0, 120)])
        let messages = self.transport(self.run(0.1 ..< 10.1) { self.playing(deck, at: $0, host: $0) })
        XCTAssertEqual(messages.first?.kind, .start)
        XCTAssertEqual(messages.first?.host ?? 0, 1.999, accuracy: 1e-6)
        XCTAssertEqual(self.hosts(.start, messages).count, 1)
        XCTAssertEqual(self.hosts(.clock, messages).first ?? 0, 2, accuracy: 1e-6)
        XCTAssertEqual(Double(self.intervals(messages).count), 389, accuracy: 2)
        for interval in self.intervals(messages) {
            XCTAssertEqual(interval, self.clock, accuracy: 1e-6)
        }
    }

    func testFollowsATempoChangeInTheGrid() {
        let deck = self.deck([(0, 120), (8, 130)])
        let messages = self.run(0.1 ..< 14) { self.playing(deck, at: $0, host: $0) }
        XCTAssertEqual(self.hosts(.start, messages).count, 1)
        let clocks = self.hosts(.clock, messages)
        XCTAssertEqual(clocks.filter { $0 < 8 - 1e-6 }.count, 6 * 48)
        for (host, interval) in zip(clocks, self.intervals(messages)) {
            XCTAssertEqual(interval, host < 8 - 1e-6 ? self.clock : 60 / 130 / 24, accuracy: 1e-6, "at \(host)")
        }
    }

    func testFollowsEasing() {
        let deck = self.deck([(0, 120)])
        // The rate changes at file times 4 and 6.
        let first = 4 / 1.04, second = first + 2 / 1.02
        func file(_ host: Double) -> (time: Double, rate: Double) {
            if host < first { return (host * 1.04, 1.04) }
            return host < second ? (4 + (host - first) * 1.02, 1.02) : (6 + host - second, 1)
        }
        let messages = self.run(0.1 ..< 10) { self.playing(deck, at: file($0).time, rate: file($0).rate, host: $0) }
        XCTAssertTrue(self.hosts(.stop, messages).isEmpty)
        for (index, host) in self.hosts(.clock, messages).enumerated() {
            XCTAssertEqual(file(host).time, 2 + Double(index) * self.clock, accuracy: 0.001)
        }
    }

    func testJitterKeepsEveryClock() {
        let deck = self.deck([(0, 120)])
        var early = false
        let messages = self.run(0.1 ..< 62) {
            early.toggle()
            return self.playing(deck, at: $0 + (early ? 0.01 : -0.01), host: $0)
        }
        XCTAssertTrue(self.hosts(.stop, messages).isEmpty)
        let clocks = self.hosts(.clock, messages)
        XCTAssertEqual(Double(clocks.filter { $0 < 61 }.count), 59 * 48, accuracy: 1)
    }

    // MARK: - Mixes

    func testBeatmatchedSwitchHasNoGap() {
        let mix = Mix(
            a: self.deck([(0, 120)]), b: self.deck([(0.3, 124)]), rate: 120.0 / 124,
            kind: .beatmatched(rate: 120.0 / 124, transition: .bassSwap), bStart: 0.3
        )
        let messages = self.run(0.1 ..< 30) {
            mix.moment($0, switched: $0 >= 16.03, readingOff: $0 >= 16.03 && $0 < 16.13 ? 0.012 : 0)
        }
        XCTAssertTrue(self.hosts(.stop, messages).isEmpty)
        XCTAssertEqual(self.hosts(.start, messages).count, 1)
        XCTAssertLessThan(self.intervals(messages).max() ?? 1, 2 * self.clock)
        for (index, host) in self.hosts(.clock, messages).enumerated() where index.isMultiple(of: 96) && host > 16.2 {
            XCTAssertEqual(mix.b.grid?.bar(at: mix.timeB(host)).remainder(dividingBy: 1) ?? 1, 0, accuracy: 0.001, "at \(host)")
        }
    }

    /// The mix can end before anyone sees that it switched: B is then simply the playing track.
    func testBeatmatchedSwitchSeenOnlyOnceTheMixIsOver() {
        let mix = Mix(
            a: self.deck([(0, 120)]), b: self.deck([(0, 120)]), rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        let messages = self.run(0.1 ..< 20) {
            $0 < 12 ? mix.moment($0, switched: false) : self.playing(mix.b, at: mix.timeB($0), host: $0)
        }
        XCTAssertTrue(self.hosts(.stop, messages).isEmpty)
        XCTAssertEqual(self.hosts(.start, messages).count, 1)
    }

    /// The mix's end puts B on top, which is no change of track.
    func testMixEndKeepsRunning() {
        let mix = Mix(
            a: self.deck([(0, 120)]), b: self.deck([(0, 120)]), rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        let messages = self.run(0.1 ..< 30) {
            $0 < 24 ? mix.moment($0, switched: $0 >= 16) : self.playing(mix.b, at: mix.timeB($0), host: $0)
        }
        XCTAssertTrue(self.hosts(.stop, messages).isEmpty)
        for interval in self.intervals(messages) {
            XCTAssertEqual(interval, self.clock, accuracy: 1e-6)
        }
    }

    func testHalfTempoSwitch() {
        let mix = Mix(
            a: self.deck([(0, 120)]), b: self.deck([(0, 60)]), rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        let messages = self.run(0.1 ..< 30) { mix.moment($0, switched: $0 >= 16) }
        XCTAssertTrue(self.hosts(.stop, messages).isEmpty)
        XCTAssertLessThanOrEqual(self.intervals(messages).max() ?? 1, 2 * self.clock + 1e-6)
        for (host, interval) in zip(self.hosts(.clock, messages), self.intervals(messages)) where host > 16.05 {
            XCTAssertEqual(interval, 2 * self.clock, accuracy: 1e-6, "at \(host)")
        }
    }

    /// Next, pressed one beat into a bar of A: B is half a beat into its own bar's third beat.
    func testStartsAgainWhenTheBarShifts() {
        let mix = Mix(
            a: self.deck([(0, 120)]), b: self.deck([(0, 60)]), rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        let messages = self.run(0.1 ..< 40) { mix.moment($0, next: 14.48) }
        XCTAssertTrue(self.hosts(.stop, messages).isEmpty)
        let starts = self.hosts(.start, messages)
        XCTAssertEqual(starts.count, 2)
        // B's bars start at 8 s and every 4 s after.
        XCTAssertEqual(starts.last ?? 0, 15.999, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(self.intervals(messages).max() ?? 1, 2 * self.clock + 1e-6)
    }

    func testNextDuringAMixKeepsTheBeat() {
        let mix = Mix(
            a: self.deck([(0, 120)]), b: self.deck([(0, 120)]), rate: 1, kind: .beatmatched(rate: 1, transition: .bassSwap)
        )
        // On and off a bar line, seen switched or only once B is on top.
        for (next, seen) in [(12.0, true), (12.05, true), (13.3, true), (12.05, false)] {
            self.timeline = LightsTimeline()
            let messages = self.run(0.1 ..< 20) { host in
                seen || host < next + 0.02 ? mix.moment(host, next: next) : self.playing(mix.b, at: mix.timeB(host), host: host)
            }
            XCTAssertTrue(self.hosts(.stop, messages).isEmpty, "Next at \(next)")
            XCTAssertEqual(self.hosts(.start, messages).count, 1, "Next at \(next)")
            XCTAssertLessThan(self.intervals(messages).max() ?? 1, 2 * self.clock, "Next at \(next)")
            XCTAssertEqual(self.hosts(.noteOn(67), messages).count, 1, "Next at \(next)")
        }
    }

    func testPlainCrossfadeRestartsOnABarLine() throws {
        let mix = Mix(a: self.deck([(0, 120)]), b: self.deck([(0.4, 100)]), rate: 1, kind: .crossfade)
        let messages = self.run(0.1 ..< 25) { mix.moment($0, switched: $0 >= 16) }
        XCTAssertEqual(self.hosts(.stop, messages).count, 1)
        XCTAssertEqual(self.hosts(.stop, messages).first ?? 0, 16, accuracy: 0.0201)
        // B's bars: 8.4 s and every 2.4 s after.
        let start = try XCTUnwrap(self.hosts(.start, messages).last)
        XCTAssertEqual(start, 17.999, accuracy: 1e-6)
    }

    // MARK: - Interruptions

    func testSeekPauseAndResume() {
        let deck = self.deck([(0, 120)])
        let messages = self.run(0.1 ..< 20) { host in
            switch host {
            case ..<5: self.playing(deck, at: host, host: host)
            case ..<9: self.playing(deck, at: host + 55.3, host: host)
            case ..<13: self.playing(deck, at: host - 3.1, host: host)
            case ..<15: self.still(.paused, host: host)
            default: self.playing(deck, at: host - 5.1, host: host)
            }
        }
        let offsets: [(from: Double, offset: Double)] = [(0, 0), (5, 55.3), (9, -3.1), (15, -5.1)]
        XCTAssertEqual(self.hosts(.stop, messages).count, 3)
        XCTAssertEqual(self.hosts(.start, messages).count, 4)
        let transport = self.transport(messages)
        for (index, message) in transport.enumerated() where message.kind == .stop {
            XCTAssertEqual(transport[index + 1].kind, .start)
        }
        for (index, message) in transport.enumerated() where message.kind == .start {
            let clock = transport[index + 1]
            XCTAssertEqual(clock.kind, .clock)
            XCTAssertEqual(clock.host - message.host, 0.001, accuracy: 1e-6)
            let offset = offsets.last { $0.from <= clock.host }?.offset ?? 0
            XCTAssertEqual(((clock.host + offset) / 2).remainder(dividingBy: 1), 0, accuracy: 1e-6, "bar line at \(clock.host)")
        }
    }

    /// Lightkey stops the dots and the pattern while 73 and 74 are held.
    func testAPauseHoldsStillUntilItPlaysOn() {
        for (sections, notes) in [
            ([(1, .up)], [UInt8(73)]),
            ([(1, .chorus), (5, .up), (9, .chorus)], [73, 74]),
        ] as [([(Int, RekordboxPhraseKind)], [UInt8])] {
            self.timeline = LightsTimeline()
            let deck = self.phrased(sections)
            let playing = self.run(4 ..< 10) { self.playing(deck, at: $0, host: $0) }
            let paused = self.run(10 ..< 12) { self.still(.paused, host: $0) }
            let resumed = self.run(12 ..< 13) { self.playing(deck, at: $0 - 2, host: $0) }
            for note in [UInt8(73), 74] {
                let isHeld = notes.contains(note)
                XCTAssertTrue(self.hosts(.noteOn(note), playing).isEmpty)
                XCTAssertEqual(self.hosts(.noteOn(note), paused).count, isHeld ? 1 : 0, "\(note)")
                XCTAssertTrue(self.hosts(.noteOff(note), paused).isEmpty)
                XCTAssertEqual(self.hosts(.noteOff(note), resumed).count, isHeld ? 1 : 0, "\(note)")
            }
            XCTAssertEqual(self.hosts(.noteOn(73), paused).first ?? 0, 10, accuracy: 0.03)
            XCTAssertEqual(self.hosts(.noteOff(73), resumed).first ?? 0, 12, accuracy: 0.03)
        }
    }

    /// Lightkey's steps go on from where Stop froze them, so after a pause or a seek the look starts over on the beat.
    func testTheLookStartsOverOnTheFirstBeatAfterAStart() throws {
        let deck = self.phrased([(1, .chorus)])
        let afters: [(Double) -> LightsMoment] = [
            { $0 < 12 ? self.still(.paused, host: $0) : self.playing(deck, at: $0 - 2, host: $0) },
            { self.playing(deck, at: $0 + 20.7, host: $0) },
        ]
        for after in afters {
            self.timeline = LightsTimeline()
            _ = self.run(4 ..< 10.3) { self.playing(deck, at: $0, host: $0) }
            let messages = self.run(10.3 ..< 18, after)
            let start = try XCTUnwrap(messages.firstIndex { $0.kind == .start })
            XCTAssertEqual(messages[(start + 1)...].prefix(3).map(\.kind), [.clock, .noteOff(64), .noteOn(64)])
            XCTAssertEqual(Set(messages[(start + 1)...].prefix(3).map(\.host)).count, 1)
            XCTAssertEqual(self.hosts(.noteOn(64), messages).count, 1)
        }
    }

    /// Its note came while the beat stood still, so its steps don't start on the beat either.
    func testADropFoundBeforeTheBeatStartsOverWithIt() throws {
        let deck = self.phrased([(1, .verse), (17, .chorus)])
        _ = self.run(1 ..< 5) { self.playing(deck, at: $0, host: $0) }
        _ = self.run(5 ..< 6) { self.still(.paused, host: $0) }
        let messages = self.run(6 ..< 9) { self.playing(deck, at: $0 + 4.3, host: $0) }
        XCTAssertEqual(self.hosts(.noteOn(64), messages).first ?? 0, 6, accuracy: 0.03)
        let start = try XCTUnwrap(messages.firstIndex { $0.kind == .start })
        XCTAssertEqual(messages[(start + 1)...].prefix(3).map(\.kind), [.clock, .noteOff(64), .noteOn(64)])
        XCTAssertEqual(self.hosts(.noteOn(64), messages).count, 2)
    }

    func testAPauseWithoutALookHoldsNothing() {
        XCTAssertEqual(self.run(0 ..< 2) { self.still(.paused, host: $0) }, [])
    }

    func testReleaseEndsThePauseNotes() {
        let deck = self.phrased([(1, .up)])
        _ = self.run(4 ..< 10) { self.playing(deck, at: $0, host: $0) }
        _ = self.run(10 ..< 11) { self.still(.paused, host: $0) }
        XCTAssertEqual(self.hosts(.noteOff(73), self.timeline.release(at: 11)).count, 1)
    }

    func testNoGridSendsNoClock() {
        let deck = self.deck([(0, 120)])
        var bare = self.deck([(0, 120)])
        bare = Deck(trackID: bare.trackID, url: nil, title: "", bpm: nil, camelot: nil, grid: nil, duration: 400)
        XCTAssertTrue(self.transport(self.run(0.1 ..< 5) { self.playing(bare, at: $0, host: $0) }).isEmpty)
        let messages = self.transport(self.run(5 ..< 15) { self.playing($0 < 10 ? deck : bare, at: $0, host: $0) })
        XCTAssertEqual(self.hosts(.stop, messages).count, 1)
        XCTAssertEqual(messages.last?.kind, .stop)
        XCTAssertEqual(messages.last?.host ?? 0, 10, accuracy: 0.0201)
    }

    func testSleepSendsNoBurst() {
        let deck = self.deck([(0, 120)])
        _ = self.run(0.1 ..< 10) { self.playing(deck, at: $0, host: $0) }
        let messages = self.transport(self.run(40.3 ..< 42.1) { self.playing(deck, at: $0, host: $0) })
        XCTAssertEqual(messages.first, LightsMessage(kind: .stop, host: 40.3))
        XCTAssertEqual(messages.dropFirst().first?.kind, .start)
        XCTAssertEqual(messages.dropFirst().first?.host ?? 0, 41.999, accuracy: 1e-6)
    }

    func testReleaseStops() {
        let deck = self.deck([(0, 120)])
        _ = self.run(0.1 ..< 5) { self.playing(deck, at: $0, host: $0) }
        XCTAssertFalse(self.timeline.isIdle)
        XCTAssertEqual(self.transport(self.timeline.release(at: 5.1)), [LightsMessage(kind: .stop, host: 5.1)])
        XCTAssertTrue(self.timeline.isIdle)
    }
}
