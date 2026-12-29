@testable import AmpX
import AVFoundation
import XCTest

/// Two recordings of rekordbox played with an XDJ-RX, through the follower (follow rekordbox spec § Checks). Opt-in:
/// `TEST_RUNNER_AMPX_REPLAY_FOLDER` is a folder the sandbox can read, with `rec-first/audio.raw`, `rec-blend/audio.raw`
/// (Int16, stereo, 44.1 kHz) and the tracks as `0.flac`, `1.flac` and `2.flac`. What it found is written next to them.
/// The music is copyrighted: never commit it.
final class RekordboxReplayGateTests: XCTestCase {
    /// While `from` … `to`, track `track` is at the recording's time plus `offset`.
    private struct Truth {
        let from, to: Double
        let track: Int
        let offset: Double
        /// When it has to be found, and how many updates may be wrong. The Python version's results.
        var foundBy = Double.infinity
        var wrong = 0
    }

    private var folder: URL!

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["AMPX_REPLAY_FOLDER"] else { throw XCTSkip("no recordings") }
        self.folder = URL(fileURLWithPath: path, isDirectory: true)
    }

    func testPausesAndPitchSweeps() async throws {
        try await self.replay("rec-first", tracks: { $0 < 69 ? [0, 1] : [2, 1] }, [
            Truth(from: 21.6, to: 33.4, track: 0, offset: 135.4, foundBy: 25.5),
            Truth(from: 38.4, to: 41.2, track: 0, offset: 133.17, foundBy: 40),
            Truth(from: 74.6, to: 83.7, track: 2, offset: -76.85),
            Truth(from: 88.6, to: 92.3, track: 2, offset: -76.9, foundBy: 91),
            Truth(from: 93.8, to: 100.2, track: 2, offset: -78.34, foundBy: 95.5),
        ])
    }

    func testABlend() async throws {
        try await self.replay("rec-blend", tracks: { _ in [1, 2] }, [
            Truth(from: 16.1, to: 40, track: 2, offset: 5.87, foundBy: 17.75),
            Truth(from: 47.4, to: 55.2, track: 1, offset: 14.62, foundBy: 52.25, wrong: 6),
        ])
    }

    private func replay(
        _ name: String, tracks loaded: (Double) -> [Int], _ truths: [Truth], line: UInt = #line
    ) async throws {
        var tracks: [SoundTrack] = []
        for index in 0 ..< 3 {
            try await tracks.append(SoundTrack(
                id: UUID(),
                samples: SoundTrack.samples(of: self.folder.appendingPathComponent("\(index).flac"))
            ))
        }
        let sound = try self.sound(name)
        var follower = TrackFollower()
        var found: [Int: Double] = [:], wrong: [Int: [String]] = [:]
        for time in stride(from: 1, to: Double(sound.count) / SoundFeatures.sampleRate, by: 0.25) {
            let end = Int(time * SoundFeatures.sampleRate)
            follower.setTracks(loaded(time).map { tracks[$0] })
            let state = follower.update(sound: Array(sound[max(0, end - 96000) ..< end]), host: time)
            guard case let .following(place) = state,
                  let index = truths.firstIndex(where: { $0.from < time && time < $0.to })
            else { continue }
            let truth = truths[index], error = place.time - time - truth.offset
            if place.trackID == tracks[truth.track].id, abs(error) < 0.06 {
                found[index] = found[index] ?? time
            } else {
                wrong[index, default: []].append(String(format: "%.2f: %+.2f s", time, error))
            }
        }
        let report = truths.enumerated().map { index, truth in
            "from \(truth.from): found \(found[index].map { "\($0)" } ?? "never"), wrong \(wrong[index] ?? [])"
        }
        try report.joined(separator: "\n").write(to: self.folder.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
        for (index, truth) in truths.enumerated() {
            XCTAssertLessThanOrEqual(wrong[index]?.count ?? 0, truth.wrong, "\(wrong[index] ?? [])", line: line)
            if truth.foundBy < .infinity {
                XCTAssertLessThanOrEqual(found[index] ?? .infinity, truth.foundBy, "from \(truth.from)", line: line)
            }
        }
    }

    private func sound(_ name: String) throws -> [Float] {
        let data = try Data(contentsOf: self.folder.appendingPathComponent("\(name)/audio.raw"))
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        let mono = stride(from: 0, to: samples.count - 1, by: 2).map { (Float(samples[$0]) + Float(samples[$0 + 1])) / 65536 }
        let resampler = try XCTUnwrap(SoundResampler(sampleRate: 44100))
        return resampler.convert(mono) + resampler.convert([], isLast: true)
    }
}
