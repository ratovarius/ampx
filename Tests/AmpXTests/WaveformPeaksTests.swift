@testable import AmpX
import AVFoundation
import XCTest

/// Automix window spec § Display: the loudness and bass the waveforms are drawn from.
final class WaveformPeaksTests: XCTestCase {
    private var url: URL!

    override func setUpWithError() throws {
        self.url = FileManager.default.temporaryDirectory.appendingPathComponent("peaks-\(UUID().uuidString).caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let file = try AVAudioFile(forWriting: self.url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200))
        buffer.frameLength = 88200
        for frame in 0 ..< 88200 {
            let value: Float = frame < 44100 ? 0 : Float(sin(2 * Double.pi * 1000 * Double(frame) / 44100))
            buffer.floatChannelData?[0][frame] = value
            buffer.floatChannelData?[1][frame] = value
        }
        try file.write(from: buffer)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.url)
    }

    func testPeaksOfSilenceThenTone() async throws {
        let peaks = try await WaveformPeaks.compute(url: self.url)
        XCTAssertEqual(peaks.values.count, 300)
        XCTAssertEqual(peaks.duration, 2, accuracy: 1e-6)
        XCTAssertLessThan(peaks.peak(at: 0.5), 0.001)
        XCTAssertGreaterThan(peaks.peak(at: 1.5), 0.99)
        let slice = peaks.slice(from: 0, to: 2, columns: 2)
        XCTAssertEqual(slice.count, 2)
        XCTAssertEqual(slice[0], 0, accuracy: 0.001)
        XCTAssertEqual(slice[1], 1, accuracy: 0.01)
    }

    func testSliceOutsideTheTrackIsSilent() async throws {
        let peaks = try await WaveformPeaks.compute(url: self.url)
        XCTAssertEqual(peaks.slice(from: -2, to: -1, columns: 4), [0, 0, 0, 0])
    }

    private func write(seconds: Double, _ sample: (Int) -> Float) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("peaks-\(UUID().uuidString).caf")
        self.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = 44100
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        for second in 0 ..< Int(seconds) {
            for channel in 0 ..< 2 where second < 2 {
                let samples = try XCTUnwrap(buffer.floatChannelData?[channel])
                for frame in 0 ..< frames {
                    samples[frame] = sample(second * frames + frame)
                }
            }
            try file.write(from: buffer)
        }
        return url
    }

    private static func tone(_ frequency: Double, _ frame: Int) -> Float {
        Float(0.8 * sin(2 * .pi * frequency * Double(frame) / 44100))
    }

    /// Automix window spec § Display: the core is the bass, the edge the rest.
    func testBassIsSeparated() async throws {
        let url = try self.write(seconds: 2) { Self.tone($0 < 44100 ? 60 : 5000, $0) }
        let peaks = try await WaveformPeaks.compute(url: url)
        XCTAssertEqual(peaks.bass.count, peaks.values.count)
        let (bass, values) = (peaks.bassSlice(from: 0.2, to: 2, columns: 9), peaks.slice(from: 0.2, to: 2, columns: 9))
        XCTAssertTrue(values.allSatisfy { $0 > 0.75 }, "\(values)")
        XCTAssertTrue(bass[..<4].allSatisfy { $0 > 0.7 }, "\(bass)")
        XCTAssertTrue(bass[5...].allSatisfy { $0 < 0.05 }, "\(bass)")
        XCTAssertEqual(peaks.level, 0.8, accuracy: 0.02)
    }

    func testLongTrackIsQuick() async throws {
        let url = try self.write(seconds: 480) { Self.tone(60, $0) }
        let clock = ContinuousClock()
        let start = clock.now
        let peaks = try await WaveformPeaks.compute(url: url)
        let elapsed = clock.now - start
        XCTAssertEqual(peaks.values.count, 480 * 150)
        XCTAssertLessThan(elapsed, .seconds(2))
    }
}
