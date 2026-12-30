@testable import AmpX
import SwiftData
import Synchronization
import XCTest

/// Discovery, checks and turn-taking (rekordbox sync spec § Discovery, § `RekordboxSync`, § Error handling).
final class RekordboxSyncTests: XCTestCase {
    private typealias T = LibraryTestSupport

    private var h: ScanHarness!
    private var sync: RekordboxSync!
    private var root: String {
        self.h.fileSystem.root.path
    }

    override func setUp() async throws {
        self.h = try await ScanHarness.make(self)
        self.sync = RekordboxSync(store: self.h.store, scanner: self.h.scanner, fileSystem: self.h.fileSystem)
        await self.sync.start()
    }

    override func tearDown() async throws {
        await self.sync.stop()
        await self.h.scanner.stop()
    }

    // MARK: - Helpers

    private func seed(_ paths: [String], rootID: UUID? = nil) throws -> [UUID] {
        try paths.map { path in
            let id = UUID()
            try T.seedTrack(self.h.container, id: id, rootID: rootID ?? self.h.rootID, path: path)
            return id
        }
    }

    private func export(
        _ entries: [RekordboxXML.Entry],
        name: String = "collection.xml",
        modified: TimeInterval = 100,
        in root: String? = nil
    ) async {
        await self.h.fileSystem.setTopLevel((root ?? self.root) + "/" + name, data: RekordboxXML.make(entries), modified: modified)
    }

    private func check(_ rootID: UUID? = nil, force: Bool = false) async {
        await self.sync.requestCheck(rootID: rootID ?? self.h.rootID, force: force)
        await self.sync.waitUntilIdle()
    }

    private func track(_ id: UUID) throws -> LibraryTrack {
        try XCTUnwrap(try ModelContext(self.h.container).fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id })
    }

    private func sources() async throws -> [RekordboxSourceSnapshot] {
        try await self.h.store.rekordboxSources()
    }

    private func eventually(
        _ condition: @escaping () async throws -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async rethrows {
        for _ in 0 ..< 200 {
            if try await condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("condition not met", file: file, line: line)
    }

    // MARK: - Discovery

    func testNoXmlDoesNothingAndStaysHidden() async throws {
        _ = try self.seed(["a.mp3"])
        await self.check()
        let sources = try await self.sources()
        XCTAssertTrue(sources.isEmpty)
        let state = await self.sync.state()
        XCTAssertEqual(state.status, .hidden)
        let reads = await self.h.fileSystem.fullReads
        XCTAssertEqual(reads, 0)
    }

    func testNonRekordboxXmlIgnored() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.h.fileSystem.setTopLevel(
            self.root + "/Library.xml", data: RekordboxXML.make([.init(path: self.root + "/a.mp3")], product: "Other"), modified: 1
        )
        await self.check()
        XCTAssertNil(try self.track(ids[0]).bpm)
        let sources = try await self.sources()
        XCTAssertTrue(sources.isEmpty)
    }

    func testXmlInSubfolderIgnored() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3")], name: "sub/collection.xml")
        await self.check()
        XCTAssertNil(try self.track(ids[0]).bpm)
    }

    func testNewestExportChosen() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 110)], name: "old.xml", modified: 100)
        await self.export([.init(path: self.root + "/a.mp3", bpm: 128)], name: "new.xml", modified: 200)
        await self.check()
        XCTAssertEqual(try self.track(ids[0]).bpm, 128)
        let sources = try await self.sources()
        XCTAssertEqual(sources.map(\.fileName), ["new.xml"])
    }

    /// `collection.xml` stays beside the `rekordbox.xml` that rekordbox saves on quitting.
    func testAnOlderExportNeverReplacesANewerOne() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 128)], name: "rekordbox.xml", modified: 200)
        await self.export([.init(path: self.root + "/a.mp3", bpm: 110)], name: "collection.xml", modified: 100)
        await self.check()
        await self.h.fileSystem.removeTopLevel(self.root + "/rekordbox.xml")
        await self.check()
        await self.check(force: true)
        XCTAssertEqual(try self.track(ids[0]).bpm, 128)
        let sources = try await self.sources()
        XCTAssertEqual(sources.map(\.fileName), ["rekordbox.xml"])
        XCTAssertEqual(sources.map(\.isPresent), [true])
    }

    func testARelocatedFolderReadsAnOlderExport() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 128)], modified: 200)
        await self.check()
        let folder = try T.temporaryDirectory(self)
        try await self.h.store.relocateRoot(id: self.h.rootID, to: folder)
        await self.export([.init(path: folder.path + "/a.mp3", bpm: 110)], modified: 100, in: folder.path)
        await self.check()
        XCTAssertEqual(try self.track(ids[0]).bpm, 110)
    }

    func testAddingRootImports() async throws {
        await self.h.fileSystem.set("a.mp3", stat: T.stat(100, 1), fingerprint: Data([1]))
        await self.export([.init(path: self.root + "/a.mp3", bpm: 126, key: "Fm")])

        await self.h.scanner.requestScan(rootID: self.h.rootID)

        try await self.eventually {
            let rows = try ModelContext(self.h.container).fetch(FetchDescriptor<LibraryTrack>())
            return rows.first?.bpm == 126
        }
        await self.sync.waitUntilIdle()
        let track = try XCTUnwrap(try ModelContext(self.h.container).fetch(FetchDescriptor<LibraryTrack>()).first)
        XCTAssertEqual(track.camelotKey, "4A")
        XCTAssertEqual(track.analysisSource, .rekordbox)
        let sources = try await self.sources()
        XCTAssertEqual(sources.first?.isPresent, true)
        let state = await self.sync.state()
        XCTAssertEqual(state.status, .idle(lastSync: T.fixedDate))
    }

    // MARK: - Stamps

    func testUnchangedStampSkipsParse() async throws {
        _ = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3")])
        await self.check()
        await self.check()
        let reads = await self.h.fileSystem.fullReads
        XCTAssertEqual(reads, 1)
    }

    func testChangedStampReimportsAfterScan() async throws {
        await self.h.fileSystem.set("a.mp3", stat: T.stat(100, 1), fingerprint: Data([1]))
        await self.export([.init(path: self.root + "/a.mp3", bpm: 120)], modified: 100)
        await self.h.scanner.requestScan(rootID: self.h.rootID)
        try await self.eventually { try ModelContext(self.h.container).fetch(FetchDescriptor<LibraryTrack>()).first?.bpm == 120 }

        await self.export([.init(path: self.root + "/a.mp3", bpm: 131)], modified: 200)
        await self.h.scanner.requestScan(rootID: self.h.rootID)

        try await self.eventually { try ModelContext(self.h.container).fetch(FetchDescriptor<LibraryTrack>()).first?.bpm == 131 }
    }

    func testForceReimportsUnchangedFile() async throws {
        _ = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3")])
        await self.check()
        await self.check(force: true)
        let reads = await self.h.fileSystem.fullReads
        XCTAssertEqual(reads, 2)
        let sources = try await self.sources()
        XCTAssertEqual(sources.first?.lastReport?.matched, 1)
        XCTAssertEqual(sources.first?.lastReport?.updated, 0)
    }

    func testExportDisappearsSilently() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 126)])
        await self.check()
        await self.h.fileSystem.removeTopLevel(self.root + "/collection.xml")
        await self.check()

        let sources = try await self.sources()
        XCTAssertEqual(sources.first?.isPresent, false)
        XCTAssertEqual(try self.track(ids[0]).bpm, 126)
        let state = await self.sync.state()
        XCTAssertEqual(state.status, .hidden)
    }

    func testUnreadableExportIsSilent() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 126)])
        await self.h.fileSystem.setUnreadable(self.root + "/collection.xml")
        await self.check()
        XCTAssertNil(try self.track(ids[0]).bpm)
        let state = await self.sync.state()
        XCTAssertEqual(state.status, .hidden)
    }

    // MARK: - Failures

    func testTruncatedThenCompleteFileSyncs() async throws {
        let ids = try self.seed(["a.mp3"])
        let full = RekordboxXML.make([.init(path: self.root + "/a.mp3", bpm: 126)])
        await self.h.fileSystem.setTopLevel(self.root + "/collection.xml", data: full.prefix(full.count - 40), modified: 100)
        await self.check()
        XCTAssertNil(try self.track(ids[0]).bpm)
        var state = await self.sync.state()
        XCTAssertEqual(state.status, .hidden)

        await self.h.fileSystem.setTopLevel(self.root + "/collection.xml", data: full, modified: 101)
        await self.check()
        XCTAssertEqual(try self.track(ids[0]).bpm, 126)
        state = await self.sync.state()
        XCTAssertEqual(state.status, .idle(lastSync: T.fixedDate))
    }

    func testRepeatedParseFailureChangesNoState() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.h.fileSystem.setTopLevel(
            self.root + "/collection.xml",
            data: Data("<DJ_PLAYLISTS><PRODUCT Name=\"rekordbox\"/>".utf8),
            modified: 100
        )
        await self.check()
        await self.check()
        XCTAssertNil(try self.track(ids[0]).bpm)
        let sources = try await self.sources()
        XCTAssertTrue(sources.isEmpty)
        let state = await self.sync.state()
        XCTAssertEqual(state.status, .hidden)
    }

    func testZeroMatchesStoresReportSilently() async throws {
        _ = try self.seed(["a.mp3"])
        await self.export([.init(path: "/Elsewhere/z.mp3")])
        await self.check()
        let sources = try await self.sources()
        XCTAssertEqual(sources.first?.lastReport?.matched, 0)
        XCTAssertEqual(sources.first?.lastReport?.unmatched, ["/Elsewhere/z.mp3"])
        let state = await self.sync.state()
        XCTAssertEqual(state.status, .hidden, "an export that matches nothing shows nothing")
        let reads = await self.h.fileSystem.fullReads
        await self.check()
        let readsAfter = await self.h.fileSystem.fullReads
        XCTAssertEqual(reads, readsAfter, "an unmatched export is not re-read while unchanged")
    }

    // MARK: - Several roots

    private func addSecondRoot() async throws -> (id: UUID, path: String) {
        let url = try T.temporaryDirectory(self)
        let id = try await self.h.store.addRoot(url: url)
        return (id, url.standardizedFileURL.resolvingSymlinksInPath().path)
    }

    func testChecksRunOldestExportFirst() async throws {
        let second = try await self.addSecondRoot()
        let ids = try self.seed(["a.mp3"])
        // Both exports list the first root's track; the second root's export is newer and must win.
        await self.export([.init(path: self.root + "/a.mp3", bpm: 110)], modified: 100)
        await self.export([.init(path: self.root + "/a.mp3", bpm: 128)], modified: 200, in: second.path)
        await self.sync.requestCheck(rootID: second.id)
        await self.sync.requestCheck(rootID: self.h.rootID)
        await self.sync.waitUntilIdle()
        XCTAssertEqual(try self.track(ids[0]).bpm, 128)
    }

    func testRemovingRootDuringCheckWritesNothing() async throws {
        _ = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 126)])
        let gate = await self.h.fileSystem.blockNextRead()
        let rootID = self.h.rootID
        let sync = try XCTUnwrap(self.sync)
        let check = Task { await sync.requestCheck(rootID: rootID) }
        await gate.started.wait()
        try await self.h.store.removeRoot(id: rootID)
        await gate.release.open()
        await check.value
        await sync.waitUntilIdle()
        let sources = try await self.sources()
        XCTAssertTrue(sources.isEmpty)
    }

    func testOtherRootCheckSurvivesRemoval() async throws {
        let second = try await self.addSecondRoot()
        let otherIDs = try self.seed(["b.mp3"], rootID: second.id)
        _ = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 126)], modified: 100)
        await self.export([.init(path: second.path + "/b.mp3", bpm: 99)], modified: 200, in: second.path)
        let gate = await self.h.fileSystem.blockNextRead() // the older export (first root) is read first
        let sync = try XCTUnwrap(self.sync)
        let (first, other) = (self.h.rootID, second.id)
        let check = Task {
            await sync.requestCheck(rootID: first)
            await sync.requestCheck(rootID: other)
        }
        await gate.started.wait()
        try await self.h.store.removeRoot(id: first)
        await gate.release.open()
        await check.value
        await sync.waitUntilIdle()
        XCTAssertEqual(try self.track(otherIDs[0]).bpm, 99)
    }

    // MARK: - Lifecycle

    func testStopWaitsForRunningJob() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 126)])
        let gate = await self.h.fileSystem.blockNextRead()
        let sync = try XCTUnwrap(self.sync)
        let rootID = self.h.rootID
        Task { await sync.requestCheck(rootID: rootID) }
        await gate.started.wait()
        let log = EventLog()
        let stop = Task {
            await sync.stop()
            log.append("stopped")
        }
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        XCTAssertEqual(log.events, [])
        await gate.release.open()
        await stop.value
        XCTAssertEqual(log.events, ["stopped"])
        XCTAssertNil(try self.track(ids[0]).bpm, "a stopped sync writes nothing")
    }

    func testStatesStream() async throws {
        _ = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 126)])
        var states = await self.sync.states().makeAsyncIterator()
        let first = await states.next()
        XCTAssertEqual(first?.status, .hidden)
        await self.check()
        var seen: [RekordboxSyncStatus] = []
        while let state = await states.next() {
            seen.append(state.status)
            if case .idle = state.status {
                break
            }
        }
        XCTAssertEqual(seen, [.syncing, .idle(lastSync: T.fixedDate)])
    }

    // MARK: - Final review fixes

    func testFailedFirstExportNeverShowsSyncing() async throws {
        _ = try self.seed(["a.mp3"])
        let full = RekordboxXML.make([.init(path: self.root + "/a.mp3", bpm: 126)])
        await self.h.fileSystem.setTopLevel(self.root + "/collection.xml", data: full.prefix(full.count - 40), modified: 100)
        let log = EventLog()
        let states = await self.sync.states()
        let watcher = Task {
            for await state in states {
                log.append(String(describing: state.status))
            }
        }
        await self.check()
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        watcher.cancel()
        XCTAssertFalse(log.events.contains(String(describing: RekordboxSyncStatus.syncing)), "\(log.events)")
    }

    func testStopBeforeTokenWritesNothing() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 126)])
        let gate = await self.h.fileSystem.blockNextPrefixRead()
        let sync = try XCTUnwrap(self.sync)
        let rootID = self.h.rootID
        let check = Task { await sync.requestCheck(rootID: rootID) }
        await gate.started.wait()
        let stop = Task { await sync.stop() }
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        await gate.release.open()
        await check.value
        await stop.value
        XCTAssertNil(try self.track(ids[0]).bpm, "a check halted before its token writes nothing")
        let sources = try await self.sources()
        XCTAssertTrue(sources.isEmpty)
    }

    func testRelocateBeforeTokenWritesNothing() async throws {
        let ids = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 126)])
        let gate = await self.h.fileSystem.blockNextPrefixRead()
        let sync = try XCTUnwrap(self.sync)
        let rootID = self.h.rootID
        let check = Task { await sync.requestCheck(rootID: rootID) }
        await gate.started.wait()
        try await self.h.store.relocateRoot(id: rootID, to: T.temporaryDirectory(self))
        await gate.release.open()
        await check.value
        await sync.waitUntilIdle()
        XCTAssertNil(try self.track(ids[0]).bpm)
        let sources = try await self.sources()
        XCTAssertTrue(sources.isEmpty)
    }

    func testRootAddedAfterImportReceivesUnchangedExport() async throws {
        _ = try self.seed(["a.mp3"])
        let second = try await self.addSecondRoot()
        // The export lists a track under the second root, which has no rows yet: unmatched.
        await self.export([.init(path: self.root + "/a.mp3", bpm: 120), .init(path: second.path + "/b.mp3", bpm: 99)])
        await self.check()
        let otherIDs = try self.seed(["b.mp3"], rootID: second.id)
        XCTAssertNil(try self.track(otherIDs[0]).bpm)

        // The second root's first scan after being added re-checks the unchanged export.
        await self.sync.rootAdded(second.id)
        await self.h.scanner.requestScan(rootID: second.id)

        try await self.eventually { try self.track(otherIDs[0]).bpm == 99 }
    }

    // MARK: - Direct (direct sync spec)

    /// What rekordbox's database holds, or why it can't be read. `gate` holds the next read.
    private final class Rekordbox: Sendable {
        struct State {
            var tracks: [RekordboxTrack]? = []
            var error: RekordboxDatabaseError?
            var reads = 0
            var gate: (started: TestBarrier, release: TestBarrier)?
            var imports = 0
        }

        let state = Mutex(State())

        func hold() -> (started: TestBarrier, release: TestBarrier) {
            let gate = (TestBarrier(), TestBarrier())
            self.state.withLock { $0.gate = gate }
            return gate
        }

        @Sendable func read() async throws -> RekordboxCollection? {
            let gate = self.state.withLock { state in
                state.reads += 1
                defer { state.gate = nil }
                return state.gate
            }
            if let gate {
                await gate.started.open()
                await gate.release.wait()
            }
            let (tracks, error) = self.state.withLock { ($0.tracks, $0.error) }
            if let error {
                throw error
            }
            return tracks.map { RekordboxCollection(productVersion: nil, tracks: $0, droppedWithoutLocation: 0) }
        }
    }

    private func direct(_ path: String, bpm: Double) -> RekordboxTrack {
        RekordboxTrack(
            path: path, size: nil, duration: nil, bpm: bpm, tonality: "Am", rating: 5, playCount: 0, label: nil, remixer: nil,
            composer: nil, grouping: nil, mix: nil, beatGrid: []
        )
    }

    private func makeDirectSync(readsExport: @escaping @Sendable (RekordboxFileStamp) async -> Bool = { _ in false }) async -> Rekordbox {
        await self.sync.stop()
        let rekordbox = Rekordbox()
        self.sync = RekordboxSync(
            store: self.h.store, scanner: self.h.scanner, fileSystem: self.h.fileSystem,
            readsExport: readsExport, directCollection: rekordbox.read
        )
        await self.sync.setOnImported { rekordbox.state.withLock { $0.imports += 1 } }
        await self.sync.start()
        return rekordbox
    }

    private func readDirectly() async {
        await self.sync.requestDirect()
        await self.sync.waitUntilIdle()
    }

    func testDirectImportWritesTheRows() async throws {
        let rekordbox = await self.makeDirectSync()
        let second = try await self.addSecondRoot()
        let ids = try self.seed(["a.mp3"]) + self.seed(["b.mp3"], rootID: second.id)
        let tracks = [self.direct(self.root + "/a.mp3", bpm: 126), self.direct(second.path + "/b.mp3", bpm: 99)]
        rekordbox.state.withLock { $0.tracks = tracks }
        await self.readDirectly()
        XCTAssertEqual(try ids.map { try self.track($0).bpm }, [126, 99])
        XCTAssertEqual(try ids.map { try self.track($0).rating }, [0, 0])
        XCTAssertEqual(rekordbox.state.withLock { $0.imports }, 1)
        let report = await self.sync.state().direct
        XCTAssertEqual(report?.fileName, "rekordbox")
        XCTAssertEqual(report?.matched, 2)
    }

    func testDirectImportWithoutChangesIsQuiet() async throws {
        let rekordbox = await self.makeDirectSync()
        _ = try self.seed(["a.mp3"])
        let track = self.direct(self.root + "/a.mp3", bpm: 126)
        rekordbox.state.withLock { $0.tracks = [track] }
        await self.readDirectly()
        let states = await self.sync.states()
        let seen = Task { await states.reduce(into: []) { $0.append($1.status) } }
        await self.readDirectly()
        await self.sync.stop()
        seen.cancel()
        let statuses = await seen.value
        XCTAssertFalse(statuses.contains(.syncing))
        let updated = await self.sync.state().direct?.updated
        XCTAssertEqual(updated, 1, "each import is followed by a read that changes nothing")
        XCTAssertEqual(rekordbox.state.withLock { $0.imports }, 1)
        XCTAssertEqual(rekordbox.state.withLock { $0.reads }, 2)
    }

    func testRefusedExportChangesNothing() async throws {
        let isActive = Mutex(false)
        _ = await self.makeDirectSync { _ in !isActive.withLock { $0 } }
        let id = try self.seed(["a.mp3"])[0]
        await self.export([.init(path: self.root + "/a.mp3", bpm: 110)], modified: 100)
        await self.check()
        let before = try await self.sources()
        isActive.withLock { $0 = true }
        await self.export([.init(path: self.root + "/a.mp3", bpm: 128)], modified: 200)
        await self.check(force: true)
        XCTAssertEqual(try self.track(id).bpm, 110)
        let after = try await self.sources()
        XCTAssertEqual(after, before)
        XCTAssertEqual(after.map(\.isPresent), [true])
    }

    /// Its folder is one that uses `AmpX for rekordbox.xml`, although the export itself is not read.
    func testFolderWithAnExportTakesPart() async throws {
        let rekordbox = await self.makeDirectSync()
        let id = try self.seed(["a.mp3"])[0]
        let track = self.direct(self.root + "/a.mp3", bpm: 126)
        await self.export([.init(path: self.root + "/a.mp3", bpm: 110)])
        await self.readDirectly()
        let unmatched = try await self.h.store.rekordboxPending(rootID: self.h.rootID)
        XCTAssertNil(unmatched)
        rekordbox.state.withLock { $0.tracks = [track] }
        await self.readDirectly()
        let pending = try await self.h.store.rekordboxPending(rootID: self.h.rootID)
        XCTAssertEqual(pending, [])
        XCTAssertEqual(try self.track(id).bpm, 126)
        let reads = await self.h.fileSystem.fullReads
        XCTAssertEqual(reads, 0)
        let sources = try await self.sources()
        let source = try XCTUnwrap(sources.first)
        XCTAssertNil(source.lastImportAt, "it was never read")
    }

    func testRelocatedFolderStillTakesPart() async throws {
        let isActive = Mutex(false)
        let rekordbox = await self.makeDirectSync { _ in !isActive.withLock { $0 } }
        _ = try self.seed(["a.mp3"])
        await self.export([.init(path: self.root + "/a.mp3", bpm: 110)])
        await self.check()
        let imported = try await self.sources().first?.lastImportAt
        XCTAssertNotNil(imported)

        isActive.withLock { $0 = true }
        let folder = try T.temporaryDirectory(self).resolvingSymlinksInPath()
        try await self.h.store.relocateRoot(id: self.h.rootID, to: folder)
        await self.export([.init(path: folder.path + "/a.mp3", bpm: 110)], in: folder.path)
        let track = self.direct(folder.path + "/a.mp3", bpm: 126)
        rekordbox.state.withLock { $0.tracks = [track] }
        await self.readDirectly()
        let pending = try await self.h.store.rekordboxPending(rootID: self.h.rootID)
        XCTAssertEqual(pending, [])
        let after = try await self.sources().first?.lastImportAt
        XCTAssertEqual(after, imported)
    }

    /// An export from before the last direct read must not bring old data or stars back.
    func testNewerExportIsReadAfterTheDirectSyncEnds() async throws {
        let isActive = Mutex(true)
        let rekordbox = await self.makeDirectSync {
            !isActive.withLock { $0 } && $0.modifiedAt > Date(timeIntervalSince1970: 500)
        }
        let id = try self.seed(["a.mp3"])[0]
        let track = self.direct(self.root + "/a.mp3", bpm: 126)
        rekordbox.state.withLock { $0.tracks = [track] }
        await self.readDirectly()
        isActive.withLock { $0 = false }
        await self.sync.endDirect()
        let report = await self.sync.state().direct
        XCTAssertNil(report)

        await self.export([.init(path: self.root + "/a.mp3", bpm: 110)], modified: 400)
        await self.check(force: true)
        XCTAssertEqual(try self.track(id).bpm, 126)
        await self.export([.init(path: self.root + "/a.mp3", bpm: 128)], modified: 600)
        await self.check(force: true)
        XCTAssertEqual(try self.track(id).bpm, 128)
    }

    func testFolderRemovedDuringADirectImport() async throws {
        let rekordbox = await self.makeDirectSync()
        let second = try await self.addSecondRoot()
        let id = try self.seed(["a.mp3"])[0]
        let track = self.direct(self.root + "/a.mp3", bpm: 126)
        rekordbox.state.withLock { $0.tracks = [track] }
        let gate = rekordbox.hold()
        await self.sync.requestDirect()
        await gate.started.wait()
        try await self.h.store.removeRoot(id: second.id)
        await gate.release.open()
        await self.sync.waitUntilIdle()
        XCTAssertEqual(try self.track(id).bpm, 126)
        XCTAssertEqual(rekordbox.state.withLock { $0.reads }, 2)
    }

    func testTurningOffDuringADirectImportWritesNothing() async throws {
        let rekordbox = await self.makeDirectSync()
        let id = try self.seed(["a.mp3"])[0]
        let track = self.direct(self.root + "/a.mp3", bpm: 126)
        rekordbox.state.withLock { $0.tracks = [track] }
        let gate = rekordbox.hold()
        await self.sync.requestDirect()
        await gate.started.wait()
        await self.sync.endDirect()
        await gate.release.open()
        await self.sync.waitUntilIdle()
        XCTAssertNil(try self.track(id).bpm)
        let report = await self.sync.state().direct
        XCTAssertNil(report)
    }

    func testStopDuringADirectImport() async throws {
        let rekordbox = await self.makeDirectSync()
        let id = try self.seed(["a.mp3"])[0]
        let track = self.direct(self.root + "/a.mp3", bpm: 126)
        rekordbox.state.withLock { $0.tracks = [track] }
        let gate = rekordbox.hold()
        await self.sync.requestDirect()
        await gate.started.wait()
        await self.sync.halt()
        await gate.release.open()
        await self.sync.stop()
        XCTAssertNil(try self.track(id).bpm)
        XCTAssertEqual(rekordbox.state.withLock { $0.reads }, 1)
    }

    func testFailedDirectReadKeepsTheLibrary() async throws {
        let rekordbox = await self.makeDirectSync()
        let id = try self.seed(["a.mp3"])[0]
        let track = self.direct(self.root + "/a.mp3", bpm: 126)
        rekordbox.state.withLock { $0.tracks = [track] }
        await self.readDirectly()
        rekordbox.state.withLock { $0.error = .inUse }
        await self.readDirectly()
        XCTAssertEqual(try self.track(id).bpm, 126)
        let report = await self.sync.state().direct
        XCTAssertEqual(report?.matched, 1, "the last report stays")
        rekordbox.state.withLock { state in
            state.error = nil
            state.tracks = nil // the sync is off
        }
        await self.readDirectly()
        XCTAssertEqual(try self.track(id).bpm, 126)
    }
}
