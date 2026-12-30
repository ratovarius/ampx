@testable import AmpX
import SwiftData
import XCTest

/// DJ mode spec Revision 2 § rekordbox phrases (import job).
final class RekordboxPhraseSyncTests: XCTestCase {
    private typealias T = LibraryTestSupport

    /// rekordbox's USBANLZ tree in memory: one folder per track with a DAT and an EXT, and a 2EX and 3EX when set.
    private final class FakeAnalysis: RekordboxAnalysisSource, @unchecked Sendable {
        private let lock = NSLock()
        private var files: [String: (data: Data, stamp: RekordboxFileStamp)] = [:]
        private var folderOrder: [URL] = []
        private var reads: [String: Int] = [:]
        private var unreadable: Set<String> = []
        private var closes = 0

        func add(
            folder name: String,
            trackPath: String,
            ext: Data,
            modified: TimeInterval = 100,
            firstBeat: (Double, Double, Int)? = (0.2, 128, 1)
        ) {
            self.lock.withLock {
                let folder = URL(fileURLWithPath: "/USBANLZ/\(name)", isDirectory: true)
                if !self.folderOrder.contains(folder) {
                    self.folderOrder.append(folder)
                }
                let stamp = RekordboxFileStamp(size: Int64(ext.count), modifiedAt: Date(timeIntervalSince1970: modified))
                let dat = ANLZTestData.dat(path: trackPath, firstBeat: firstBeat)
                self.files[folder.appendingPathComponent("ANLZ0000.DAT").path] = (dat, stamp)
                self.files[folder.appendingPathComponent("ANLZ0000.EXT").path] = (ext, stamp)
            }
        }

        /// Sets one more file of a track's folder; nil removes it.
        func set(folder name: String, extension kind: String, _ data: Data?, modified: TimeInterval = 100) {
            self.lock.withLock {
                self.files["/USBANLZ/\(name)/ANLZ0000.\(kind)"] = data.map {
                    ($0, RekordboxFileStamp(size: Int64($0.count), modifiedAt: Date(timeIntervalSince1970: modified)))
                }
            }
        }

        /// Files that exist but can't be read.
        func setUnreadable(_ kinds: Set<String>) {
            self.lock.withLock { self.unreadable = kinds }
        }

        var extReadCount: Int {
            self.readCount("EXT")
        }

        func readCount(_ kind: String) -> Int {
            self.lock.withLock { self.reads[kind, default: 0] }
        }

        var closeCount: Int {
            self.lock.withLock { self.closes }
        }

        func trackFolders() async throws -> [URL] {
            self.lock.withLock { self.folderOrder }
        }

        func read(_ url: URL) async throws -> Data {
            try self.lock.withLock {
                self.reads[url.pathExtension, default: 0] += 1
                guard !self.unreadable.contains(url.pathExtension),
                      let file = self.files[url.path] else { throw CocoaError(.fileNoSuchFile) }
                return file.data
            }
        }

        func stamp(_ url: URL) async throws -> RekordboxFileStamp {
            try self.lock.withLock {
                guard let file = self.files[url.path] else { throw CocoaError(.fileNoSuchFile) }
                return file.stamp
            }
        }

        func close() {
            self.lock.withLock { self.closes += 1 }
        }
    }

    private final class Access: @unchecked Sendable {
        var source: FakeAnalysis?
    }

    private var h: ScanHarness!
    private var analysis: FakeAnalysis!
    private var access: Access!
    private var sync: RekordboxPhraseSync!

    private var root: String {
        self.h.fileSystem.root.path
    }

    override func setUp() async throws {
        self.h = try await ScanHarness.make(self)
        self.analysis = FakeAnalysis()
        self.access = Access()
        self.access.source = self.analysis
        let access = self.access!
        self.sync = RekordboxPhraseSync(
            store: self.h.store, scanner: self.h.scanner, fileSystem: self.h.fileSystem, source: { access.source }
        )
    }

    override func tearDown() async throws {
        await self.sync.halt()
        await self.h.scanner.stop()
    }

    /// A row whose rekordbox grid starts at `firstBeat` (seconds, bpm, beat); nil leaves it without a grid.
    private func seed(_ path: String, firstBeat: (Double, Double, Int)? = (0.2, 128, 1)) throws -> UUID {
        let id = UUID()
        try T.seedTrack(self.h.container, id: id, rootID: self.h.rootID, path: path)
        if let (start, bpm, beat) = firstBeat {
            let context = ModelContext(self.h.container)
            let track = try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id })
            track.beatGrid = RekordboxBeatGrid.pack([RekordboxBeat(start: start, bpm: bpm, meter: "4/4", beat: beat)])
            try context.save()
        }
        return id
    }

    private func track(_ id: UUID) throws -> LibraryTrack {
        try XCTUnwrap(try ModelContext(self.h.container).fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id })
    }

    private func run() async {
        await self.sync.requestRun()
        await self.sync.waitUntilIdle()
    }

    private func ext(_ endBeat: Int) -> Data {
        ANLZTestData.ext(mood: 1, endBeat: endBeat, entries: [(1, 1), (785, 6)], masked: true)
    }

    func testImportsPhrasesForMatchedRows() async throws {
        let a = try self.seed("a.mp3"), b = try self.seed("Techno/b.mp3")
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: self.ext(836))
        self.analysis.add(folder: "P01/0002", trackPath: "?/b.mp3", ext: self.ext(500))
        self.analysis.add(folder: "P01/0003", trackPath: "?/c.mp3", ext: self.ext(10))

        await self.run()

        let phrasesA = try XCTUnwrap(try self.track(a).phrases.flatMap(RekordboxAnalysisFile.unpack))
        XCTAssertEqual(phrasesA.endBeat, 836)
        XCTAssertEqual(phrasesA.phrases.map(\.kind), [.intro, .outro])
        XCTAssertEqual(try self.track(b).phrases.flatMap(RekordboxAnalysisFile.unpack)?.endBeat, 500)
        XCTAssertNotNil(try self.track(a).phrasesStamp)
        XCTAssertEqual(self.analysis.closeCount, 1)
    }

    func testSkipsUnchangedStamp() async throws {
        _ = try self.seed("a.mp3")
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: self.ext(836))
        await self.run()
        XCTAssertEqual(self.analysis.extReadCount, 1)

        await self.run()
        XCTAssertEqual(self.analysis.extReadCount, 1, "unchanged EXT is not read again")

        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: self.ext(900), modified: 200)
        await self.run()
        XCTAssertEqual(self.analysis.extReadCount, 2)
    }

    func testDecodeFailureStoresNilWithStamp() async throws {
        let a = try self.seed("a.mp3")
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: Data("PMAI".utf8) + Data(count: 40))
        await self.run()
        XCTAssertNil(try self.track(a).phrases)
        XCTAssertNotNil(try self.track(a).phrasesStamp)
    }

    // MARK: - Another format

    private let versionOne = Data([1, 1, 0x44, 0x03, 1, 0, 1, 65, 0, 0, 0x11, 0x03, 2])

    /// The stamp a build without a format in it stores for an EXT last modified at 100.
    private func plainStamp(_ ext: Data) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(RekordboxFileStamp(size: Int64(ext.count), modifiedAt: Date(timeIntervalSince1970: 100)))
    }

    /// A row as an older build left it, and its EXT.
    private func seedVersionOne() throws -> (id: UUID, stamp: Data) {
        let id = try self.seed("a.mp3")
        let ext = ANLZTestData.ext(mood: 1, endBeat: 836, entries: [(1, 1), (65, 2), (785, 6)], masked: true)
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: ext)
        let stamp = try self.plainStamp(ext)
        let context = ModelContext(self.h.container)
        let track = try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id })
        (track.phrases, track.phrasesStamp) = (self.versionOne, stamp)
        try context.save()
        return (id, stamp)
    }

    func testUpgradesVersionOne() async throws {
        let (id, _) = try self.seedVersionOne()
        await self.run()
        let phrases = try XCTUnwrap(try self.track(id).phrases)
        XCTAssertEqual(phrases.first, 3)
        XCTAssertEqual(RekordboxAnalysisFile.unpack(phrases)?.phrases.map(\.kind), [.intro, .up, .outro])
        XCTAssertEqual(self.analysis.extReadCount, 1)

        await self.run()
        XCTAssertEqual(self.analysis.extReadCount, 1)
    }

    func testUpgradesVersionTwo() async throws {
        struct Stamp: Encodable {
            let file: RekordboxFileStamp
            let format: UInt8
        }
        let id = try self.seed("a.mp3")
        let ext = ANLZTestData.ext(mood: 1, endBeat: 836, entries: [(1, 1), (65, 2)], masked: true, fills: [0: 61])
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: ext)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let file = RekordboxFileStamp(size: Int64(ext.count), modifiedAt: Date(timeIntervalSince1970: 100))
        let context = ModelContext(self.h.container)
        let track = try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id })
        track.phrases = Data([2, 1, 0x44, 0x03, 1, 0, 1, 65, 0, 3])
        track.phrasesStamp = try encoder.encode(Stamp(file: file, format: 2))
        try context.save()

        await self.run()
        let phrases = try XCTUnwrap(try self.track(id).phrases)
        XCTAssertEqual(phrases.first, 3)
        XCTAssertEqual(RekordboxAnalysisFile.unpack(phrases)?.phrases.map(\.fillBeat), [61, nil])
    }

    func testKeepsVersionOneUntilReadAgain() async throws {
        let (id, stamp) = try self.seedVersionOne()
        self.access.source = nil
        await self.run()
        XCTAssertEqual(try self.track(id).phrases, self.versionOne)

        self.access.source = self.analysis
        self.analysis.setUnreadable(["EXT"])
        await self.run()
        XCTAssertEqual(self.analysis.extReadCount, 1)
        XCTAssertEqual(try self.track(id).phrases, self.versionOne)
        XCTAssertEqual(try self.track(id).phrasesStamp, stamp)
    }

    /// Older builds compare the whole stamp, so they read again what they can't unpack.
    func testStampDiffersFromOlderBuilds() async throws {
        let (id, stamp) = try self.seedVersionOne()
        await self.run()
        XCTAssertNotNil(try self.track(id).phrasesStamp)
        XCTAssertNotEqual(try self.track(id).phrasesStamp, stamp)
    }

    func testNoAccessDoesNothing() async throws {
        let a = try self.seed("a.mp3")
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: self.ext(836))
        self.access.source = nil
        await self.run()
        XCTAssertNil(try self.track(a).phrases)
        XCTAssertEqual(self.analysis.extReadCount, 0)
    }

    func testMatchesNFDAndHashPaths() async throws {
        let a = try self.seed("R\u{E9}mix #1.mp3")
        self.analysis.add(folder: "P01/0001", trackPath: "?/Re\u{301}mix #1.mp3", ext: self.ext(836))
        await self.run()
        XCTAssertNotNil(try self.track(a).phrases)
    }

    func testSameNameInTwoFoldersResolvedByFirstBeat() async throws {
        let techno = try self.seed("Techno/track.mp3", firstBeat: (0.2, 128, 1))
        let house = try self.seed("House/track.mp3", firstBeat: (1.5, 122, 1))
        self.analysis.add(folder: "P01/0001", trackPath: "?/track.mp3", ext: self.ext(836), firstBeat: (1.5, 122, 1))
        self.analysis.add(folder: "P01/0002", trackPath: "?/track.mp3", ext: self.ext(500), firstBeat: (0.2, 128, 1))
        await self.run()
        XCTAssertEqual(try self.track(techno).phrases.flatMap(RekordboxAnalysisFile.unpack)?.endBeat, 500)
        XCTAssertEqual(try self.track(house).phrases.flatMap(RekordboxAnalysisFile.unpack)?.endBeat, 836)
    }

    func testIdenticalCopiesAreSkipped() async throws {
        let first = try self.seed("Techno/track.mp3")
        let second = try self.seed("Copies/track.mp3")
        self.analysis.add(folder: "P01/0001", trackPath: "?/track.mp3", ext: self.ext(836))
        self.analysis.add(folder: "P01/0002", trackPath: "?/track.mp3", ext: self.ext(836))
        await self.run()
        XCTAssertNil(try self.track(first).phrases, "ambiguous: never guessed")
        XCTAssertNil(try self.track(second).phrases)
    }

    func testFirstBeatMustAgree() async throws {
        let a = try self.seed("a.mp3", firstBeat: (0.2, 128, 1))
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: self.ext(836), firstBeat: (0.9, 128, 1))
        await self.run()
        XCTAssertNil(try self.track(a).phrases, "same name, different grid: another file")
    }

    func testRowWithoutGridMatchesUniqueName() async throws {
        let a = try self.seed("a.mp3", firstBeat: nil)
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: self.ext(836))
        await self.run()
        XCTAssertNotNil(try self.track(a).phrases)
    }

    func testRequestsCoalesce() async throws {
        _ = try self.seed("a.mp3")
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: self.ext(836))
        for _ in 0 ..< 3 {
            await self.sync.requestRun()
        }
        await self.sync.waitUntilIdle()
        XCTAssertLessThanOrEqual(self.analysis.closeCount, 2, "one run plus at most one follow-up")
        XCTAssertGreaterThanOrEqual(self.analysis.closeCount, 1)
    }

    func testRunsAfterRekordboxImport() async throws {
        _ = try self.seed("a.mp3")
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: self.ext(836))
        let rekordbox = RekordboxSync(store: self.h.store, scanner: self.h.scanner, fileSystem: self.h.fileSystem)
        let sync = try XCTUnwrap(self.sync)
        await rekordbox.setOnImported { await sync.requestRun() }
        await rekordbox.start()
        await self.h.fileSystem.setTopLevel(
            self.root + "/collection.xml", data: RekordboxXML.make([.init(path: self.root + "/a.mp3")]), modified: 100
        )

        await rekordbox.requestCheck(rootID: self.h.rootID)
        await rekordbox.waitUntilIdle()
        for _ in 0 ..< 200 where self.analysis.closeCount == 0 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        await self.sync.waitUntilIdle()
        XCTAssertEqual(self.analysis.closeCount, 1)
        await rekordbox.stop()
    }

    // MARK: - Vocals and sound (better mixes spec § Data)

    private let vocalBytes = [UInt8](repeating: 3, count: 200)
    private let sound = (0 ..< 64).map(Double.init)

    /// A row and its folder with all three files.
    private func seedWithSound() throws -> UUID {
        let id = try self.seed("a.mp3")
        self.analysis.add(folder: "P01/0001", trackPath: "?/a.mp3", ext: self.ext(836))
        self.analysis.set(folder: "P01/0001", extension: "2EX", ANLZTestData.ex2(vocals: self.vocalBytes))
        self.analysis.set(folder: "P01/0001", extension: "3EX", ANLZTestData.ex3(d6: self.sound))
        return id
    }

    private func vocals(_ id: UUID) throws -> [VocalStretch]? {
        try self.track(id).vocals.flatMap(RekordboxSoundAnalysis.unpackVocals)
    }

    private func readCounts() -> [Int] {
        ["EXT", "2EX", "3EX"].map(self.analysis.readCount)
    }

    func testImportsVocalsAndSound() async throws {
        let a = try self.seedWithSound()
        await self.run()
        let vocals = try XCTUnwrap(try self.vocals(a))
        XCTAssertEqual(vocals.count, 1)
        XCTAssertEqual(vocals[0].end, 200 * 1024 / 22050, accuracy: 1e-4)
        XCTAssertEqual(try self.track(a).sound.flatMap(RekordboxSoundAnalysis.unpackSound), self.sound.map(Float.init))
        XCTAssertNotNil(try self.track(a).phrases)
    }

    func testRowsWithPhrasesGetTheNewParts() async throws {
        let a = try self.seedWithSound()
        let ex2 = ANLZTestData.ex2(vocals: self.vocalBytes)
        self.analysis.set(folder: "P01/0001", extension: "2EX", nil)
        self.analysis.set(folder: "P01/0001", extension: "3EX", nil)
        await self.run()
        XCTAssertNil(try self.track(a).vocalsStamp)

        self.analysis.set(folder: "P01/0001", extension: "2EX", ex2)
        self.analysis.set(folder: "P01/0001", extension: "3EX", ANLZTestData.ex3(d6: self.sound))
        await self.run()
        XCTAssertNotNil(try self.track(a).vocals)
        XCTAssertNotNil(try self.track(a).sound)
        XCTAssertEqual(self.readCounts(), [1, 1, 1])
    }

    func testOnlyChangedFilesAreRead() async throws {
        let a = try self.seedWithSound()
        await self.run()
        await self.run()
        XCTAssertEqual(self.readCounts(), [1, 1, 1])

        self.analysis.set(
            folder: "P01/0001", extension: "2EX", ANLZTestData.ex2(vocals: [UInt8](repeating: 0, count: 200)), modified: 200
        )
        await self.run()
        XCTAssertEqual(self.readCounts(), [1, 2, 1])
        XCTAssertEqual(try self.vocals(a), [])
    }

    func testMissingOrUnreadableFileKeepsData() async throws {
        let a = try self.seedWithSound()
        await self.run()
        let stored = try self.track(a), vocals = stored.vocals, stamp = stored.vocalsStamp, sound = stored.sound

        self.analysis.set(folder: "P01/0001", extension: "3EX", nil)
        self.analysis.set(
            folder: "P01/0001", extension: "2EX", ANLZTestData.ex2(vocals: [UInt8](repeating: 0, count: 200)), modified: 200
        )
        self.analysis.setUnreadable(["2EX"])
        await self.run()
        XCTAssertEqual(try self.track(a).vocals, vocals)
        XCTAssertEqual(try self.track(a).vocalsStamp, stamp)
        XCTAssertEqual(try self.track(a).sound, sound)

        self.analysis.setUnreadable([])
        await self.run()
        XCTAssertEqual(try self.vocals(a), [], "read once it is back")
    }

    /// rekordbox may still be writing it.
    func testCutShortFileKeepsData() async throws {
        let a = try self.seedWithSound()
        await self.run()
        let before = try self.track(a), vocals = before.vocals, sound = before.sound, stamps = [before.vocalsStamp, before.soundStamp]
        self.analysis.set(folder: "P01/0001", extension: "2EX", ANLZTestData.ex2(vocals: self.vocalBytes, count: 300), modified: 200)
        self.analysis.set(folder: "P01/0001", extension: "3EX", ANLZTestData.ex3(d6: self.sound).dropLast(20), modified: 200)
        await self.run()
        XCTAssertNotNil(vocals)
        XCTAssertNotNil(sound)
        XCTAssertEqual(try self.track(a).vocals, vocals)
        XCTAssertEqual(try self.track(a).sound, sound)
        XCTAssertEqual(try [self.track(a).vocalsStamp, self.track(a).soundStamp], stamps, "tried again")

        self.analysis.set(
            folder: "P01/0001", extension: "2EX", ANLZTestData.ex2(vocals: [UInt8](repeating: 0, count: 200)), modified: 300
        )
        await self.run()
        XCTAssertEqual(try self.vocals(a), [])
    }

    func testDamagedFileLeavesOnlyItsPartEmpty() async throws {
        let a = try self.seedWithSound()
        self.analysis.set(folder: "P01/0001", extension: "2EX", ANLZTestData.ex2(vocals: self.vocalBytes, count: 300))
        await self.run()
        XCTAssertNil(try self.track(a).vocals)
        XCTAssertNotNil(try self.track(a).vocalsStamp)
        XCTAssertNotNil(try self.track(a).sound)
        XCTAssertNotNil(try self.track(a).phrases)
    }

    func testMixDataChangedIsPublishedOnce() async throws {
        _ = try self.seedWithSound()
        let changes = await self.h.store.changes()
        await self.run()
        await self.run()
        // Marks the end of the stream's changes.
        let token = try await self.h.store.beginRekordboxSync(rootID: self.h.rootID)
        try await self.h.store.recordUnreadExport(
            fileName: "a.xml", stamp: RekordboxFileStamp(size: 1, modifiedAt: .distantPast), report: RekordboxSyncReport(), token: token
        )
        var seen: [LibraryChange] = []
        for await change in changes {
            seen.append(change)
            if change == .rekordboxSourcesChanged {
                break
            }
        }
        XCTAssertEqual(seen, [.rowsChanged(rootID: self.h.rootID), .mixDataChanged, .rekordboxSourcesChanged])
    }
}
