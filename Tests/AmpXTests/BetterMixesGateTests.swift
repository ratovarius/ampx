@testable import AmpX
import SwiftData
import XCTest

/// Better mixes on the real collection (its spec § Testing). Opt-in: `TEST_RUNNER_AMPX_LIBRARY_GATE=1`,
/// `TEST_RUNNER_AMPX_MIX_STORE` (a copy of the AmpX library's store, which the test copies again) and
/// `TEST_RUNNER_AMPX_DIRECT_FOLDER` (a folder with a copy of `master.db` and `share`). Results attach as
/// `LIBRARY-GATE-better-mixes`.
final class BetterMixesGateTests: XCTestCase {
    private typealias T = LibraryTestSupport

    private struct Report: Encodable {
        var rows = 0
        var ratedBefore: [Int: Int] = [:]
        var ratedAfter: [Int: Int] = [:]
        var withPhrases = 0
        var vocals = 0
        var sound = 0
        var level = 0
        var heldShort = 0
        var pairs = 0
        var clashing = 0
        var cleared = 0
        /// Cleared, but another plan by the time it would start.
        var lost = 0
        var sameGenreInFive = 0.0
        var openSeconds = 0.0
        var importSeconds = 0.0
        var firstAnalysisSeconds = 0.0
        var secondAnalysisSeconds = 0.0
        var featuresSeconds = 0.0
        var matchesMilliseconds = 0.0
    }

    /// The same pairs on every run.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64 = 20_261_229

        mutating func next() -> UInt64 {
            self.state = self.state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return self.state ^ self.state >> 33
        }
    }

    func testRealCollection() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["AMPX_LIBRARY_GATE"] == "1", let storePath = environment["AMPX_MIX_STORE"],
              let folderPath = environment["AMPX_DIRECT_FOLDER"]
        else { throw XCTSkip("Set the variables above to measure a copy of the real library") }
        let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
        var report = Report()
        func timed<Value>(_ keyPath: WritableKeyPath<Report, Double>, _ work: () async throws -> Value) async rethrows -> Value {
            let start = ContinuousClock.now
            let value = try await work()
            report[keyPath: keyPath] = (ContinuousClock.now - start) / .seconds(1)
            return value
        }

        let container = try await timed(\.openSeconds) { try LibraryContainerFactory.make(url: self.copy(ofStore: storePath)) }
        func tracks() throws -> [LibraryTrack] {
            try ModelContext(container).fetch(FetchDescriptor<LibraryTrack>())
        }
        func ratings() throws -> [Int: Int] {
            try Dictionary(grouping: tracks(), by: \.rating).mapValues(\.count)
        }
        report.ratedBefore = try ratings()

        let store = T.makeStore(self, container: container)
        try await timed(\.importSeconds) { try await self.importDirect(from: folder, into: store) }
        let fileSystem = FoundationLibraryFileSystem()
        let analysis = RekordboxPhraseSync(
            store: store,
            scanner: LibraryScanner(store: store, fileSystem: fileSystem, loadMetadata: { await TrackMetadataLoader.load(from: $0) }),
            fileSystem: fileSystem,
            source: { RekordboxAnalysisDirectory(folder: folder) }
        )
        for keyPath in [\Report.firstAnalysisSeconds, \.secondAnalysisSeconds] {
            await timed(keyPath) {
                await analysis.requestRun()
                await analysis.waitUntilIdle()
            }
        }
        report.ratedAfter = try ratings()
        try self.count(tracks(), &report)

        let index = LibraryIndex(container: container, changes: AsyncStream { $0.finish() })
        let rows = try await index.everyRow()
        let features = MixFeatureIndex(container: container, changes: AsyncStream { $0.finish() })
        let set = await timed(\.featuresSeconds) { await features.current() }
        try self.mixPairs(tracks(), &report)
        self.compareGenres(rows, set, &report)
        try await self.timeMatches(rows, features, &report)
        await index.stop()
        await features.stop()

        self.emitGate("better-mixes", report)
        try print("LIBRARY-GATE-better-mixes: \(String(bytes: JSONEncoder().encode(report), encoding: .utf8) ?? "")")
        XCTAssertEqual(report.ratedBefore, report.ratedAfter)
        for count in [report.vocals, report.sound, report.level] {
            XCTAssertGreaterThan(Double(count), 0.95 * Double(report.withPhrases))
        }
        XCTAssertEqual(Double(report.heldShort) / Double(max(report.level, 1)), 0.03, accuracy: 0.02)
        XCTAssertEqual(Double(report.clashing) / Double(max(report.pairs, 1)), 0.043, accuracy: 0.011)
        XCTAssertEqual(Double(report.cleared) / Double(max(report.clashing, 1)), 0.74, accuracy: 0.1)
        XCTAssertEqual(report.lost, 0)
        XCTAssertEqual(report.sameGenreInFive, 0.54, accuracy: 0.05)
        XCTAssertLessThan(report.matchesMilliseconds, 50)
    }

    private func copy(ofStore path: String) throws -> URL {
        let folder = try T.temporaryDirectory(self), source = URL(fileURLWithPath: path)
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: path + suffix) {
            try FileManager.default.copyItem(
                at: URL(fileURLWithPath: path + suffix), to: folder.appendingPathComponent(source.lastPathComponent + suffix)
            )
        }
        return folder.appendingPathComponent(source.lastPathComponent)
    }

    private func importDirect(from folder: URL, into store: LibraryStore) async throws {
        let key = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "AmpXRekordboxDatabaseKey") as? String)
        let database = RekordboxDatabase(
            file: folder.appendingPathComponent(RekordboxDatabase.fileName), key: key, backupFolder: folder
        )
        let collection = try await RekordboxDirectCollection(folder: { folder }, database: { _ in database }).read()
        let plan = try await RekordboxImportPlanner.plan(
            collection, fileName: "rekordbox", sourceRootID: nil, library: store.rekordboxSnapshot(), readsRatings: false
        )
        var tokens: [RekordboxSyncToken] = []
        for root in try await store.roots() {
            try await tokens.append(store.beginRekordboxSync(rootID: root.id))
        }
        try await store.applyRekordbox(plan, tokens: tokens)
    }

    private func count(_ tracks: [LibraryTrack], _ report: inout Report) {
        report.rows = tracks.count
        for track in tracks where track.phrases != nil && !track.isMissing {
            report.withPhrases += 1
            report.vocals += track.vocals == nil ? 0 : 1
            report.sound += track.sound == nil ? 0 : 1
            guard let gain = track.rekordboxGain, let peak = track.rekordboxPeak else { continue }
            report.level += 1
            let wanted = Float(gain) * pow(10, DeckLevel.automixOffsetDB / 20)
            let given = DeckLevel(rekordbox: RekordboxLevel(gain: gain, peak: peak)).gain(.automix)
            report.heldShort += 20 * log10(wanted / given) > 2 ? 1 : 0
        }
    }

    /// Random pairs within ±6%, planned from the start of the first track: any track, then any that fits it.
    private func mixPairs(_ tracks: [LibraryTrack], _ report: inout Report) {
        let usable: [AutomixTrack] = tracks.compactMap { track in
            let trackClass = TrackClass.classify(genre: track.genre, duration: track.duration, tempoSpread: track.tempoSpread)
            guard [.steady, .drifting].contains(trackClass), let vocals = track.vocals.flatMap(RekordboxSoundAnalysis.unpackVocals),
                  let grid = track.beatGrid.flatMap(RekordboxBeatGrid.unpack).flatMap({ MixGrid(segments: $0, duration: track.duration) })
            else { return nil }
            return AutomixTrack(
                duration: track.duration, trackClass: trackClass, grid: grid,
                phrases: track.phrases.flatMap(RekordboxAnalysisFile.unpack), vocals: vocals
            )
        }.sorted { $0.duration < $1.duration }
        let tempos = usable.map { $0.grid?.localBPM(at: 0) ?? 0 }
        var generator = Generator()
        for _ in 0 ..< 9000 {
            let first = Int.random(in: usable.indices, using: &generator), a = usable[first]
            let fitting = usable.indices.filter { $0 != first && abs(tempos[$0] / tempos[first] - 1) <= MixesWell.tempoWindow }
            guard let b = fitting.randomElement(using: &generator).map({ usable[$0] }),
                  let plan = MixPoints.plan(outgoing: a, incoming: b, outgoingRate: 1, outgoingPosition: 0, settings: AutomixSettings()),
                  plan.kind != .crossfade
            else { continue }
            report.pairs += 1
            report.clashing += plan.vocals == nil ? 0 : 1
            guard plan.vocals != nil, plan.vocals != .overlap else { continue }
            report.cleared += 1
            let late = MixPoints.plan(
                outgoing: a, incoming: b, outgoingRate: 1, outgoingPosition: plan.outgoingStart - 0.1, settings: AutomixSettings()
            )
            report.lost += late == plan ? 0 : 1
        }
    }

    /// The mean share of each track's five closest sounds that have its genre.
    private func compareGenres(_ rows: [LibraryRow], _ set: MixFeatureSet, _ report: inout Report) {
        let rows = rows.filter { !($0.genre ?? "").isEmpty && set.closeness($0.id, $0.id) != nil }.sorted { $0.title < $1.title }
        var shares: [Double] = []
        for row in rows.enumerated().filter({ $0.offset.isMultiple(of: 5) }).map(\.element) {
            let closest = rows.filter { $0.id != row.id }.map { ($0, set.closeness(row.id, $0.id) ?? -1) }
                .sorted { $0.1 > $1.1 }.prefix(5)
            shares.append(Double(closest.count { $0.0.genre == row.genre }) / 5)
        }
        report.sameGenreInFive = shares.reduce(0, +) / Double(max(shares.count, 1))
    }

    private func timeMatches(_ rows: [LibraryRow], _ features: MixFeatureIndex, _ report: inout Report) async throws {
        var slowest = 0.0
        for reference in rows.filter({ $0.bpm != nil && $0.camelotKey != nil }).prefix(20) {
            let start = ContinuousClock.now
            _ = try await features.matches(
                reference: reference, tempo: XCTUnwrap(reference.bpm), rows: rows, settings: AutomixSettings()
            )
            slowest = max(slowest, (ContinuousClock.now - start) / .milliseconds(1))
        }
        report.matchesMilliseconds = slowest
    }
}
