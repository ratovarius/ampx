@testable import AmpX
import SwiftData
import Synchronization
import XCTest

/// Spec: "Start-up and cost", "Roots and security scope", scan triggers.
final class LibraryEngineTests: XCTestCase {
    private typealias T = LibraryTestSupport

    /// Records walked root folder names; every walk finds one file.
    private actor RecordingFileSystem: LibraryFileSystem {
        private(set) var walked: [String] = []
        var coverage: LibraryCoverage = .complete

        func setCoverage(_ coverage: LibraryCoverage) {
            self.coverage = coverage
        }

        func volume(at _: URL) async throws -> LibraryVolume {
            LibraryVolume(caseSensitive: true, typeName: "apfs")
        }

        func walk(root: URL, volume: LibraryVolume) async throws -> LibraryWalk {
            self.walked.append(root.lastPathComponent)
            return LibraryWalk(entries: [LibraryEntry(relativePath: "x.mp3", stat: T.stat(1, 1))], coverage: self.coverage, volume: volume)
        }

        func stat(at _: URL) async throws -> LibraryStat {
            T.stat(1, 1)
        }

        func fingerprint(at _: URL) async throws -> Data {
            Data([1])
        }

        func isReachable(_ root: URL) async -> Bool {
            FileManager.default.fileExists(atPath: root.path)
        }
    }

    private var directory: URL!
    private var storeURL: URL!
    private var log: EventLog!
    private var scope: ScopeSpy!
    private var flag: FlagSpy!
    private var fileSystem: RecordingFileSystem!
    private var engines: [LibraryEngine] = []

    override func setUpWithError() throws {
        self.directory = try T.temporaryDirectory(self)
        self.storeURL = self.directory.appendingPathComponent("Store/Library.store")
        self.log = EventLog()
        self.scope = ScopeSpy(log: self.log)
        self.flag = FlagSpy(log: self.log)
        self.fileSystem = RecordingFileSystem()
    }

    override func tearDown() async throws {
        for engine in self.engines {
            await engine.stop()
        }
    }

    // MARK: - Start-up

    func testFlagFalseOpensNoContainer() async throws {
        let engine = try await LibraryEngine.openIfConfigured(self.configuration())
        XCTAssertNil(engine)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.storeURL.path))
    }

    func testFlagTrueEmptyStoreSelfClears() async throws {
        self.flag.setHasRoots(true)
        let engine = try await LibraryEngine.openIfConfigured(self.configuration())
        XCTAssertNil(engine)
        XCTAssertFalse(self.flag.hasRoots)
        XCTAssertTrue(self.scope.openCounts.isEmpty)
    }

    func testStartupQueuesOneScanPerAvailableRoot() async throws {
        let first = try await self.open()
        _ = try await first.addRoot(url: self.folder("A"))
        _ = try await first.addRoot(url: self.folder("B"))
        await first.waitUntilIdle()
        await first.stop()
        self.engines.removeAll()
        try FileManager.default.removeItem(at: self.directory.appendingPathComponent("B"))

        let fileSystem = RecordingFileSystem()
        self.fileSystem = fileSystem
        let reopened = try await LibraryEngine.openIfConfigured(self.configuration())
        let engine = try XCTUnwrap(reopened)
        self.engines.append(engine)
        await engine.waitUntilIdle()
        let walked = await fileSystem.walked
        XCTAssertEqual(walked, ["A"])
        XCTAssertEqual(engine.watcher.activeStreamCount, 1)
        let roots = try await engine.roots()
        XCTAssertEqual(roots.map(\.isAvailable), [true, false])
    }

    // MARK: - Root operations

    func testStartRequestsPhraseImportAndDefaultsToNoSource() async throws {
        XCTAssertNil(LibraryEngineConfiguration(startupFlag: self.flag, bookmarkStore: .shared).analysisSource())
        let asked = EventLog()
        var configuration = self.configuration()
        configuration.analysisSource = {
            asked.append("source")
            return nil
        }
        let engine = try await LibraryEngine.open(configuration)
        self.engines.append(engine)
        await engine.waitUntilIdle()
        XCTAssertEqual(asked.events, ["source"])
    }

    func testTagWritingOffWithoutSettings() async throws {
        let engine = try await self.open()
        XCTAssertFalse(engine.tagWriter.isEnabled, "only the app passes the user's settings")
        var configuration = self.configuration()
        let defaults = T.isolatedDefaults(self)
        defaults.set(true, forKey: TagWriteSettings.enabledKey)
        configuration.tagWriteSettings = TagWriteSettings(defaults: defaults)
        configuration.storeURL = nil
        let enabled = try await LibraryEngine.open(configuration)
        self.engines.append(enabled)
        XCTAssertTrue(enabled.tagWriter.isEnabled)
    }

    func testStopWritesARatingStillWaiting() async throws {
        let engine = try await self.open()
        let folder = try self.folder("DJ")
        let fixtures = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appendingPathComponent("Library")
        let url = folder.appendingPathComponent("x.mp3")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("tagged-v24.mp3"), to: url)
        _ = try await engine.addRoot(url: folder)
        await engine.waitUntilIdle()
        let rows = try await engine.index.everyRow()
        let row = try XCTUnwrap(rows.first { $0.url.lastPathComponent == "x.mp3" })
        try await engine.store.setRating(4, rowIDs: [row.id])
        engine.tagWriter.requestRatingWrite(rowIDs: [row.id])
        await engine.stop()
        XCTAssertEqual(try TagFileIO.readRating(url), 4)
    }

    func testAddScansAndPublishes() async throws {
        let engine = try await self.open()
        let versions = await engine.index.versions()
        _ = try await engine.index.query(LibraryQuery(), generation: 0) // build an (empty) snapshot
        _ = try await engine.addRoot(url: self.folder("DJ"))
        await engine.waitUntilIdle()
        // Root and row changes may land in one refetch or two (throttle); wait for the snapshot with the row.
        var rows = try await engine.index.query(LibraryQuery(), generation: 1).rows
        var iterator = versions.makeAsyncIterator()
        while rows.isEmpty, await iterator.next() != nil {
            rows = try await engine.index.query(LibraryQuery(), generation: 1).rows
        }
        XCTAssertEqual(rows.map(\.title), ["x"])
        XCTAssertEqual(engine.watcher.activeStreamCount, 1)
        XCTAssertTrue(self.flag.hasRoots)
    }

    func testRemoveCancelsScanAndUnbinds() async throws {
        let engine = try await self.open()
        let id = try await engine.addRoot(url: self.folder("DJ"))
        await engine.waitUntilIdle()
        try await engine.removeRoot(id: id)
        XCTAssertEqual(engine.watcher.activeStreamCount, 0)
        let roots = try await engine.roots()
        XCTAssertTrue(roots.isEmpty)
        XCTAssertFalse(self.flag.hasRoots)
        XCTAssertTrue(self.scope.openCounts.isEmpty)
    }

    func testRelocateRebindsAndRescans() async throws {
        let engine = try await self.open()
        let id = try await engine.addRoot(url: self.folder("Old"))
        await engine.waitUntilIdle()
        try await engine.relocateRoot(id: id, to: self.folder("New"))
        await engine.waitUntilIdle()
        let walked = await self.fileSystem.walked
        XCTAssertEqual(walked, ["Old", "New"])
        XCTAssertEqual(engine.watcher.activeStreamCount, 1)
    }

    // MARK: - Watch events

    func testChangedEventRequestsScan() async throws {
        let engine = try await self.open()
        let id = try await engine.addRoot(url: self.folder("DJ"))
        await engine.waitUntilIdle()
        await engine.handle(.changed(id))
        await engine.waitUntilIdle()
        let walked = await self.fileSystem.walked
        XCTAssertEqual(walked, ["DJ", "DJ"])
    }

    func testUnmountEventMarksRootsUnderVolumeUnavailable() async throws {
        let engine = try await self.open()
        let onVolume = try await engine.addRoot(url: self.folder("Volume/Crates"))
        let elsewhere = try await engine.addRoot(url: self.folder("Volume2/Crates"))
        await engine.waitUntilIdle()
        await engine.handle(.unmounted(self.directory.appendingPathComponent("Volume")))
        let roots = try await engine.roots()
        XCTAssertEqual(roots.first { $0.id == onVolume }?.isAvailable, false)
        XCTAssertEqual(roots.first { $0.id == elsewhere }?.isAvailable, true)
    }

    func testMountEventRescansUnavailableRoots() async throws {
        let engine = try await self.open()
        let id = try await engine.addRoot(url: self.folder("Volume/Crates"))
        await engine.waitUntilIdle()
        await engine.handle(.unmounted(self.directory.appendingPathComponent("Volume")))
        await engine.handle(.mounted(self.directory.appendingPathComponent("Volume")))
        await engine.waitUntilIdle()
        let roots = try await engine.roots()
        XCTAssertEqual(roots.first { $0.id == id }?.isAvailable, true)
        let walked = await self.fileSystem.walked
        XCTAssertEqual(walked, ["Crates", "Crates"])
    }

    func testRootChangedReResolves() async throws {
        let engine = try await self.open()
        let dj = try self.folder("DJ")
        let id = try await engine.addRoot(url: dj)
        await engine.waitUntilIdle()
        try FileManager.default.removeItem(at: dj)
        await engine.handle(.rootChanged(id))
        await engine.waitUntilIdle()
        let roots = try await engine.roots()
        XCTAssertEqual(roots.first?.isAvailable, false)
        XCTAssertEqual(engine.watcher.activeStreamCount, 0, "an unavailable root is not watched")
    }

    func testRootChangedToSameLocationStaysWatchedAfterPartialScan() async throws {
        // Renamed away and back: the bookmark resolves to the same path, and the follow-up walk is partial,
        // so neither step 0 nor finishScan publishes a root change. The folder must still be watched.
        let engine = try await self.open()
        await self.fileSystem.setCoverage(.partial(uncoveredFolders: ["locked"])) // same unreadable count every scan
        let id = try await engine.addRoot(url: self.folder("DJ"))
        await engine.waitUntilIdle()
        await engine.handle(.rootChanged(id))
        await engine.waitUntilIdle()
        let walked = await self.fileSystem.walked
        XCTAssertEqual(walked, ["DJ", "DJ"])
        XCTAssertEqual(engine.watcher.activeStreamCount, 1)
    }

    func testStopReleasesScopesWatchersAndTasks() async throws {
        let engine = try await self.open()
        _ = try await engine.addRoot(url: self.folder("A"))
        _ = try await engine.addRoot(url: self.folder("B"))
        await engine.waitUntilIdle()
        await engine.stop()
        XCTAssertEqual(engine.watcher.activeStreamCount, 0)
        XCTAssertTrue(self.scope.openCounts.isEmpty)
    }

    // MARK: - rekordbox

    func testLaunchScanTriggersCheck() async throws {
        let folder = try self.folder("DJ")
        let fake = FakeLibraryFileSystem(root: folder)
        await fake.set("a.mp3", stat: T.stat(100, 1), fingerprint: Data([1]))
        let exportPath = fake.root.path + "/collection.xml"
        await fake.setTopLevel(exportPath, data: RekordboxXML.make([.init(path: fake.root.path + "/a.mp3", bpm: 120)]), modified: 100)

        let first = try await LibraryEngine.open(self.configuration(fileSystem: fake))
        _ = try await first.addRoot(url: folder)
        try await self.eventually { try await first.index.query(LibraryQuery(), generation: 0).rows.first?.bpm == 120 }
        await first.waitUntilIdle()
        await first.stop()

        // Re-exported while AmpX was closed: the launch scan's check imports it.
        await fake.setTopLevel(exportPath, data: RekordboxXML.make([.init(path: fake.root.path + "/a.mp3", bpm: 133)]), modified: 200)
        let reopened = try await LibraryEngine.openIfConfigured(self.configuration(fileSystem: fake))
        let engine = try XCTUnwrap(reopened)
        self.engines.append(engine)
        try await self.eventually { try await engine.index.query(LibraryQuery(), generation: 0).rows.first?.bpm == 133 }
    }

    /// Direct ratings spec: with the sync on, a changed rating goes to the database and not to the XML.
    func testRatingsGoToTheDatabaseInsteadOfTheXML() async throws {
        let none = try await self.open()
        XCTAssertNil(none.ratingSync, "only the app passes the user's rekordbox folder")

        let folder = try self.folder("DJ"), rekordboxFolder = try self.folder("rekordbox")
        let fake = FakeLibraryFileSystem(root: folder)
        await fake.set("a.mp3", stat: T.stat(100, 1), fingerprint: Data([1]))
        // An old export, with a rating rekordbox no longer has.
        let export = String(bytes: RekordboxXML.make([.init(path: fake.root.path + "/a.mp3")]), encoding: .utf8)
        let rated = try XCTUnwrap(export).replacingOccurrences(of: " Location=", with: " Rating=\"51\" Location=")
        await fake.setTopLevel(fake.root.path + "/collection.xml", data: Data(rated.utf8), modified: 100)
        let database = try RekordboxDatabaseTestSupport.make(in: rekordboxFolder, tracks: [("1", fake.root.path + "/a.mp3", 2)])
        let settings = RekordboxRatingSyncSettings(defaults: T.isolatedDefaults(self))
        settings.isOn = true
        var configuration = self.configuration(fileSystem: fake)
        configuration.storeURL = nil
        configuration.ratingSync = RekordboxRatingSyncConfiguration(
            settings: settings, folder: { rekordboxFolder }, database: { _ in database }, isRekordboxRunning: { false },
            triggers: { AsyncStream { _ in } }, delay: .milliseconds(50), retryDelay: .milliseconds(50)
        )
        let engine = try await LibraryEngine.open(configuration)
        self.engines.append(engine)
        let rootID = try await engine.addRoot(url: folder)
        try await self.eventually { try await engine.index.everyRow().first?.rating == 2 }
        await engine.waitUntilIdle()

        let rows = try await engine.index.everyRow()
        let row = try XCTUnwrap(rows.first)
        try await engine.store.setRating(4, rowIDs: [row.id])
        // Not by reading the database, which would keep AmpX from writing to it.
        try await self.eventually {
            try await engine.store.rekordboxRatingLibrary(caseSensitivity: [rootID: true]).rows.first?.lastSeen == 4
        }
        await engine.waitUntilIdle()
        XCTAssertEqual(try RekordboxDatabaseTestSupport.ratings(database), ["1": "4"])
        let file = folder.appendingPathComponent(RekordboxExportWriter.fileName)
        XCTAssertEqual(try RekordboxCollectionParser.parse(Data(contentsOf: file)).tracks, [])

        _ = await engine.ratingSync?.setOn(false)
        await engine.waitUntilIdle()
        let after = try await engine.index.everyRow()
        XCTAssertEqual(after.first?.rating, 4, "the export is older than the last read")
    }

    // MARK: - Direct sync with rekordbox (direct sync spec)

    private typealias DB = RekordboxDatabaseTestSupport

    /// An engine on one folder that syncs with a test database; `path` is the folder as rekordbox knows it.
    private func directEngine(
        tracks: [(id: String, path: String, rating: Int?)],
        fake: FakeLibraryFileSystem,
        trigger: AsyncStream<Void> = AsyncStream { _ in }
    ) async throws -> (engine: LibraryEngine, database: RekordboxDatabase, rootID: UUID) {
        let rekordboxFolder = try self.folder("rekordbox")
        let database = try DB.make(in: rekordboxFolder, tracks: tracks)
        let settings = RekordboxRatingSyncSettings(defaults: T.isolatedDefaults(self))
        settings.isOn = true
        var configuration = self.configuration(fileSystem: fake)
        configuration.storeURL = nil
        configuration.ratingSync = RekordboxRatingSyncConfiguration(
            settings: settings, folder: { rekordboxFolder }, database: { _ in database }, isRekordboxRunning: { false },
            triggers: { trigger }, delay: .milliseconds(50), retryDelay: .milliseconds(50)
        )
        let engine = try await LibraryEngine.open(configuration)
        self.engines.append(engine)
        return try await (engine, database, engine.addRoot(url: fake.root))
    }

    func testNewFileGetsItsDataWithoutAnExport() async throws {
        let fake = try FakeLibraryFileSystem(root: self.folder("DJ"))
        let (engine, database, rootID) = try await self.directEngine(tracks: [("1", fake.root.path + "/a.mp3", 0)], fake: fake)
        try DB.open(database).execute("update djmdContent set BPM = 12650, AnalysisDataPath = '/PIONEER/USBANLZ/1/ANLZ0000.DAT'")
        try DB.open(database).execute("insert into djmdCue (ID, ContentID, Kind, InMsec, OutMsec) values ('1', '1', 1, 165, -1)")
        let analysis = try self.folder("rekordbox/share/PIONEER/USBANLZ/1").appendingPathComponent("ANLZ0000.DAT")
        try ANLZTestData.dat(beats: ANLZTestData.steadyBeats(16, bpm: 126.5)).write(to: analysis)
        await engine.waitUntilIdle()

        await fake.set("a.mp3", stat: T.stat(100, 1), fingerprint: Data([1]))
        await engine.scanner.requestScan(rootID: rootID)
        try await self.eventually { try await engine.index.everyRow().first?.bpm == 126.5 }
        let snapshot = try await engine.store.rekordboxSnapshot()
        let row = try XCTUnwrap(snapshot.rows.first)
        XCTAssertEqual(row.beatGrid.flatMap(RekordboxBeatGrid.unpack), [RekordboxBeat(start: 0, bpm: 126.5, meter: "4/4", beat: 1)])
        XCTAssertNotNil(row.cues)
    }

    func testImportedTrackLeavesFromAmpX() async throws {
        let fake = try FakeLibraryFileSystem(root: self.folder("DJ"))
        await fake.set("old.mp3", stat: T.stat(100, 1), fingerprint: Data([1]))
        await fake.set("new.mp3", stat: T.stat(200, 1), fingerprint: Data([2]))
        await fake.setTopLevel(fake.root.path + "/collection.xml", data: RekordboxXML.make([]), modified: 100)
        let (trigger, continuation) = AsyncStream.makeStream(of: Void.self)
        let old = (id: "1", path: fake.root.path + "/old.mp3", rating: 0 as Int?)
        let (engine, database, _) = try await self.directEngine(tracks: [old], fake: fake, trigger: trigger)
        try await self.eventually { try await engine.index.everyRow().count == 2 }
        let rows = try await engine.index.everyRow()
        let id = try XCTUnwrap(rows.first { $0.title == "new" }).id
        try await engine.store.setRating(4, rowIDs: [id])
        let pending = Mutex(-1)
        let updates = await engine.rekordboxExporter.pending()
        let listener = Task {
            for await update in updates {
                pending.withLock { $0 = update.values.map(\.count).reduce(0, +) }
            }
        }
        defer { listener.cancel() }
        try await self.eventually { pending.withLock { $0 } == 1 }

        let path = fake.root.path + "/new.mp3"
        try DB.open(database).execute("insert into djmdContent (ID, FolderPath, Rating) values ('9', '\(path)', 4)")
        continuation.yield()
        try await self.eventually { pending.withLock { $0 } == 0 }
    }

    func testUnknownDatabaseGoesBackToANewerExport() async throws {
        let fake = try FakeLibraryFileSystem(root: self.folder("DJ"))
        await fake.set("a.mp3", stat: T.stat(100, 1), fingerprint: Data([1]))
        let path = fake.root.path + "/a.mp3"
        let (trigger, continuation) = AsyncStream.makeStream(of: Void.self)
        let (engine, database, rootID) = try await self.directEngine(tracks: [("1", path, 0)], fake: fake, trigger: trigger)
        try DB.open(database).execute("update djmdContent set BPM = 12000")
        continuation.yield()
        try await self.eventually { try await engine.index.everyRow().first?.bpm == 120 }

        let inAnHour = Date().addingTimeInterval(3600).timeIntervalSince1970
        let export = RekordboxXML.make([.init(path: path, bpm: 133)])
        await fake.setTopLevel(fake.root.path + "/collection.xml", data: export, modified: inAnHour)
        await engine.scanner.requestScan(rootID: rootID)
        await engine.waitUntilIdle()
        let ignored = try await engine.index.everyRow().first?.bpm
        XCTAssertEqual(ignored, 120)

        try DB.open(database).execute("update djmdProperty set DBVersion = '6001'")
        continuation.yield()
        try await self.eventually { try await engine.index.everyRow().first?.bpm == 133 }
    }

    private func eventually(
        _ condition: @escaping () async throws -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async rethrows {
        // The ratings sync waits 2 s after a change, and a busy Mac adds to that.
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if try await condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("condition not met", file: file, line: line)
    }

    // MARK: - Helpers

    private func configuration(fileSystem: (any LibraryFileSystem)? = nil) -> LibraryEngineConfiguration {
        let scope = self.scope!
        var configuration = LibraryEngineConfiguration(
            startupFlag: self.flag,
            bookmarkStore: SecurityScopedBookmarkStore(userDefaults: T.isolatedDefaults(self))
        )
        configuration.storeURL = self.storeURL
        configuration.fileSystem = fileSystem ?? self.fileSystem
        configuration.exportDelay = .milliseconds(10)
        configuration.indexTiming.throttle = .zero
        configuration.loadMetadata = FakeMetadataLoader().load
        configuration.watcherLatency = 0.1
        configuration.storeDependencies = { flag in
            var dependencies = LibraryStoreDependencies(startupFlag: flag)
            dependencies.scope = scope.scope
            dependencies.bookmarks = LibraryTestSupport.plainBookmarks
            return dependencies
        }
        return configuration
    }

    private func open() async throws -> LibraryEngine {
        let engine = try await LibraryEngine.open(self.configuration())
        self.engines.append(engine)
        return engine
    }

    private func folder(_ relative: String) throws -> URL {
        let url = self.directory.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
