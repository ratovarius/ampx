@testable import AmpX
import SwiftData
import Synchronization
import XCTest

/// Which tracks wait in From AmpX, and when its file is written (track ratings spec § The XML).
final class RekordboxExporterTests: XCTestCase {
    private typealias T = LibraryTestSupport
    private var h: ScanHarness!
    private var exporter: RekordboxExporter!

    private var file: URL {
        self.h.rootURL.appendingPathComponent(RekordboxExportWriter.fileName)
    }

    override func setUp() async throws {
        self.h = try await ScanHarness.make(self)
        self.exporter = RekordboxExporter(store: self.h.store, delay: .milliseconds(50))
    }

    override func tearDown() async throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: self.h.rootURL.path)
        await self.exporter.stop()
        await self.h.scanner.stop()
    }

    // MARK: - Helpers

    /// `inRekordbox` nil = not in the latest export.
    @discardableResult
    private func seed(
        _ path: String,
        rating: Int,
        inRekordbox: Int? = nil,
        missing: Bool = false,
        source: RatingSource = .user
    ) throws -> UUID {
        let id = UUID()
        try T.seedTrack(self.h.container, id: id, rootID: self.h.rootID, path: path)
        let context = ModelContext(self.h.container)
        let track = try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id })
        track.rating = rating
        track.ratingSource = source
        track.isMissing = missing
        if let inRekordbox {
            track.rekordboxRating = inRekordbox
            track.rekordboxEntry = try JSONEncoder().encode(RekordboxEntry(
                location: "file://localhost/\(path)", title: "", artist: "", trackNumber: 0, discNumber: 0, playCount: 0
            ))
        }
        try context.save()
        return id
    }

    /// The latest export no longer holds the track.
    private func forgetLastSeen(_ id: UUID) throws {
        let context = ModelContext(self.h.container)
        try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id }).rekordboxRating = nil
        try context.save()
    }

    /// Records an imported export at the root, as a sync would.
    private func importExport(matched: Int = 1, writes: [RekordboxRowWrite] = []) async throws {
        var report = RekordboxSyncReport(fileName: "collection.xml")
        report.matched = matched
        try await self.h.store.applyRekordbox(
            RekordboxImportPlan(writes: writes, report: report), fileName: "collection.xml",
            stamp: RekordboxFileStamp(size: 1, modifiedAt: T.fixedDate), token: self.h.store.beginRekordboxSync(rootID: self.h.rootID)
        )
    }

    private func listed() throws -> [String] {
        try RekordboxCollectionParser.parse(Data(contentsOf: self.file)).tracks.map { ($0.path as NSString).lastPathComponent }
    }

    private func eventually(_ condition: () throws -> Bool, line: UInt = #line) async rethrows {
        for _ in 0 ..< 300 {
            if try condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("condition not met", line: line)
    }

    // MARK: - Tests

    func testMembership() async throws {
        try self.seed("new3.mp3", rating: 3)
        try self.seed("new2.mp3", rating: 2)
        try self.seed("changed.mp3", rating: 1, inRekordbox: 4)
        try self.seed("cleared.mp3", rating: 0, inRekordbox: 4)
        try self.seed("equal.mp3", rating: 4, inRekordbox: 4)
        try self.seed("only-in-the-tag.mp3", rating: 4, inRekordbox: 0, source: .fileTag)
        let removed = try self.seed("removed-from-rekordbox.mp3", rating: 5, inRekordbox: 5)
        try self.forgetLastSeen(removed)
        try self.seed("missing.mp3", rating: 5, missing: true)
        try await self.importExport()
        await self.exporter.start()
        await self.exporter.waitUntilIdle()
        XCTAssertEqual(try self.listed(), ["changed.mp3", "cleared.mp3", "new3.mp3"])
        var pending = await self.exporter.pending().makeAsyncIterator()
        let paths = await pending.next()?[self.h.rootID]
        XCTAssertEqual(paths?.map { ($0 as NSString).lastPathComponent }, ["changed.mp3", "cleared.mp3", "new3.mp3"])
    }

    func testPendingLeavesChangedTracksOut() async throws {
        try self.seed("new3.mp3", rating: 3)
        try self.seed("changed.mp3", rating: 1, inRekordbox: 4)
        try await self.importExport()
        let pending = try await self.h.store.rekordboxPending(rootID: self.h.rootID, includesChanged: false)
        XCTAssertEqual(pending?.map { ($0.path as NSString).lastPathComponent }, ["new3.mp3"])
    }

    /// Imported since the last export: only the database knows it.
    func testTrackFoundInTheDatabaseIsNotNew() async throws {
        let id = try self.seed("imported.mp3", rating: 5)
        try await self.importExport()
        try await self.h.store.applyRekordboxRatings([
            RekordboxRatingWrite(rowID: id, rekordboxRating: 0, rating: nil, seenRating: 5, seenSource: .user),
        ])
        let changedOut = try await self.h.store.rekordboxPending(rootID: self.h.rootID, includesChanged: false)
        XCTAssertEqual(changedOut, [])
        let all = try await self.h.store.rekordboxPending(rootID: self.h.rootID)
        XCTAssertEqual(all?.map(\.rating), [5], "changed there, so the XML still brings it")
    }

    /// Direct ratings spec: the database gets the changed ones while it can.
    func testChangedTracksLeaveTheXMLWhileActive() async throws {
        let isActive = Mutex(true)
        self.exporter = RekordboxExporter(store: self.h.store, delay: .milliseconds(50), leavesChangedOut: { isActive.withLock { $0 } })
        try self.seed("new3.mp3", rating: 3)
        try self.seed("changed.mp3", rating: 1, inRekordbox: 4)
        try await self.importExport()
        await self.exporter.start()
        await self.exporter.waitUntilIdle()
        XCTAssertEqual(try self.listed(), ["new3.mp3"])
        isActive.withLock { $0 = false }
        await self.exporter.refresh()
        await self.exporter.waitUntilIdle()
        XCTAssertEqual(try self.listed(), ["changed.mp3", "new3.mp3"])
    }

    func testRootWithoutExportGetsNoFile() async throws {
        try self.seed("a.mp3", rating: 5)
        await self.exporter.start()
        await self.exporter.waitUntilIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.file.path))
        try await self.importExport(matched: 0)
        await self.exporter.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.file.path), "an export of another collection")
    }

    /// After the migration clears the stamp, what rekordbox has is unknown until the export is read again.
    func testNothingIsWrittenBeforeTheExportIsRead() async throws {
        try self.seed("a.mp3", rating: 5)
        try await self.importExport()
        let context = ModelContext(self.h.container)
        try context.fetch(FetchDescriptor<RekordboxSource>()).forEach { $0.stampSize = nil }
        try context.save()
        await self.exporter.start()
        await self.exporter.waitUntilIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.file.path))
    }

    func testTrackLeavesAfterAMatchingExport() async throws {
        let id = try self.seed("a.mp3", rating: 5)
        try await self.importExport()
        await self.exporter.start()
        await self.exporter.waitUntilIdle()
        XCTAssertEqual(try self.listed(), ["a.mp3"])

        let rows = try await self.h.store.rekordboxSnapshot().rows
        let row = try XCTUnwrap(rows.first { $0.id == id })
        let track = RekordboxTrack(
            path: self.h.rootURL.appendingPathComponent("a.mp3").path, size: nil, duration: nil, bpm: nil, tonality: nil, rating: 5,
            playCount: 0, label: nil, remixer: nil, composer: nil, grouping: nil, mix: nil, beatGrid: [],
            entry: RekordboxEntry(location: "file://localhost/a.mp3", title: "", artist: "", trackNumber: 0, discNumber: 0, playCount: 0)
        )
        let plan = RekordboxImportPlanner.plan(
            RekordboxCollection(productVersion: nil, tracks: [track], droppedWithoutLocation: 0), fileName: "collection.xml",
            sourceRootID: self.h.rootID,
            library: RekordboxLibrarySnapshot(
                roots: [RekordboxRootPath(id: self.h.rootID, path: self.h.rootURL.path, caseSensitive: true)], rows: [row]
            )
        )
        try await self.importExport(writes: plan.writes)
        try await self.eventually { try self.listed().isEmpty }
    }

    func testUnchangedListIsNotRewritten() async throws {
        let id = try self.seed("a.mp3", rating: 5)
        try await self.importExport()
        await self.exporter.start()
        await self.exporter.waitUntilIdle()
        try FileManager.default.setAttributes([.modificationDate: T.fixedDate], ofItemAtPath: self.file.path)
        try await self.h.store.setRating(5, rowIDs: [id])
        await self.exporter.stop()
        let modified = try FileManager.default.attributesOfItem(atPath: self.file.path)[.modificationDate] as? Date
        XCTAssertEqual(modified, T.fixedDate)
    }

    func testSeveralClicksWriteOnce() async throws {
        let id = try self.seed("a.mp3", rating: 0)
        try await self.importExport()
        await self.exporter.stop()
        self.exporter = RekordboxExporter(store: self.h.store, delay: .milliseconds(400))
        await self.exporter.start()
        await self.exporter.waitUntilIdle()
        for stars in [3, 5, 4] {
            try await self.h.store.setRating(stars, rowIDs: [id])
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(try self.listed(), [], "nothing is written while the clicks go on")
        }
        try await self.eventually { try self.listed() == ["a.mp3"] }
        XCTAssertEqual(try RekordboxCollectionParser.parse(Data(contentsOf: self.file)).tracks.map(\.rating), [4])
    }

    func testStopWritesARatingStillWaiting() async throws {
        let id = try self.seed("a.mp3", rating: 0)
        try await self.importExport()
        self.exporter = RekordboxExporter(store: self.h.store, delay: .seconds(60))
        await self.exporter.start()
        try await self.h.store.setRating(4, rowIDs: [id])
        await self.exporter.stop()
        XCTAssertEqual(try self.listed(), ["a.mp3"])
    }

    func testReadOnlyFolderStillReportsWhatWaits() async throws {
        try self.seed("a.mp3", rating: 5)
        try await self.importExport()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: self.h.rootURL.path)
        await self.exporter.start()
        await self.exporter.waitUntilIdle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.file.path))
        var pending = await self.exporter.pending().makeAsyncIterator()
        let count = await pending.next()?[self.h.rootID]?.count
        XCTAssertEqual(count, 1)
    }
}
