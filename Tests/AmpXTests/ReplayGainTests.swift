@testable import AmpX
import XCTest

final class ReplayGainTests: XCTestCase {
    func testEmptyGainReturnsUnity() {
        let rg = ReplayGain()
        XCTAssertTrue(rg.isEmpty)
        XCTAssertEqual(rg.normalizationGain(preferAlbum: false), 1.0, accuracy: 0.0001)
    }

    func testTrackGainConvertsToLinear() {
        // -6 dB → ~0.501 linear
        let rg = ReplayGain(trackGainDB: -6, albumGainDB: nil, trackPeak: nil, albumPeak: nil)
        XCTAssertEqual(rg.normalizationGain(preferAlbum: false), pow(10, -6.0 / 20), accuracy: 0.001)
    }

    func testPeakLimitsBoostToAvoidClipping() {
        // +12 dB gain would clip a track that already peaks at 0.9; cap at 1/0.9.
        let rg = ReplayGain(trackGainDB: 12, albumGainDB: nil, trackPeak: 0.9, albumPeak: nil)
        let gain = rg.normalizationGain(preferAlbum: false)
        XCTAssertEqual(gain, 1.0 / 0.9, accuracy: 0.001)
        XCTAssertLessThanOrEqual(gain * 0.9, 1.0001, "Normalized peak must not exceed full scale")
    }

    func testPreferAlbumUsesAlbumGain() {
        let rg = ReplayGain(trackGainDB: -3, albumGainDB: -9, trackPeak: nil, albumPeak: nil)
        XCTAssertEqual(rg.normalizationGain(preferAlbum: true), pow(10, -9.0 / 20), accuracy: 0.001)
        XCTAssertEqual(rg.normalizationGain(preferAlbum: false), pow(10, -3.0 / 20), accuracy: 0.001)
    }

    func testFallsBackWhenPreferredModeMissing() {
        let trackOnly = ReplayGain(trackGainDB: -5, albumGainDB: nil, trackPeak: nil, albumPeak: nil)
        // Prefer album, but only track gain exists → use track gain.
        XCTAssertEqual(trackOnly.normalizationGain(preferAlbum: true), pow(10, -5.0 / 20), accuracy: 0.001)
    }

    func testGainClampedToReasonableRange() {
        let huge = ReplayGain(trackGainDB: 99, albumGainDB: nil, trackPeak: nil, albumPeak: nil)
        XCTAssertLessThanOrEqual(huge.normalizationGain(preferAlbum: false), 4.0)
    }

    /// MP3 gains live in ID3 `TXXX` frames, named by their description.
    func testReadsGainFromAnMP3() async throws {
        let fixtures = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appendingPathComponent("Library")
        let tagged = try [UInt8](Data(contentsOf: fixtures.appendingPathComponent("tagged-v24.mp3")))
        let oldTagSize = tagged[6 ..< 10].reduce(0) { $0 << 7 | Int($1) } + 10

        func frame(_ name: String, _ value: String) -> [UInt8] {
            let body = [0] + Array(name.utf8) + [0] + Array(value.utf8)
            return Array("TXXX".utf8) + [0, 0, 0, UInt8(body.count), 0, 0] + body
        }
        let frames = frame("REPLAYGAIN_TRACK_GAIN", "-6.48 dB") + frame("replaygain_track_peak", "0.9")
        let header = Array("ID3".utf8) + [3, 0, 0, 0, 0, 0, UInt8(frames.count)]
        let url = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("gain.mp3")
        try Data(header + frames + tagged[oldTagSize...]).write(to: url)

        let gain = await ReplayGainReader.read(from: url)
        XCTAssertEqual(gain.trackGainDB, -6.48)
        XCTAssertEqual(gain.trackPeak, 0.9)
    }
}
