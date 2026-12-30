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
        let columns = peaks.columns(from: 0, to: 2, count: 2)
        XCTAssertEqual(columns.count, 2)
        XCTAssertEqual(columns[0].whole, 0, accuracy: 0.001)
        XCTAssertEqual(columns[1].whole, 1, accuracy: 0.01)
    }

    func testColumnsOutsideTheTrackAreSilent() async throws {
        let peaks = try await WaveformPeaks.compute(url: self.url)
        let silent = WaveformColumn(whole: 0, bass: 0, mids: 0, highs: 0)
        XCTAssertEqual(peaks.columns(from: -2, to: -1, count: 4), [silent, silent, silent, silent])
        XCTAssertEqual(peaks.columns(from: 5, to: 6, count: 1), [silent])
    }

    func testHeights() {
        let column = WaveformColumn(whole: 1, bass: 0.8, mids: 0.5, highs: 0.3)
        let full = column.heights(bassIsCut: false)
        XCTAssertEqual(full.edge, 1)
        XCTAssertEqual(full.shade, 0.6, accuracy: 1e-6)
        XCTAssertEqual(full.core, 0.496, accuracy: 1e-6)
        let cut = column.heights(bassIsCut: true)
        XCTAssertEqual(cut.edge, 0.36, accuracy: 1e-6)
        XCTAssertEqual(cut.shade, 0.36, accuracy: 1e-6)
        XCTAssertEqual(cut.core, 0)
    }

    func testABandIsNeverHigherThanTheWhole() {
        let heights = WaveformColumn(whole: 0.3, bass: 1, mids: 0.2, highs: 0).heights(bassIsCut: false)
        XCTAssertEqual(heights.edge, 0.3)
        XCTAssertEqual(heights.shade, 0.3)
        XCTAssertEqual(heights.core, 0.3)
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

    /// Waveforms spec § The Player's waveform: bass, mids and highs.
    func testEachToneLandsInItsBand() async throws {
        for (index, frequency) in [60.0, 800, 8000].enumerated() {
            let url = try self.write(seconds: 2) { Self.tone(frequency, $0) }
            let peaks = try await WaveformPeaks.compute(url: url)
            XCTAssertEqual(peaks.level, 0.8, accuracy: 0.02)
            for bins in [peaks.bass, peaks.mids, peaks.highs] {
                XCTAssertEqual(bins.count, peaks.values.count)
            }
            // The filters need a moment to settle.
            for column in peaks.columns(from: 0.2, to: 1.8, count: 8) {
                XCTAssertGreaterThan(column.whole, 0.95)
                for (band, value) in [column.bass, column.mids, column.highs].enumerated() {
                    // Levels are 0…1 of the tone's own height.
                    if band == index {
                        XCTAssertGreaterThan(value, 0.875, "\(frequency) Hz")
                    } else {
                        XCTAssertLessThan(value, 0.0625, "\(frequency) Hz in band \(band)")
                    }
                }
            }
        }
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
