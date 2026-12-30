import Accelerate
@testable import AmpX
import XCTest

/// Which track plays, where and how fast (follow rekordbox spec § Behaviour).
final class TrackFollowerTests: XCTestCase {
    private typealias State = TrackFollower.State
    private typealias Reading = (host: Double, state: State)

    private static let songA = SoundTestSong(seed: 11, bpm: 140, seconds: 150)
    private static let songB = SoundTestSong(seed: 12, bpm: 143, seconds: 150)
    private static let trackA = SoundTrack(id: UUID(), samples: songA.play(seconds: songA.seconds))
    private static let trackB = SoundTrack(id: UUID(), samples: songB.play(seconds: songB.seconds))

    /// Every 250 ms, as the app does. `sound` starts at host time 100.
    private func run(_ sound: [Float], tracks: [SoundTrack] = [trackA, trackB]) -> [Reading] {
        var follower = TrackFollower()
        follower.setTracks(tracks)
        return stride(from: 0.25, through: Double(sound.count) / SoundTestSong.sampleRate, by: 0.25).map { time in
            let end = Int(time * SoundTestSong.sampleRate)
            let heard = Array(sound[max(0, end - Int(TrackFollower.window * SoundTestSong.sampleRate)) ..< end])
            return (time, follower.update(sound: heard, host: 100 + time))
        }
    }

    private func silence(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * SoundTestSong.sampleRate))
    }

    private func following(_ reading: Reading) -> TrackFollower.Place? {
        guard case let .following(place) = reading.state else { return nil }
        return place
    }

    private func firstFollowed(_ readings: [Reading], after host: Double = 0) -> Double {
        readings.first { $0.host > host && self.following($0) != nil }?.host ?? .infinity
    }

    /// Fades between silence and full over the whole range.
    private func faded(_ sound: [Float], from start: Float, to end: Float) -> [Float] {
        vDSP.multiply(sound, vDSP.ramp(in: start ... max(start, end), count: sound.count))
    }

    func testFollowsWithinFourSeconds() {
        let readings = self.run(Self.songA.play(from: 30, seconds: 4, rate: 1.02))
        XCTAssertLessThanOrEqual(self.firstFollowed(readings), 4)
        XCTAssertEqual(readings.last.flatMap(self.following)?.trackID, Self.trackA.id)
    }

    func testFollowsAccuratelyForAMinute() {
        let readings = self.run(Self.songA.play(from: 30, seconds: 60, rate: 1.02))
        let start = self.firstFollowed(readings)
        XCTAssertLessThanOrEqual(start, 4)
        for reading in readings where reading.host >= start {
            guard let place = self.following(reading) else { return XCTFail("lost at \(reading.host)") }
            XCTAssertEqual(place.trackID, Self.trackA.id)
            XCTAssertEqual(place.time, 30 + reading.host * 1.02, accuracy: 0.02, "at \(reading.host)")
        }
    }

    func testFollowsASlowPitchChange() {
        // The rate goes up by 0.001 every second, from 1 to 1.03.
        var sound: [Float] = [], times = [20.0]
        for second in 0 ..< 40 {
            let rate = 1 + 0.001 * Double(min(max(second - 5, 0), 30))
            sound += Self.songA.play(from: times[second], seconds: 1, rate: rate)
            times.append(times[second] + rate)
        }
        let readings = self.run(sound)
        let start = self.firstFollowed(readings)
        XCTAssertTrue(start.isFinite)
        for reading in readings where reading.host >= start {
            let second = min(Int(reading.host), 39)
            let expected = times[second] + (reading.host - Double(second)) * (times[second + 1] - times[second])
            guard let place = self.following(reading) else { return XCTFail("lost at \(reading.host)") }
            XCTAssertEqual(place.time, expected, accuracy: 0.05, "at \(reading.host)")
        }
    }

    func testSilenceIsPauseAndResumeContinues() {
        let readings = self.run(
            Self.songA.play(from: 30, seconds: 10) + self.silence(5) + Self.songA.play(from: 40, seconds: 8)
        )
        for reading in readings where reading.host >= 10.5 && reading.host <= 15 {
            guard case let .paused(place?) = reading.state else { return XCTFail("\(reading)") }
            XCTAssertEqual(place.time, 40, accuracy: 0.3)
        }
        guard case let .searching(place?) = readings[61].state else { return XCTFail("\(readings[61])") }
        XCTAssertEqual(place.trackID, Self.trackA.id)
        XCTAssertLessThanOrEqual(self.firstFollowed(readings, after: 15), 17.5)
        XCTAssertEqual(self.following(readings[readings.count - 1])?.time ?? 0, 48, accuracy: 0.02)
    }

    /// Wherever the updates fall, the silence before the sound isn't compared. A song over a hiss, as real music has no
    /// gaps, with equal parts, so only the pause says which one.
    func testAResumeIsFoundInTwoSeconds() {
        let song = vDSP.add(
            SoundTestSong(seed: 13, seconds: 109, repeats: 8).play(seconds: 109),
            vDSP.multiply(0.5, SoundTestSong.noise(seconds: 109, seed: 14))
        )
        let track = SoundTrack(id: UUID(), samples: song)
        let part = { (start: Double, end: Double) in
            Array(song[Int(start * SoundTestSong.sampleRate) ..< Int(end * SoundTestSong.sampleRate)])
        }
        for late in stride(from: 0.0, to: 0.25, by: 0.05) {
            let start = 13 + late
            let readings = self.run(part(30, 40) + self.silence(3 + late) + part(40, 45), tracks: [track])
            let found = readings.first { $0.host > start && self.following($0) != nil }
            XCTAssertLessThanOrEqual((found?.host ?? .infinity) - start, 2, "sound from \(start)")
            XCTAssertEqual(found.flatMap(self.following)?.time ?? 0, 40 + (found?.host ?? 0) - start, accuracy: 0.05)
        }
    }

    func testAResumeTooShortToFindMovesThePause() {
        let readings = self.run(
            Self.songA.play(from: 30, seconds: 10) + self.silence(2) + Self.songA.play(from: 40, seconds: 1.25)
                + self.silence(2) + Self.songA.play(from: 41.25, seconds: 5)
        )
        guard case let .paused(place?) = readings[59].state else { return XCTFail("\(readings[59])") }
        XCTAssertEqual(place.time, 41.25, accuracy: 0.3)
        XCTAssertLessThanOrEqual(self.firstFollowed(readings, after: 15.25), 17.25)
        XCTAssertEqual(self.following(readings[readings.count - 1])?.time ?? 0, 46.25, accuracy: 0.02)
    }

    /// The same 13.7 s eight times: only the pause says which one.
    func testAShortGapKeepsThePlace() {
        let song = SoundTestSong(seed: 13, seconds: 109, repeats: 8)
        let track = SoundTrack(id: UUID(), samples: song.play(seconds: 109))
        var follower = TrackFollower()
        follower.setTracks([track])
        let sound = song.play(from: 30, seconds: 20) + self.silence(1) + song.play(from: 51, seconds: 10)
        var before: Double?, after: Double?
        for step in 1 ... 124 {
            let time = Double(step) / 4, end = Int(time * SoundTestSong.sampleRate)
            let state = follower.update(sound: Array(sound[max(0, end - 96000) ..< end]), host: time)
            guard case let .following(place) = state else { continue }
            if time <= 20 {
                before = place.time - time
            } else if after == nil {
                after = place.time - time
            }
        }
        // The gap is part of the track, so its time went on.
        XCTAssertEqual(try XCTUnwrap(after), try XCTUnwrap(before), accuracy: 0.05)
    }

    func testHoldsThroughASecondTrackAndSwitches() {
        let alone = Self.songA.play(from: 20, seconds: 15)
        let mixed = vDSP.add(
            Self.songA.play(from: 35, seconds: 8), self.faded(Self.songB.play(from: 0, seconds: 8), from: 0, to: 1)
        )
        let readings = self.run(alone + mixed + Self.songB.play(from: 8, seconds: 20))
        let start = self.firstFollowed(readings)
        var live: [UUID] = []
        for reading in readings where reading.host >= start {
            if case .searching = reading.state {
                XCTFail("searching at \(reading.host)")
            }
            if let place = self.following(reading), live.last != place.trackID {
                live.append(place.trackID)
            }
        }
        XCTAssertEqual(live, [Self.trackA.id, Self.trackB.id])
        for reading in readings where reading.host >= 29 {
            guard let place = self.following(reading) else { return XCTFail("lost at \(reading.host)") }
            XCTAssertEqual(place.trackID, Self.trackB.id)
            XCTAssertEqual(place.time, reading.host - 15, accuracy: 0.03, "at \(reading.host)")
        }
    }

    func testNeverMovesOnAWeakMatch() {
        let unknown = SoundTestSong(seed: 14, bpm: 137).play(seconds: 10)
        let readings = self.run(
            Self.songA.play(from: 20, seconds: 15) + vDSP.add(Self.songA.play(from: 35, seconds: 10), unknown)
                + Self.songA.play(from: 45, seconds: 5)
        )
        let start = self.firstFollowed(readings)
        XCTAssertTrue(start.isFinite)
        for reading in readings where reading.host >= start {
            switch reading.state {
            case let .following(place), let .holding(place):
                XCTAssertEqual(place.trackID, Self.trackA.id)
                XCTAssertEqual(place.time, 20 + reading.host, accuracy: 0.08, "at \(reading.host)")
            default: XCTFail("\(reading)")
            }
        }
    }

    func testHoldEndsAfterTwentySeconds() {
        let readings = self.run(
            Self.songA.play(from: 20, seconds: 12, rate: 1.01) + SoundTestSong(seed: 14, bpm: 137).play(seconds: 30)
        )
        let holds = readings.filter {
            if case .holding = $0.state { return true }
            return false
        }
        XCTAssertGreaterThan(holds.count, 70)
        for case let (host, .holding(place)) in holds {
            XCTAssertEqual(place.time, 20 + host * 1.01, accuracy: 0.15, "at \(host)")
        }
        guard let first = holds.first, let last = holds.last else { return }
        XCTAssertEqual(last.host - first.host, TrackFollower.holdLimit, accuracy: 0.3)
        XCTAssertEqual(readings.last?.state, .searching(from: nil))
    }

    func testUnknownSoundIsNeverFollowed() {
        let readings = self.run(SoundTestSong.noise(seconds: 15, seed: 1) + SoundTestSong(seed: 15).play(seconds: 15))
        XCTAssertTrue(readings.allSatisfy { $0.state == .searching(from: nil) }, "\(readings.map(\.state))")
    }

    func testTracksThatStayKeepTheirPlace() {
        var follower = TrackFollower()
        follower.setTracks([Self.trackA])
        let sound = Self.songA.play(from: 30, seconds: 12)
        for step in 1 ... 40 {
            let end = step * 3000
            let state = follower.update(sound: Array(sound[max(0, end - 96000) ..< end]), host: Double(step) / 4)
            if step == 32 {
                follower.setTracks([Self.trackB, Self.trackA])
            }
            if step >= 32 {
                guard case let .following(place) = state else { return XCTFail("\(state)") }
                XCTAssertEqual(place.time, 30 + Double(step) / 4, accuracy: 0.02)
            }
        }
    }

    func testNoTracksIsOnlySearching() {
        let readings = self.run(Self.songA.play(seconds: 5), tracks: [])
        XCTAssertTrue(readings.allSatisfy { $0.state == .searching(from: nil) })
    }
}
