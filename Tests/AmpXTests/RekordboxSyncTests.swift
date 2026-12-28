@testable import AmpX
import SwiftData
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

    /// Direct ratings spec: an export from before the last database read must not bring old stars back.
    func testExportOlderThanTheLastDatabaseReadKeepsStars() async throws {
        await self.sync.stop()
        self.sync = RekordboxSync(
            store: self.h.store, scanner: self.h.scanner, fileSystem: self.h.fileSystem,
            readsRatings: { $0.modifiedAt > Date(timeIntervalSince1970: 500) }
        )
        await self.sync.start()
        let id = try self.seed(["a.mp3"])[0]
        try await self.h.store.applyRekordboxRatings([
            RekordboxRatingWrite(rowID: id, rekordboxRating: 5, rating: 5, seenRating: 0, seenSource: nil),
        ])
        let text = try XCTUnwrap(String(data: RekordboxXML.make([.init(path: self.root + "/a.mp3")]), encoding: .utf8))
        let data = Data(text.replacingOccurrences(of: " Location=", with: " Rating=\"51\" Location=").utf8)
        await self.h.fileSystem.setTopLevel(self.root + "/collection.xml", data: data, modified: 400)
        await self.check()
        XCTAssertEqual(try self.track(id).bpm, 124)
        XCTAssertEqual(try self.track(id).rating, 5)
        await self.h.fileSystem.setTopLevel(self.root + "/collection.xml", data: data, modified: 600)
        await self.check()
        XCTAssertEqual(try self.track(id).rating, 1)
    }
}
