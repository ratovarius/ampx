@testable import AmpX
import XCTest

/// Lights spec § Behaviour. Times are host seconds; unless noted a track plays at 120 BPM with beat 1 at 0 s.
final class LightsTimelineTests: XCTestCase {
    private typealias Deck = AutomixStatus.Deck

    /// 1/24 beat at 120 BPM.
    private let clock = 1.0 / 48
    private var timeline = LightsTimeline()

    override func setUp() {
        super.setUp()
        self.timeline = LightsTimeline()
    }

    // MARK: - Helpers

    private func deck(
        _ segments: [(start: Double, bpm: Double)], beat: Int = 1, phrases: RekordboxPhraseAnalysis? = nil
    ) -> Deck {
        let beats = segments.map { RekordboxBeat(start: $0.start, bpm: $0.bpm, meter: "4/4", beat: beat) }
        return Deck(
            trackID: UUID(), url: nil, title: "", bpm: segments.first?.bpm, camelot: nil,
            grid: MixGrid(segments: beats, duration: 400), duration: 400, phrases: phrases
        )
    }

    private func playing(_ deck: Deck, at fileTime: Double, rate: Double = 1, host: Double) -> LightsMoment {
        var status = AutomixStatus()
        status.phase = .planned
        status.now = deck
        return LightsMoment(transport: .playing, clock: MixClock(status: status, fileTime: fileTime, rate: rate), host: host)
    }

    private func still(_ transport: LightsMoment.Transport, host: Double) -> LightsMoment {
        LightsMoment(transport: transport, clock: nil, host: host)
    }

    /// Advances every 5 ms, as the pump does, and checks what holds for every run: nothing goes out further ahead
    /// than the look-ahead, and times never go back.
    private func run(_ range: Range<Double>, _ moment: (Double) -> LightsMoment, line: UInt = #line) -> [LightsMessage] {
        var messages: [LightsMessage] = []
        for step in 0 ..< Int(((range.upperBound - range.lowerBound) / 0.005).rounded()) {
            let host = range.lowerBound + Double(step) * 0.005
            let sent = self.timeline.advance(to: host, moment(host))
            XCTAssertTrue(sent.allSatisfy { $0.host <= host + 0.02 + 1e-9 }, "too far ahead at \(host)", line: line)
            messages += sent
        }
        XCTAssertTrue(zip(messages, messages.dropFirst()).allSatisfy { $0.host <= $1.host }, "times go back", line: line)
        return messages
    }

    private func hosts(_ kind: LightsMessage.Kind, _ messages: [LightsMessage]) -> [Double] {
        messages.filter { $0.kind == kind }.map(\.host)
    }

    private func intervals(_ messages: [LightsMessage]) -> [Double] {
        let clocks = self.hosts(.clock, messages)
        return zip(clocks, clocks.dropFirst()).map { $1 - $0 }
    }

    /// Start, Stop and clocks only.
    private func transport(_ messages: [LightsMessage]) -> [LightsMessage] {
        messages.filter { [.clock, .start, .stop].contains($0.kind) }
    }

    /// Two tracks in a mix: A starts mixing out at 8 s and hands over at 16 s; A plays at file time = host time.
    private struct Mix {
        let a: Deck
        let b: Deck
        let rate: Double
        let kind: MixPlan.Kind
        var bStart = 0.0

        var plan: MixPlan {
            MixPlan(
                kind: self.kind, outgoingStart: 8, incomingStart: self.bStart, length: 16, blendBars: 8, switchTime: 16,
                reason: self.kind == .crossfade ? .noGrid(.next) : nil
            )
        }

        func timeB(_ host: Double) -> Double {
            self.bStart + (host - 8) * self.rate
        }

        func moment(_ host: Double, switched: Bool, readingOff: Double = 0) -> LightsMoment {
            var status = AutomixStatus()
            (status.now, status.next, status.plan) = (self.a, self.b, self.plan)
            status.phase = host >= 8 && host < 24 ? .mixing : .planned
            status.hasSwitched = switched
            let clock = switched
                ? MixClock(status: status, fileTime: self.timeB(host) + readingOff, rate: self.rate)
                : MixClock(status: status, fileTime: host + readingOff, rate: 1)
            return LightsMoment(transport: .playing, clock: clock, host: host)
        }
    }

    // MARK: - The beat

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
        let messages = self.run(0.1 ..< 40) { mix.moment($0, switched: $0 >= 14.5) }
        XCTAssertTrue(self.hosts(.stop, messages).isEmpty)
        let starts = self.hosts(.start, messages)
        XCTAssertEqual(starts.count, 2)
        // B's bars start at 8 s and every 4 s after.
        XCTAssertEqual(starts.last ?? 0, 15.999, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(self.intervals(messages).max() ?? 1, 2 * self.clock + 1e-6)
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

    // MARK: - Looks (Lights spec § The MIDI contract)

    /// 120 BPM with these phrases; rekordbox counts beats from 1.
    private func phrased(_ phrases: [(beat: Int, kind: RekordboxPhraseKind)]) -> Deck {
        self.deck([(0, 120)], phrases: RekordboxPhraseAnalysis(
            mood: 1, endBeat: 800, phrases: phrases.map { RekordboxPhrase(beat: $0.beat, kind: $0.kind) }
        ))
    }

    private func bare() -> Deck {
        Deck(trackID: UUID(), url: nil, title: "", bpm: nil, camelot: nil, grid: nil, duration: 400)
    }

    /// The notes held after each group of messages with the same host time.
    private func held(_ messages: [LightsMessage]) -> [(host: Double, notes: Set<UInt8>)] {
        var notes = Set<UInt8>()
        var result: [(host: Double, notes: Set<UInt8>)] = []
        for (index, message) in messages.enumerated() {
            switch message.kind {
            case let .noteOn(note): XCTAssertTrue(notes.insert(note).inserted, "\(note) on twice at \(message.host)")
            case let .noteOff(note): XCTAssertNotNil(notes.remove(note), "\(note) off while off at \(message.host)")
            default: break
            }
            if index + 1 == messages.count || messages[index + 1].host > message.host {
                result.append((message.host, notes))
            }
        }
        return result
    }

    private let looks: Set<UInt8> = [61, 62, 63, 64, 65]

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
