@testable import AmpX
import AVFoundation
import XCTest

/// Finding a place in a track by its sound (follow rekordbox spec § How it works, 4).
final class SoundTrackTests: XCTestCase {
    private static let song = SoundTestSong(seed: 1)
    private static let track = SoundTrack(id: UUID(), samples: song.play(seconds: song.seconds))
    private static let rates = Array(stride(from: 0.92, to: 1.0801, by: 0.005))

    private func shape(_ sound: [Float]) -> SoundFeatures {
        SoundFeatures.power(sound).shape()
    }

    /// The track's time at the last frame of 4 s from `start`.
    private func end(_ start: Double, rate: Double = 1) -> Double {
        start + 4 * rate
    }

    func testFindsThePlaceAtEverySpeed() throws {
        for rate in [0.92, 0.97, 1, 1.03, 1.08] {
            let match = try XCTUnwrap(
                Self.track.search(self.shape(Self.song.play(from: 60, seconds: 4, rate: rate)), rates: Self.rates)
            )
            XCTAssertGreaterThan(match.score, 0.8, "\(rate)")
            XCTAssertGreaterThan(match.margin, 0.04, "\(rate)")
            XCTAssertEqual(match.time, self.end(60, rate: rate), accuracy: 0.05, "\(rate)")
            XCTAssertEqual(match.rate, rate, accuracy: 0.0051)
        }
    }

    func testFindsThePlaceWithoutKeyLock() throws {
        let sound = self.shape(Self.song.play(from: 60, seconds: 4, rate: 1.04, keyLock: false))
        let match = try XCTUnwrap(Self.track.search(sound, rates: Self.rates))
        XCTAssertEqual(match.time, self.end(60, rate: 1.04), accuracy: 0.05)
    }

    func testVolumeDoesNotMatter() throws {
        let scores = try [1, 0.01].map { (gain: Float) in
            try XCTUnwrap(Self.track.search(self.shape(Self.song.play(from: 60, seconds: 4, gain: gain)), rates: [1])).score
        }
        XCTAssertEqual(scores[0], scores[1], accuracy: 0.05)
    }

    func testAnotherSongScoresLow() throws {
        let other = SoundTestSong(seed: 2).play(from: 60, seconds: 4)
        XCTAssertLessThan(try XCTUnwrap(Self.track.search(self.shape(other), rates: Self.rates)).score, 0.5)
    }

    func testARepeatedSongHasNoMargin() throws {
        let song = SoundTestSong(seed: 3, seconds: 100, repeats: 8)
        let track = SoundTrack(id: UUID(), samples: song.play(seconds: 100))
        let match = try XCTUnwrap(track.search(self.shape(song.play(from: 30, seconds: 4)), rates: [1]))
        XCTAssertGreaterThan(match.score, 0.8)
        XCTAssertLessThan(match.margin, 0.04)
    }

    func testRefineFindsTheFraction() {
        for (off, rate) in [(0.03, 1.0), (-0.027, 1.02), (0.004, 0.97)] {
            let sound = self.shape(Self.song.play(from: 60, seconds: 4, rate: rate))
            let match = Self.track.refine(sound, near: self.end(60, rate: rate) + off, rate: rate + 0.001)
            XCTAssertEqual(match.time, self.end(60, rate: rate), accuracy: 0.004)
            XCTAssertGreaterThan(match.score, 0.9)
        }
    }

    func testASoundLongerThanTheTrackHasNoMatch() {
        let track = SoundTrack(id: UUID(), samples: Self.song.play(seconds: 2))
        XCTAssertNil(track.search(self.shape(Self.song.play(seconds: 4)), rates: [1]))
    }

    func testReadsAFileAsMono12k() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("song-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        // The song on the left channel only, at 44.1 kHz.
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 441_000))
        buffer.frameLength = 441_000
        for frame in 0 ..< 441_000 {
            let value = sin(2 * Double.pi * 1000 * Double(frame) / 44100)
            buffer.floatChannelData?[0][frame] = frame < 220_500 ? 0 : Float(value)
            buffer.floatChannelData?[1][frame] = 0
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        let samples = try await SoundTrack.samples(of: url)
        XCTAssertEqual(Double(samples.count), 120_000, accuracy: 200)
        let start = try XCTUnwrap(samples.firstIndex { abs($0) > 0.1 })
        XCTAssertEqual(Double(start), 60000, accuracy: 24, "the resampler must not move the sound")
        XCTAssertEqual(samples[70000 ..< 110_000].max() ?? 0, 0.5, accuracy: 0.02, "the mean of both channels")
    }
}
