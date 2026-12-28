@testable import AmpX
import SwiftData
import Synchronization
import XCTest

/// When ratings are read from and written to rekordbox's database (direct ratings spec § When).
final class RekordboxRatingSyncTests: XCTestCase {
    private typealias S = RekordboxDatabaseTestSupport

    private final class World: Sendable {
        let isRekordboxRunning = Mutex(false)
        let opens = Mutex(0)
        let activeChanges = Mutex<[Bool]>([])
    }

    private var h: ScanHarness!
    private var folder: URL!
    private var database: RekordboxDatabase!
    private var world: World!
    private var settings: RekordboxRatingSyncSettings!
    private var trigger: AsyncStream<Void>.Continuation!
    private var sync: RekordboxRatingSync!
    private var a: UUID!
    private var path: String {
        self.h.rootURL.appendingPathComponent("a.mp3").path
    }

    override func setUp() async throws {
        self.h = try await ScanHarness.make(self)
        self.folder = try LibraryTestSupport.temporaryDirectory(self)
        self.world = World()
        self.a = UUID()
        try LibraryTestSupport.seedTrack(self.h.container, id: self.a, rootID: self.h.rootID, path: "a.mp3")
        self.database = try S.make(in: self.folder, tracks: [("1", self.path, 0)])
        self.settings = RekordboxRatingSyncSettings(defaults: LibraryTestSupport.isolatedDefaults(self))
        self.settings.isOn = true
        await self.makeSync()
    }

    override func tearDown() async throws {
        await self.sync.stop()
        await self.h.scanner.stop()
    }

    private func makeSync(delay: Duration = .milliseconds(50)) async {
        let world = self.world!, database = self.database!, folder = self.folder!
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        self.trigger = continuation
        self.sync = RekordboxRatingSync(
            store: self.h.store, fileSystem: self.h.fileSystem,
            configuration: RekordboxRatingSyncConfiguration(
                settings: self.settings, folder: { folder },
                database: { _ in
                    world.opens.withLock { $0 += 1 }
                    return database
                },
                isRekordboxRunning: { world.isRekordboxRunning.withLock { $0 } }, triggers: { stream },
                delay: delay, retryDelay: .milliseconds(50)
            )
        )
        await self.sync.setOnActiveChanged { active in world.activeChanges.withLock { $0.append(active) } }
    }

    // MARK: - Helpers

    private func rate(_ stars: Int) async throws {
        try await self.h.store.setRating(stars, rowIDs: [self.a])
    }

    private func rateInRekordbox(_ stars: Int) throws {
        try S.open(self.database).execute("update djmdContent set Rating = \(stars)")
    }

    /// Not for waiting: AmpX backs off while this has the file open.
    private func stored() throws -> String? {
        try S.ratings(self.database)["1"] ?? nil
    }

    private func track() throws -> LibraryTrack {
        try XCTUnwrap(try ModelContext(self.h.container).fetch(FetchDescriptor<LibraryTrack>()).first)
    }

    private func eventually(_ condition: () async throws -> Bool, line: UInt = #line) async rethrows {
        for _ in 0 ..< 400 {
            if try await condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("condition not met", line: line)
    }

    // MARK: - Tests

    func testOffNeverOpensTheDatabase() async throws {
        self.settings.isOn = false
        await self.sync.start()
        try await self.rate(4)
        self.trigger.yield()
        try await Task.sleep(for: .milliseconds(300))
        await self.sync.stop()
        XCTAssertEqual(self.world.opens.withLock { $0 }, 0)
        XCTAssertEqual(try self.stored(), "0")
    }

    /// An export has to be newer than this for its ratings to count.
    func testLastReadIsKnownWhileOff() async {
        self.settings.isOn = false
        self.settings.lastRead = LibraryTestSupport.fixedDate
        await self.sync.start()
        let lastRead = await self.sync.state().lastRead
        XCTAssertEqual(lastRead, LibraryTestSupport.fixedDate)
    }

    func testStarReachesRekordboxAfterTheDelay() async throws {
        await self.sync.start()
        try await self.rate(4)
        try await self.eventually { try self.track().rekordboxRating == 4 }
        XCTAssertEqual(try self.stored(), "4")
        let state = await self.sync.state()
        XCTAssertEqual(state.waiting, [])
        XCTAssertNotNil(state.lastRead)
        XCTAssertTrue(state.isActive)
        XCTAssertEqual(self.world.activeChanges.withLock { $0 }, [true])
    }

    func testStarsGivenBeforeLaunchAreWrittenAtLaunch() async throws {
        try await self.rate(4)
        await self.sync.start()
        XCTAssertEqual(try self.stored(), "4")
    }

    func testWaitsWhileRekordboxRuns() async throws {
        self.world.isRekordboxRunning.withLock { $0 = true }
        let rekordbox = try S.open(self.database)
        await self.sync.start()
        try await self.rate(4)
        try await self.eventually { await self.sync.state().waiting.map { ($0 as NSString).lastPathComponent } == ["a.mp3"] }
        XCTAssertEqual(try rekordbox.query("select Rating from djmdContent"), [["0"]])
        withExtendedLifetime(rekordbox) {}
    }

    func testWritesOnceRekordboxQuits() async throws {
        self.world.isRekordboxRunning.withLock { $0 = true }
        try await self.rate(4)
        await self.sync.start()
        XCTAssertEqual(try self.stored(), "0")
        self.world.isRekordboxRunning.withLock { $0 = false }
        self.trigger.yield()
        try await self.eventually { try self.track().rekordboxRating == 4 }
        await self.sync.waitUntilIdle()
        XCTAssertEqual(try self.stored(), "4")
        let waiting = await self.sync.state().waiting
        XCTAssertEqual(waiting, [])
    }

    func testReadsRekordboxStarsWhileItRuns() async throws {
        self.world.isRekordboxRunning.withLock { $0 = true }
        let rekordbox = try S.open(self.database)
        let changed = Mutex(0)
        await self.sync.setOnLibraryChanged { changed.withLock { $0 += 1 } }
        await self.sync.start()
        try rekordbox.execute("update djmdContent set Rating = 2")
        self.trigger.yield()
        try await self.eventually { try self.track().rating == 2 }
        XCTAssertEqual(try self.track().ratingSource, .rekordbox)
        try await self.eventually { changed.withLock { $0 } == 1 }
        withExtendedLifetime(rekordbox) {}
    }

    /// rekordbox has quit, its helper has not yet.
    func testRetriesWhileTheHelperHoldsTheFile() async throws {
        var helper: SQLCipherConnection? = try S.open(self.database)
        try await self.rate(4)
        await self.sync.start()
        let waiting = await self.sync.state().waiting
        XCTAssertEqual(waiting.count, 1)
        XCTAssertEqual(try helper?.query("select Rating from djmdContent"), [["0"]])
        helper = nil
        try await self.eventually { try self.track().rekordboxRating == 4 }
        XCTAssertEqual(try self.stored(), "4")
        let problem = await self.sync.state().problem
        XCTAssertNil(problem)
    }

    func testBothChangedKeepsAmpXAndSaysSo() async throws {
        try await self.rate(4)
        await self.sync.start()
        self.world.isRekordboxRunning.withLock { $0 = true }
        try await self.rate(5)
        await self.sync.waitUntilIdle()
        try self.rateInRekordbox(1)
        self.world.isRekordboxRunning.withLock { $0 = false }
        self.trigger.yield()
        try await self.eventually { try self.track().rekordboxRating == 5 }
        await self.sync.waitUntilIdle()
        let conflicts = await self.sync.state().conflicts
        XCTAssertEqual(conflicts.map { ($0 as NSString).lastPathComponent }, ["a.mp3"])
        XCTAssertEqual(try self.stored(), "5")
        XCTAssertEqual(try self.track().rating, 5)
    }

    func testStarsClickedInARowAllEndUpTheSame() async throws {
        await self.sync.start()
        for stars in [1, 5, 2, 4, 3] {
            try await self.rate(stars)
            try await Task.sleep(for: .milliseconds(60))
        }
        try await self.eventually { try self.track().rekordboxRating == 3 }
        XCTAssertEqual(try self.stored(), "3")
        XCTAssertEqual(try self.track().rating, 3)
    }

    func testUnknownDatabaseBecomesInactive() async throws {
        await self.sync.start()
        try S.open(self.database).execute("update djmdProperty set DBVersion = '6001'")
        try await self.rate(4)
        try await self.eventually { await self.sync.state().problem == .unknownDatabase }
        await self.sync.waitUntilIdle()
        XCTAssertEqual(try self.stored(), "0")
        XCTAssertEqual(self.world.activeChanges.withLock { $0 }, [true, false])
        let state = await self.sync.state()
        XCTAssertTrue(state.isOn)
        XCTAssertFalse(state.isActive)
        XCTAssertEqual(state.waiting, [])
    }

    func testMissingDatabaseIsNoAccess() async throws {
        try FileManager.default.removeItem(at: self.database.file)
        await self.sync.start()
        let problem = await self.sync.state().problem
        XCTAssertEqual(problem, .noAccess)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.database.file.path))
    }

    func testUndoneStopsUntilTurnedOnAgain() async throws {
        try Data().write(to: self.database.backupFolder)
        try await self.rate(4)
        await self.sync.start()
        let problem = await self.sync.state().problem
        XCTAssertEqual(problem, .undone)
        let opens = self.world.opens.withLock { $0 }
        self.trigger.yield()
        try await self.rate(5)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(self.world.opens.withLock { $0 }, opens)

        try FileManager.default.removeItem(at: self.database.backupFolder)
        let state = await self.sync.setOn(true)
        XCTAssertNil(state.problem)
        XCTAssertEqual(try self.stored(), "5")
    }

    func testTurningOnWithAProblemStaysOff() async throws {
        self.settings.isOn = false
        await self.sync.start()
        try S.open(self.database).execute("update djmdProperty set DBVersion = '6001'")
        let answer = await self.sync.setOn(true)
        XCTAssertEqual(answer.problem, .unknownDatabase)
        XCTAssertFalse(self.settings.isOn)
        let state = await self.sync.state()
        XCTAssertEqual(state, RekordboxRatingSyncState())
        XCTAssertEqual(self.world.activeChanges.withLock { $0 }, [])
    }

    func testTurningOff() async throws {
        await self.sync.start()
        _ = await self.sync.setOn(false)
        XCTAssertFalse(self.settings.isOn)
        XCTAssertEqual(self.world.activeChanges.withLock { $0 }, [true, false])
        try await self.rate(4)
        await self.sync.stop()
        XCTAssertEqual(try self.stored(), "0")
    }

    func testTurningOffDuringARunWritesNothing() async throws {
        try await self.rate(4)
        let barrier = TestBarrier()
        await self.h.fileSystem.block(volume: barrier)
        let sync = try XCTUnwrap(self.sync)
        let start = Task { await sync.start() }
        try await self.eventually { self.world.opens.withLock { $0 } == 1 }
        _ = await self.sync.setOn(false)
        await barrier.open()
        await start.value
        XCTAssertEqual(try self.stored(), "0")
        let state = await self.sync.state()
        XCTAssertFalse(state.isOn)
        XCTAssertEqual(state.waiting, [])
    }

    func testConflictsAddUp() async throws {
        let b = UUID()
        try LibraryTestSupport.seedTrack(self.h.container, id: b, rootID: self.h.rootID, path: "b.mp3")
        self.folder = try LibraryTestSupport.temporaryDirectory(self)
        let other = self.h.rootURL.appendingPathComponent("b.mp3").path
        self.database = try S.make(in: self.folder, tracks: [("1", self.path, 0), ("2", other, 0)])
        await self.makeSync()
        for (id, row) in try [("1", XCTUnwrap(self.a)), ("2", b)] {
            try S.open(self.database).execute("update djmdContent set Rating = 2 where ID = '\(id)'")
            try await self.h.store.setRating(4, rowIDs: [row])
            await self.sync.start()
        }
        let conflicts = await self.sync.state().conflicts
        XCTAssertEqual(conflicts.map { ($0 as NSString).lastPathComponent }, ["a.mp3", "b.mp3"])
    }

    func testStopWritesAStarStillInItsDelay() async throws {
        await self.makeSync(delay: .seconds(60))
        await self.sync.start()
        try await self.rate(4)
        await self.sync.stop()
        XCTAssertEqual(try self.stored(), "4")
    }

    /// The rest of rekordbox's data is read after the ratings (direct sync spec).
    func testOnReadFollowsEachRead() async throws {
        let sync = try XCTUnwrap(self.sync), reads = Mutex(0), wasActive = Mutex<[Bool]>([])
        await self.sync.setOnRead {
            let isActive = await sync.state().isActive
            wasActive.withLock { $0.append(isActive) }
            reads.withLock { $0 += 1 }
        }
        await self.sync.start()
        XCTAssertEqual(reads.withLock { $0 }, 1)
        self.trigger.yield()
        try await self.eventually { reads.withLock { $0 } == 2 }
        XCTAssertEqual(wasActive.withLock { $0 }, [true, true])
    }

    func testOnReadIsNotCalledWithAProblem() async throws {
        let reads = Mutex(0)
        await self.sync.setOnRead { reads.withLock { $0 += 1 } }
        try S.open(self.database).execute("update djmdProperty set DBVersion = '6001'")
        await self.sync.start()
        XCTAssertEqual(reads.withLock { $0 }, 0)
    }

    func testItSettles() async throws {
        await self.sync.start()
        try await self.rate(4)
        try await self.eventually { try self.track().rekordboxRating == 4 }
        try await Task.sleep(for: .milliseconds(400))
        let opens = self.world.opens.withLock { $0 }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(self.world.opens.withLock { $0 }, opens)
    }
}
