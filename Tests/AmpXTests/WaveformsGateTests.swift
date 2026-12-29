@testable import AmpX
import SwiftData
import XCTest

/// Marks and waveforms on the real collection (waveforms spec § Testing). Opt-in: `TEST_RUNNER_AMPX_LIBRARY_GATE=1` and
/// `TEST_RUNNER_AMPX_WAVEFORMS_STORE`, a copy of the AmpX library's store. Results attach as `LIBRARY-GATE-waveforms`.
final class WaveformsGateTests: XCTestCase {
    private struct Report: Encodable {
        var rows = 0
        var withSections = 0
        var withDrop = 0
        var withVocals = 0
        /// Tracks by their number of drops.
        var drops: [Int: Int] = [:]
        var outside = 0
        var outOfOrder = 0
        /// Length and measuring time of ten files, in seconds.
        var measured: [[Double]] = []
    }

    func testRealCollection() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["AMPX_LIBRARY_GATE"] == "1", let copy = environment["AMPX_WAVEFORMS_STORE"] else {
            throw XCTSkip("Set the variables above to check a copy of the real library")
        }
        let container = try LibraryContainerFactory.make(url: URL(fileURLWithPath: copy))
        let store = LibraryTestSupport.makeStore(self, container: container)
        let index = LibraryIndex(container: container, changes: AsyncStream { $0.finish() })
        let rows = try await index.everyRow()
        await index.stop()

        var report = Report()
        report.rows = rows.count
        for row in rows {
            guard let data = try await store.mixData(rowID: row.id) else { continue }
            let grid = data.beatGrid.flatMap(RekordboxBeatGrid.unpack).flatMap {
                MixGrid(segments: $0, duration: row.duration, shift: EncoderPadding.seconds(for: row.url))
            }
            let marks = TrackMarks(
                grid: grid, phrases: data.phrases.flatMap(RekordboxAnalysisFile.unpack),
                vocals: data.vocals.flatMap(RekordboxSoundAnalysis.unpackVocals), duration: row.duration
            )
            report.withSections += marks.sections.isEmpty ? 0 : 1
            report.withDrop += marks.drops.isEmpty ? 0 : 1
            report.withVocals += marks.vocals.isEmpty ? 0 : 1
            report.drops[marks.drops.count, default: 0] += 1
            let times = marks.drops + marks.sections.map(\.start) + marks.vocals.flatMap { [$0.start, $0.end] }
            report.outside += times.contains { $0 < 0 || $0 > row.duration } ? 1 : 0
            report.outOfOrder += marks.drops == marks.drops.sorted() ? 0 : 1
        }

        let long = rows.filter { (300 ... 600).contains($0.duration) && FileManager.default.isReadableFile(atPath: $0.url.path) }
        for row in stride(from: 0, to: long.count, by: max(long.count / 10, 1)).prefix(10).map({ long[$0] }) {
            let start = ContinuousClock.now
            let peaks = try await WaveformPeaks.compute(url: row.url)
            report.measured.append([peaks.duration, (ContinuousClock.now - start) / .seconds(1)])
        }

        self.emitGate("waveforms", report)
        XCTAssertGreaterThan(report.withSections, 0)
        XCTAssertEqual(report.outside, 0)
        XCTAssertEqual(report.outOfOrder, 0)
        XCTAssertEqual(report.measured.count, 10)
        XCTAssertLessThan(report.measured.map { $0[1] }.max() ?? .infinity, 2)
    }
}
