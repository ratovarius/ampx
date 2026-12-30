@testable import AmpX
import XCTest

/// While the place in the track is only guessed, the beat goes on and the look holds (follow rekordbox spec § Behaviour).
final class LightsHoldTests: LightsTimelineTestCase {
    private func moment(_ deck: Deck, _ host: Double, holds: Bool) -> LightsMoment {
        var moment = self.playing(deck, at: host, host: host)
        moment.holds = holds
        return moment
    }

    func testAHoldKeepsTheClockAndTheLook() {
        let deck = self.phrased([(1, .up), (33, .chorus)])
        _ = self.run(4 ..< 10) { self.moment(deck, $0, holds: false) }
        let messages = self.run(10 ..< 20) { self.moment(deck, $0, holds: true) }
        XCTAssertEqual(Set(messages.map(\.kind)), [.clock], "the drop at 16 s doesn't show")
        XCTAssertEqual(messages.count, 480, accuracy: 1)
        XCTAssertTrue(self.intervals(messages).allSatisfy { abs($0 - self.clock) < 1e-6 })
    }

    func testAHoldReleasesTheStrobes() {
        // The build's last 8 beats are from 12 s, the fill from 8 s.
        for (deck, note) in [
            (self.phrased([(1, .up), (33, .chorus)]), UInt8(69)),
            (self.phrased([(1, .verse), (33, .chorus)], fills: [0: 17]), 70),
        ] {
            self.timeline = LightsTimeline()
            let before = self.run(4 ..< 13) { self.moment(deck, $0, holds: false) }
            XCTAssertEqual(before.last { $0.kind == .noteOn(note) || $0.kind == .noteOff(note) }?.kind, .noteOn(note))
            let messages = self.run(13 ..< 18) { self.moment(deck, $0, holds: true) }
            XCTAssertEqual(self.hosts(.noteOff(note), messages).first ?? 0, 13, accuracy: 0.03)

            self.timeline = LightsTimeline()
            _ = self.run(4 ..< 7) { self.moment(deck, $0, holds: false) }
            let held = self.run(7 ..< 18) { self.moment(deck, $0, holds: true) }
            XCTAssertEqual(Set(held.map(\.kind)), [.clock], "\(note) must not come on")
        }
    }

    func testAfterAHoldTheSceneIsRight() {
        let deck = self.phrased([(1, .up), (33, .chorus)])
        _ = self.run(4 ..< 10) { self.moment(deck, $0, holds: false) }
        _ = self.run(10 ..< 20) { self.moment(deck, $0, holds: true) }
        let messages = self.run(20 ..< 22) { self.moment(deck, $0, holds: false) }
        XCTAssertEqual(self.hosts(.noteOn(64), messages).first ?? 0, 20, accuracy: 0.03)
        XCTAssertEqual(self.hosts(.noteOff(63), messages).count, 1)
        XCTAssertTrue(self.hosts(.stop, messages).isEmpty)
    }

    /// Whoever reports the place may hang: the lights must not go on by themselves for ever.
    func testAMomentThatIsTooOldIsAPause() {
        let deck = self.phrased([(1, .up), (33, .chorus)])
        var moment = self.playing(deck, at: 4, host: 4)
        moment.goodUntil = 7
        let last = moment
        let messages = self.run(4 ..< 10) { _ in last }
        XCTAssertEqual(self.hosts(.stop, messages).first ?? 0, 7, accuracy: 0.03)
        XCTAssertEqual(self.hosts(.noteOn(73), messages).count, 1)
        XCTAssertTrue(self.timeline.isIdle)

        let again = self.run(10 ..< 12) { self.moment(deck, $0, holds: false) }
        XCTAssertEqual(self.hosts(.noteOff(73), again).first ?? 0, 10, accuracy: 0.03)
        XCTAssertEqual(self.hosts(.start, again).count, 1)
    }
}
