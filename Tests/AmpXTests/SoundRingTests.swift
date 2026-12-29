@testable import AmpX
import AVFoundation
import XCTest

/// rekordbox's sound as the follower gets it (follow rekordbox spec § How it works, 3).
final class SoundRingTests: XCTestCase {
    private static let rate = 44100.0
    private static let frames = 512

    /// Buffers of 512 frames from host time 50. `sound`: channel and seconds since then to a value.
    private func fill(
        _ ring: inout SoundRing, seconds: Double, channels: Int = 4, interleaved: Bool = true, from start: Double = 0,
        gap: Double = 0, _ sound: (Int, Double) -> Float
    ) throws {
        let layout = try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)))
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: Self.rate, interleaved: interleaved, channelLayout: layout
        )
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.frames)))
        buffer.frameLength = AVAudioFrameCount(Self.frames)
        let data = try XCTUnwrap(buffer.floatChannelData)
        for index in 0 ..< Int((seconds * Self.rate / Double(Self.frames)).rounded(.up)) {
            let time = start + Double(index * Self.frames) / Self.rate
            for frame in 0 ..< Self.frames {
                for channel in 0 ..< channels {
                    let value = sound(channel, time + Double(frame) / Self.rate)
                    if interleaved {
                        data[0][frame * channels + channel] = value
                    } else {
                        data[channel][frame] = value
                    }
                }
            }
            ring.append(UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList), sampleRate: Self.rate, host: 50 + gap + time)
        }
    }

    private func tone(_ time: Double) -> Float {
        Float(0.5 * sin(2 * .pi * 440 * time))
    }

    /// Channels 3 and 4 are the headphones.
    func testTakesOnlyTheMasterAtTheRightTime() throws {
        for interleaved in [true, false] {
            var ring = SoundRing()
            try self.fill(&ring, seconds: 2, interleaved: interleaved) { channel, time in
                channel < 2 ? self.tone(time) : Float.random(in: -1 ... 1)
            }
            let (samples, host) = try XCTUnwrap(ring.latest)
            XCTAssertEqual(host, 52, accuracy: 0.02)
            for back in 1000 ..< 1200 {
                let time = host - Double(back) / 12000 - 50
                XCTAssertEqual(samples[samples.count - back], self.tone(time), accuracy: 0.03, "interleaved: \(interleaved)")
            }
        }
    }

    func testTheMeanOfLeftAndRight() throws {
        var ring = SoundRing()
        try self.fill(&ring, seconds: 1, channels: 2) { channel, _ in channel == 0 ? 0.6 : 0.2 }
        let samples = try XCTUnwrap(ring.latest).samples
        XCTAssertEqual(samples[samples.count - 1000], 0.4, accuracy: 0.01)
    }

    func testKeepsEightSeconds() throws {
        var ring = SoundRing()
        XCTAssertNil(ring.latest)
        try self.fill(&ring, seconds: 10) { _, time in self.tone(time) }
        let (samples, host) = try XCTUnwrap(ring.latest)
        XCTAssertEqual(samples.count, 96000)
        XCTAssertEqual(host, 60, accuracy: 0.02)
    }

    func testAGapStartsAgain() throws {
        var ring = SoundRing()
        try self.fill(&ring, seconds: 3) { _, time in self.tone(time) }
        try self.fill(&ring, seconds: 1, from: 3, gap: 0.5) { _, time in self.tone(time) }
        let (samples, host) = try XCTUnwrap(ring.latest)
        XCTAssertEqual(Double(samples.count) / 12000, 1, accuracy: 0.03)
        XCTAssertEqual(host, 54.5, accuracy: 0.03)
    }
}
