@testable import AmpX
import SwiftData
import XCTest

/// Better mixes spec § Order by sound.
final class MixFeaturesTests: XCTestCase {
    private typealias T = LibraryTestSupport

    private func features(_ sounds: [UUID: [Float]?]) -> MixFeatureSet {
        MixFeatureSet(tracks: sounds.mapValues { MixFeatures(sound: $0, grid: nil, phrases: nil, vocals: nil) })
    }

    func testClosenessIgnoresScale() throws {
        let (a, b, c) = (UUID(), UUID(), UUID())
        let set = self.features([a: [1, 5, 2], b: [2, 5, 4], c: [3, 5, 6]])
        XCTAssertEqual(try XCTUnwrap(set.closeness(a, c)), -1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(set.closeness(a, a)), 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(set.closeness(b, a)), 0, accuracy: 0.001, "the middle one has no direction")

        let (d, e) = (UUID(), UUID())
        let sounds: [UUID: [Float]] = [a: [1, 5, 2], b: [2, 1, 4], c: [3, 9, 1], d: [7, 2, 2], e: [4, 4, 8]]
        let scaled = sounds.mapValues { [$0[0] * 1000, $0[1], $0[2]] }
        for (first, second) in [(a, b), (b, c), (c, d), (d, e)] {
            XCTAssertEqual(
                try XCTUnwrap(self.features(sounds).closeness(first, second)),
                try XCTUnwrap(self.features(scaled).closeness(first, second)), accuracy: 0.001
            )
        }
    }

    func testClosenessWithoutEnoughData() {
        let (a, b) = (UUID(), UUID())
        XCTAssertEqual(self.features([a: [1, 2]]).closeness(a, a), 0, "one track alone")
        XCTAssertNil(self.features([a: [1, 2], b: nil]).closeness(a, b))
        XCTAssertNil(MixFeatureSet.empty.closeness(a, b))
    }

    // MARK: - Index

    /// Loads that end when the test says so, each with its own answer.
    private actor Loads {
        private(set) var count = 0
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func next() async -> Int {
            self.count += 1
            let number = self.count
            await withCheckedContinuation { self.waiting.append($0) }
            return number
        }

        func finishOne() {
            guard !self.waiting.isEmpty else { return }
            self.waiting.removeFirst().resume()
        }
    }

    private func wait(for count: Int, _ loads: Loads) async {
        for _ in 0 ..< 200 {
            if await loads.count >= count {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("load \(count) never started")
    }

    func testAnswersFromTheOldSetWhileLoading() async {
        let track = UUID(), loads = Loads()
        let first = self.features([track: [1, 2]])
        let (changes, continuation) = AsyncStream.makeStream(of: LibraryChange.self)
        let index = MixFeatureIndex(changes: changes) { await loads.next() == 1 ? first : .empty }

        async let waiting = index.current()
        await self.wait(for: 1, loads)
        await loads.finishOne()
        let loaded = await waiting
        XCTAssertNotNil(loaded.closeness(track, track), "the first load makes callers wait")

        for _ in 0 ..< 3 {
            continuation.yield(.mixDataChanged)
        }
        await self.wait(for: 2, loads)
        let old = await index.current()
        XCTAssertNotNil(old.closeness(track, track))
        try? await Task.sleep(for: .milliseconds(50))
        let running = await loads.count
        XCTAssertEqual(running, 2, "one load at a time")

        await loads.finishOne()
        await self.wait(for: 3, loads)
        await loads.finishOne()
        try? await Task.sleep(for: .milliseconds(50))
        let new = await index.current()
        let total = await loads.count
        XCTAssertNil(new.closeness(track, track))
        XCTAssertEqual(total, 3, "changes during a load ask for one more")
        await index.stop()
    }

    func testChangeDuringTheFirstLoadAsksForAnother() async {
        let track = UUID(), loads = Loads()
        let second = self.features([track: [1, 2]])
        let (changes, continuation) = AsyncStream.makeStream(of: LibraryChange.self)
        let index = MixFeatureIndex(changes: changes) { await loads.next() == 1 ? .empty : second }
        await self.wait(for: 1, loads)
        continuation.yield(.mixDataChanged)
        try? await Task.sleep(for: .milliseconds(50))
        await loads.finishOne()
        await self.wait(for: 2, loads)
        await loads.finishOne()
        try? await Task.sleep(for: .milliseconds(50))
        let set = await index.current()
        XCTAssertNotNil(set.closeness(track, track))
        await index.stop()
    }

    func testSaysWhenALoadEnds() async {
        let loads = Loads()
        let index = MixFeatureIndex(changes: AsyncStream { $0.finish() }) {
            _ = await loads.next()
            return .empty
        }
        let updates = await index.updates()
        let ended = Task { await updates.reduce(0) { count, _ in count + 1 } }
        await self.wait(for: 1, loads)
        await loads.finishOne()
        try? await Task.sleep(for: .milliseconds(100))
        await index.stop()
        let count = await ended.value
        XCTAssertEqual(count, 1)
    }

    func testReloadsAfterMixDataChanged() async throws {
        let container = try LibraryContainerFactory.make(url: nil)
        let rootID = UUID(), a = UUID(), b = UUID()
        try T.seedRoot(container, id: rootID, path: "/Music/DJ")
        for (id, path) in [(a, "a.mp3"), (b, "b.mp3")] {
            try T.seedTrack(container, id: id, rootID: rootID, path: path)
        }
        let store = T.makeStore(self, container: container)
        let index = await MixFeatureIndex(container: container, changes: store.changes())
        let before = await index.current()
        XCTAssertNil(before.closeness(a, b))

        var sound = [Float](repeating: 0, count: RekordboxSoundAnalysis.soundCount)
        sound[0] = 1
        let writes = [(a, sound), (b, sound.map { -$0 })].map { id, sound in
            RekordboxAnalysisWrite(rowID: id, part: .sound, value: RekordboxSoundAnalysis.pack(sound: sound), stamp: Data([1]))
        }
        try await store.applyRekordboxAnalysis(writes)
        var closeness: Float?
        for _ in 0 ..< 200 where closeness == nil {
            try await Task.sleep(for: .milliseconds(10))
            closeness = await index.current().closeness(a, b)
        }
        XCTAssertEqual(try XCTUnwrap(closeness), -1, accuracy: 0.001)
        await index.stop()
    }

    /// Better mixes spec § Tests: the list follows a selection without a wait.
    func testMatchesAreFast() async {
        let rows = (0 ..< 11000).map { number in
            LibraryRow(
                id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/\(number).mp3"), title: "\(number)", artist: "Artist",
                album: "", albumArtist: "", genre: "Techno", trackNumber: nil, duration: 400, fileSize: 1,
                bpm: 120 + Double(number % 16), musicalKey: nil, camelotKey: "\(number % 12 + 1)A", bitrate: 0,
                bitrateIsDerived: false, codec: "mp3", isAvailable: true, searchKey: "\(number)", tempoSpread: 0
            )
        }
        let beats = (0 ..< 500).map { RekordboxBeat(start: Double($0) * 0.8, bpm: 128, meter: "4/4", beat: 1) }
        let grid = MixGrid(segments: beats, duration: 400)
        var generator = SystemRandomNumberGenerator()
        let tracks = Dictionary(uniqueKeysWithValues: rows.prefix(2400).map { row in
            let sound = (0 ..< RekordboxSoundAnalysis.soundCount).map { _ in Float.random(in: -1 ... 1, using: &generator) }
            return (row.id, MixFeatures(sound: sound, grid: grid, phrases: nil, vocals: [VocalStretch(start: 0, end: 400)]))
        })
        let set = MixFeatureSet(tracks: tracks)
        let index = MixFeatureIndex(changes: AsyncStream { $0.finish() }) { set }
        _ = await index.current()

        var fastest = Duration.seconds(1)
        // The fastest of many: other tests run at the same time.
        for _ in 0 ..< 25 {
            let start = ContinuousClock.now
            let result = await index.matches(reference: rows[0], tempo: 126, rows: rows, settings: AutomixSettings())
            fastest = min(fastest, ContinuousClock.now - start)
            XCTAssertGreaterThan(result.matches.count, 1000)
            XCTAssertGreaterThan(result.matches.count(where: \.vocalsClash), 100)
        }
        if AmpXTestEnvironment.enforcesTimeBudgets {
            XCTAssertLessThan(fastest, .milliseconds(50))
        }
        await index.stop()
    }

    // MARK: - Vocals

    private func row(_ title: String, bpm: Double = 128) -> LibraryRow {
        LibraryRow(
            id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/\(title).mp3"), title: title, artist: "Artist",
            album: "", albumArtist: "", genre: "Techno", trackNumber: nil, duration: 375, fileSize: 1,
            bpm: bpm, musicalKey: nil, camelotKey: "8A", bitrate: 0, bitrateIsDerived: false, codec: "mp3", isAvailable: true,
            searchKey: title, tempoSpread: 0
        )
    }

    private func singing(_ stretch: ClosedRange<Double>?) -> MixFeatures {
        MixFeatures(
            sound: nil, grid: MixGrid(segments: [RekordboxBeat(start: 0, bpm: 128, meter: "4/4", beat: 1)], duration: 375),
            phrases: nil, vocals: stretch.map { [VocalStretch(start: $0.lowerBound, end: $0.upperBound)] }
        )
    }

    /// Better mixes spec § Clashes in the list.
    func testTagsAPairThatClashesEvenAfterMoving() {
        let reference = self.row("ref"), singer = self.row("singer"), silent = self.row("silent"), unknown = self.row("unknown")
        func clashing(_ stretch: ClosedRange<Double>?) -> [String] {
            let features = MixFeatureSet(tracks: [
                reference.id: self.singing(stretch), singer.id: self.singing(0 ... 60), silent.id: self.singing(300 ... 370),
            ])
            let result = MixesWell.matches(reference: reference, tempo: 128, rows: [singer, silent, unknown], features: features)
            XCTAssertEqual(
                result.matches.filter(\.vocalsClash).map(\.tags.last),
                result.matches.filter(\.vocalsClash).map { _ in "VOCALS" }
            )
            return result.matches.filter { $0.tags.contains("VOCALS") }.map(\.row.title)
        }
        XCTAssertEqual(clashing(0 ... 375), ["singer"])
        XCTAssertEqual(clashing(335 ... 350), [], "moving clears it")
        XCTAssertEqual(clashing(nil), [])
    }
}
