@testable import AmpX
import XCTest

/// What the timeline's tests share. Times are host seconds; unless noted a track plays at 120 BPM with beat 1 at 0 s.
class LightsTimelineTestCase: XCTestCase {
    typealias Deck = AutomixStatus.Deck

    /// 1/24 beat at 120 BPM.
    let clock = 1.0 / 48
    var timeline = LightsTimeline()

    override func setUp() {
        super.setUp()
        self.timeline = LightsTimeline()
    }

    func deck(
        _ segments: [(start: Double, bpm: Double)], beat: Int = 1, phrases: RekordboxPhraseAnalysis? = nil
    ) -> Deck {
        let beats = segments.map { RekordboxBeat(start: $0.start, bpm: $0.bpm, meter: "4/4", beat: beat) }
        return Deck(
            trackID: UUID(), url: nil, title: "", bpm: segments.first?.bpm, camelot: nil,
            grid: MixGrid(segments: beats, duration: 400), duration: 400, phrases: phrases
        )
    }

    func playing(_ deck: Deck, at fileTime: Double, rate: Double = 1, host: Double) -> LightsMoment {
        var status = AutomixStatus()
        status.phase = .planned
        status.now = deck
        return LightsMoment(transport: .playing, clock: MixClock(status: status, fileTime: fileTime, rate: rate), host: host)
    }

    func still(_ transport: LightsMoment.Transport, host: Double) -> LightsMoment {
        LightsMoment(transport: transport, clock: nil, host: host)
    }

    /// Advances every 5 ms, as the pump does, and checks what holds for every run: nothing goes out further ahead
    /// than the look-ahead, and times never go back.
    func run(_ range: Range<Double>, _ moment: (Double) -> LightsMoment, line: UInt = #line) -> [LightsMessage] {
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

    func hosts(_ kind: LightsMessage.Kind, _ messages: [LightsMessage]) -> [Double] {
        messages.filter { $0.kind == kind }.map(\.host)
    }

    func intervals(_ messages: [LightsMessage]) -> [Double] {
        let clocks = self.hosts(.clock, messages)
        return zip(clocks, clocks.dropFirst()).map { $1 - $0 }
    }

    /// Start, Stop and clocks only.
    func transport(_ messages: [LightsMessage]) -> [LightsMessage] {
        messages.filter { [.clock, .start, .stop].contains($0.kind) }
    }

    /// Two tracks in a mix: A starts mixing out at 8 s and hands over at 16 s; A plays at file time = host time.
    struct Mix {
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

        /// Next pressed at `next`, before the switch: Automix first calls the mix over with A still live, then B is live,
        /// and only once the track after it is known is B on top.
        func moment(_ host: Double, next: Double) -> LightsMoment {
            guard host >= next else { return self.moment(host, switched: false) }
            var status = AutomixStatus()
            status.phase = .planned
            (status.now, status.next, status.plan) = (self.a, self.b, self.plan)
            status.hasSwitched = host >= next + 0.02
            if host >= next + 0.2 {
                status = AutomixStatus()
                status.phase = .planned
                status.now = self.b
            }
            let isB = host >= next + 0.02
            return LightsMoment(
                transport: .playing,
                clock: MixClock(status: status, fileTime: isB ? self.timeB(host) : host, rate: isB ? self.rate : 1), host: host
            )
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

    /// 120 BPM with these phrases; rekordbox counts beats from 1. `fills` gives the beat a phrase's fill starts at, by
    /// the phrase's index.
    func phrased(
        _ phrases: [(beat: Int, kind: RekordboxPhraseKind)], fills: [Int: Int] = [:], endBeat: Int = 800, genre: String? = nil
    ) -> Deck {
        var deck = self.deck([(0, 120)], phrases: RekordboxPhraseAnalysis(
            mood: 1, endBeat: endBeat,
            phrases: phrases.enumerated().map { RekordboxPhrase(beat: $1.beat, kind: $1.kind, fillBeat: fills[$0]) }
        ))
        deck.genre = genre
        return deck
    }

    func bare() -> Deck {
        Deck(trackID: UUID(), url: nil, title: "", bpm: nil, camelot: nil, grid: nil, duration: 400)
    }

    /// The notes held after each group of messages with the same host time.
    func held(_ messages: [LightsMessage]) -> [(host: Double, notes: Set<UInt8>)] {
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

    let looks: Set<UInt8> = [61, 62, 63, 64, 65, 68]
}
