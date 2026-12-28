@testable import AmpX
import SwiftData
import XCTest

/// The direct sync against a copy of the real rekordbox folder and an export of the same collection (direct sync spec
/// § Tests). Opt-in: `TEST_RUNNER_AMPX_LIBRARY_GATE=1`, `TEST_RUNNER_AMPX_DIRECT_FOLDER` (a copy with `master.db` and
/// `share`) and `TEST_RUNNER_AMPX_DIRECT_EXPORT`. Results attach as `LIBRARY-GATE-direct`.
final class RekordboxDirectGateTests: XCTestCase {
    private typealias T = LibraryTestSupport

    private struct Report: Encodable {
        var tracks = 0
        var onlyInDatabase = 0
        var onlyInExport = 0
        var differences: [String: Int] = [:]
        var keptGrids = 0
        var grids = 0
        var segments = 0
        var exportSegments = 0
        var worstBeatMilliseconds = 0.0
        var tempoClassChanges = 0
        var matched = 0
        var updated = 0
        var updatedAgain = 0
        var firstReadSeconds = 0.0
        var secondReadSeconds = 0.0
        var secondImportSeconds = 0.0
        var parseSeconds = 0.0
    }

    /// Every beat's time, for beats later than the one before; read apart from the code under test.
    private func beats(_ dat: Data) throws -> [Double] {
        let bytes = [UInt8](dat)
        let start = try XCTUnwrap(dat.range(of: Data("PQTZ".utf8))).lowerBound
        func number(_ offset: Int) -> Int {
            bytes[(start + offset) ..< (start + offset + 4)].reduce(0) { $0 << 8 | Int($1) }
        }
        var times: [Double] = []
        for index in 0 ..< number(20) {
            let time = Double(number(24 + index * 8 + 4))
            if time > times.last ?? -1 {
                times.append(time)
            }
        }
        return times
    }

    /// The furthest any beat is from where the segments put it, in milliseconds.
    private func worst(_ grid: [RekordboxBeat], _ beats: [Double]) -> Double {
        var worst = 0.0, segment = 0, first = 0
        for (index, beat) in beats.enumerated() {
            if segment + 1 < grid.count, beat >= grid[segment + 1].start * 1000 - 0.01 {
                segment += 1
                first = index
            }
            worst = max(worst, abs(beat - grid[segment].start * 1000 - Double(index - first) * 60000 / grid[segment].bpm))
        }
        return worst
    }

    func testRealCollection() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["AMPX_LIBRARY_GATE"] == "1", let folderPath = environment["AMPX_DIRECT_FOLDER"],
              let exportPath = environment["AMPX_DIRECT_EXPORT"]
        else { throw XCTSkip("Set the variables above to compare a copy of the real collection with its export") }
        let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
        let key = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "AmpXRekordboxDatabaseKey") as? String)
        let database = RekordboxDatabase(
            file: folder.appendingPathComponent(RekordboxDatabase.fileName), key: key, backupFolder: folder
        )
        var report = Report()
        func seconds<Value>(_ keyPath: WritableKeyPath<Report, Double>, _ work: () async throws -> Value) async rethrows -> Value {
            let start = ContinuousClock.now
            let value = try await work()
            report[keyPath: keyPath] = (ContinuousClock.now - start) / .seconds(1)
            return value
        }

        let source = RekordboxDirectCollection(folder: { folder }, database: { _ in database })
        let direct = try await seconds(\.firstReadSeconds) { try await source.read() }
        let export = try await seconds(\.parseSeconds) {
            try RekordboxCollectionParser.parse(Data(contentsOf: URL(fileURLWithPath: exportPath)))
        }
        let analysisPaths = try Dictionary(
            database.readTracks().map { (RekordboxCollectionParser.standardized($0.path), $0.analysisPath) },
            uniquingKeysWith: { first, _ in first }
        )
        let exported = Dictionary(export.tracks.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        report.tracks = direct.tracks.count
        report.onlyInExport = Set(exported.keys).subtracting(direct.tracks.map(\.path)).count
        for track in direct.tracks {
            guard let other = exported[track.path] else {
                report.onlyInDatabase += 1
                continue
            }
            self.compare(track, other, &report)
            report.keptGrids += track.keepsBeatGrid ? 1 : 0
            guard !track.beatGrid.isEmpty, let path = analysisPaths[track.path] ?? nil else { continue }
            report.grids += 1
            report.segments += track.beatGrid.count
            report.exportSegments += other.beatGrid.count
            let beats = try self.beats(Data(contentsOf: folder.appendingPathComponent("share" + path)))
            report.worstBeatMilliseconds = max(report.worstBeatMilliseconds, self.worst(track.beatGrid, beats))
            func tempoClass(_ grid: [RekordboxBeat]) -> TrackClass {
                TrackClass.classify(genre: nil, duration: 300, tempoSpread: RekordboxBeatGrid.tempoSpread(grid))
            }
            if tempoClass(track.beatGrid) != tempoClass(other.beatGrid) {
                report.tempoClassChanges += 1
            }
        }
        try await self.importTwice(source, first: direct, &report)

        self.emitGate("direct", report)
        try print("LIBRARY-GATE-direct: \(String(bytes: JSONEncoder().encode(report), encoding: .utf8) ?? "")")
        XCTAssertGreaterThan(report.tracks, 0)
        XCTAssertEqual(report.onlyInDatabase + report.onlyInExport, 0)
        XCTAssertEqual(report.differences, [:])
        XCTAssertLessThanOrEqual(report.worstBeatMilliseconds, 2.01)
        XCTAssertEqual(report.updatedAgain, 0)
    }

    /// An export says 0 for the BPM of a track that is not analyzed, writes a run of tabs in a title as one space and
    /// lists cues in the order they were made.
    private func compare(_ track: RekordboxTrack, _ other: RekordboxTrack, _ report: inout Report) {
        func title(_ track: RekordboxTrack) -> String? {
            track.entry?.title.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        }
        func cues(_ track: RekordboxTrack) -> [RekordboxCue] {
            track.cues.sorted { ($0.number, $0.start) < ($1.number, $1.start) }
        }
        let fields: [(String, Bool)] = [
            ("size", track.size == other.size), ("duration", track.duration == other.duration), ("bpm", track.bpm ?? 0 == other.bpm),
            ("key", track.tonality == other.tonality), ("rating", track.rating == other.rating),
            ("playCount", track.playCount == other.playCount), ("label", track.label == other.label),
            ("remixer", track.remixer == other.remixer), ("composer", track.composer == other.composer),
            ("grouping", track.grouping == other.grouping), ("mix", track.mix == other.mix), ("cues", cues(track) == cues(other)),
            ("title", title(track) == title(other)), ("artist", track.entry?.artist == other.entry?.artist),
            ("location", track.entry?.location == other.entry?.location),
            ("numbers", track.entry?.trackNumber == other.entry?.trackNumber && track.entry?.discNumber == other.entry?.discNumber),
        ]
        for (name, isEqual) in fields where !isEqual {
            report.differences[name, default: 0] += 1
        }
    }

    /// Into a library that has every track, then once more with nothing changed.
    private func importTwice(_ source: RekordboxDirectCollection, first: RekordboxCollection, _ report: inout Report) async throws {
        let container = try LibraryContainerFactory.make(url: nil), rootID = UUID()
        try T.seedRoot(container, id: rootID, path: "/Users")
        let context = ModelContext(container)
        for path in Set(first.tracks.map(\.path)) where path.hasPrefix("/Users/") {
            context.insert(LibraryTrack(
                id: UUID(), rootID: rootID, relativePath: String(path.dropFirst("/Users/".count)), title: "", artist: "", fileSize: 0,
                contentModifiedAt: T.fixedDate, dateAdded: T.fixedDate
            ))
        }
        try context.save()
        let store = T.makeStore(self, container: container)
        func apply(_ collection: RekordboxCollection) async throws -> RekordboxSyncReport {
            let library = try await store.rekordboxSnapshot()
            let plan = RekordboxImportPlanner.plan(
                collection, fileName: "rekordbox", sourceRootID: nil, library: library, readsRatings: false
            )
            try await store.applyRekordbox(plan, tokens: [store.beginRekordboxSync(rootID: rootID)])
            return plan.report
        }
        let firstReport = try await apply(first)
        report.matched = firstReport.matched
        report.updated = firstReport.updated
        let start = ContinuousClock.now
        let second = try await source.read()
        report.secondReadSeconds = (ContinuousClock.now - start) / .seconds(1)
        report.updatedAgain = try await apply(second).updated
        report.secondImportSeconds = (ContinuousClock.now - start) / .seconds(1)
    }
}
