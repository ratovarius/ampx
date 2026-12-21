import AVFoundation
@testable import AmpX
import XCTest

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
}
