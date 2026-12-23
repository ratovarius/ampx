@testable import AmpX
import AVFoundation
import XCTest

/// Automix against the real `~/Music/DJ` (Automix sound spec § Testing). Opt-in: `TEST_RUNNER_AMPX_LIBRARY_GATE=1`.
final class AutomixRealLibraryTests: XCTestCase {
    private struct Candidate: Sendable {
        let url: URL
        let beat: RekordboxBeat
        let group: String
    }

    private func musicFolder() throws -> URL {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["AMPX_LIBRARY_GATE"] == "1",
            "Set TEST_RUNNER_AMPX_LIBRARY_GATE=1 to check ~/Music/DJ"
        )
        let home = try String(cString: XCTUnwrap(getpwuid(getuid())).pointee.pw_dir)
        return URL(fileURLWithPath: home).appendingPathComponent("Music/DJ", isDirectory: true)
    }

    private func collection(in folder: URL) throws -> [RekordboxTrack] {
        try RekordboxCollectionParser.parse(Data(contentsOf: folder.appendingPathComponent("collection.xml"))).tracks
    }

    // MARK: - Practice Sets

    /// Every transition in the three sets is beat-matched when each track plays at its own tempo.
    func testPracticeSetsAreBeatmatched() throws {
        let folder = try self.musicFolder()
        let byName = try Dictionary(self.collection(in: folder).map { (($0.path as NSString).lastPathComponent, $0) }) { first, _ in first }
        let sets = try FileManager.default.contentsOfDirectory(
            at: folder.appendingPathComponent("Practice Sets"), includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "m3u8" }
        var transitions = 0
        for set in sets {
            let lines = try String(contentsOf: set, encoding: .utf8).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }
            let tracks = try lines.map { line -> AutomixTrack in
                let name = (String(line) as NSString).lastPathComponent.precomposedStringWithCanonicalMapping
                let track = try XCTUnwrap(byName[name], name)
                let duration = try XCTUnwrap(track.duration, name)
                let grid = MixGrid(segments: track.beatGrid, duration: duration)
                return AutomixTrack(duration: duration, trackClass: .steady, grid: grid, phrases: nil)
            }
            for (index, (a, b)) in zip(tracks, tracks.dropFirst()).enumerated() {
                transitions += 1
                let plan = MixPoints.plan(outgoing: a, incoming: b, outgoingRate: 1, outgoingPosition: 0, settings: AutomixSettings())
                guard case .beatmatched = plan?.kind else {
                    XCTFail("\(set.lastPathComponent): transition \(index + 1) is not beat-matched")
                    continue
                }
            }
        }
        XCTAssertEqual(transitions, 29)
    }

    // MARK: - Beat correction

    func testKicksLineUpAcrossEncoders() async throws {
        let tracks = try self.collection(in: self.musicFolder())
        let candidates = tracks.compactMap { track -> Candidate? in
            let url = URL(fileURLWithPath: track.path)
            guard track.beatGrid.count == 1, let beat = track.beatGrid.first, beat.bpm > 0,
                  FileManager.default.fileExists(atPath: track.path)
            else { return nil }
            if url.pathExtension.lowercased() == "wav" {
                return Candidate(url: url, beat: beat, group: "WAV")
            }
            let padding = EncoderPadding.seconds(for: url)
            guard padding > 0 else { return nil }
            let samples = [2257, 1105, 529].first { samples in
                [44100.0, 48000, 32000].contains { abs(Double(samples) / $0 - padding) < 1e-9 }
            }
            return samples.map { Candidate(url: url, beat: beat, group: String($0)) }
        }
        let sample = Dictionary(grouping: candidates, by: \.group).values.flatMap { group in
            stride(from: 0, to: group.count, by: max(1, (group.count + 119) / 120)).map { group[$0] }
        }

        let readings = await withTaskGroup(of: (String, Int)?.self) { tasks in
            for candidate in sample {
                tasks.addTask { Self.kickOffset(candidate).map { (candidate.group, $0) } }
            }
            var readings: [String: [Int]] = [:]
            for await case let (group, offset)? in tasks {
                readings[group, default: []].append(offset)
            }
            return readings
        }
        let typical = readings.mapValues(Self.densest)
        self.emitGate("kicks", typical)
        let wav = try XCTUnwrap(typical["WAV"])
        for group in ["WAV", "2257", "1105", "529"] {
            XCTAssertGreaterThanOrEqual(readings[group]?.count ?? 0, 10, group)
            XCTAssertLessThanOrEqual(try abs(XCTUnwrap(typical[group]) - wav), 10, group)
        }
    }

    /// Where the bass rises fastest around the corrected beat, in ms; nil when the rise isn't clear.
    private static func kickOffset(_ candidate: Candidate) -> Int? {
        guard let file = try? AVAudioFile(forReading: candidate.url) else { return nil }
        let rate = file.processingFormat.sampleRate
        let start = Double(file.length) / rate * 0.4
        file.framePosition = AVAudioFramePosition(start * rate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(20 * rate)),
              (try? file.read(into: buffer)) != nil, let samples = buffer.floatChannelData?[0]
        else { return nil }

        let beat = 60 / candidate.beat.bpm
        let origin = start - candidate.beat.start + EncoderPadding.seconds(for: candidate.url)
        let bins = Int(beat * 1000)
        var sums = [Double](repeating: 0, count: bins)
        var counts = sums
        let smoothing = 1 - exp(-2 * Double.pi * 120 / rate)
        var low = 0.0
        var lower = 0.0
        for index in 0 ..< Int(buffer.frameLength) {
            low += smoothing * (Double(samples[index]) - low)
            lower += smoothing * (low - lower)
            let time = origin + Double(index) / rate
            let phase = time - floor(time / beat) * beat
            let bin = min(bins - 1, Int(phase * 1000))
            sums[bin] += lower * lower
            counts[bin] += 1
        }
        let level = zip(sums, counts).map { ($0 / max($1, 1)).squareRoot() }
        let smooth = level.indices.map { index in (-4 ... 4).reduce(0) { $0 + level[(index + $1 + bins) % bins] } / 9 }
        let rises = (-70 ... 70).map { (ms: $0, rise: smooth[($0 + 10 + bins) % bins] - smooth[($0 - 10 + bins) % bins]) }
        guard let best = rises.max(by: { $0.rise < $1.rise }), let top = smooth.max(), let bottom = smooth.min(),
              best.rise > 0.55 * (top - bottom), top > 4 * bottom
        else { return nil }
        return best.ms
    }

    /// The offset with the most readings within ±5 ms.
    private static func densest(_ offsets: [Int]) -> Int {
        (-70 ... 70).max { a, b in
            offsets.count { abs($0 - a) <= 5 } < offsets.count { abs($0 - b) <= 5 }
        } ?? 0
    }
}
