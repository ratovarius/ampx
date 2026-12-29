@testable import AmpX
import SwiftData
import XCTest

/// Store side of the rekordbox sync (rekordbox sync spec § `LibraryStore.applyRekordbox`, § Data model).
final class LibraryStoreRekordboxTests: XCTestCase {
    private typealias T = LibraryTestSupport
    private let dj = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
    private let other = UUID(uuidString: "00000000-0000-0000-0000-0000000000D2")!
    private let a = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let stamp = RekordboxFileStamp(size: 40, modifiedAt: Date(timeIntervalSince1970: 1000))

    private var container: ModelContainer!

    override func setUpWithError() throws {
        self.container = try LibraryContainerFactory.make(url: nil)
        try T.seedRoot(self.container, id: self.dj, path: "/Music/DJ")
        try T.seedRoot(self.container, id: self.other, path: "/Music/Other")
        try T.seedTrack(self.container, id: self.a, rootID: self.dj, path: "a.mp3")
        try T.seedTrack(self.container, id: self.b, rootID: self.other, path: "b.mp3")
    }

    private func values(bpm: Double = 126, key: String = "Fm", label: String? = "L") -> RekordboxRowValues {
        RekordboxRowValues(
            bpm: bpm, musicalKey: key, analysisSource: .rekordbox, rating: 3, ratingSource: .rekordbox,
            rekordboxPlayCount: 4, label: label, remixer: nil, composer: nil, grouping: nil, mix: nil, beatGrid: Data([1])
        )
    }

    private func plan(_ writes: [RekordboxRowWrite], matched: Int? = nil) -> RekordboxImportPlan {
        var report = RekordboxSyncReport(fileName: "collection.xml")
        report.matched = matched ?? writes.count
        report.updated = writes.count
        return RekordboxImportPlan(writes: writes, report: report)
    }

    private func track(_ id: UUID) throws -> LibraryTrack {
        try XCTUnwrap(try ModelContext(self.container).fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id })
    }

    func testSnapshotIncludesUnavailableRoots() async throws {
        let context = ModelContext(self.container)
        try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryRoot>()).first { $0.id == self.other }).isAvailable = false
        try context.save()
        let store = T.makeStore(self, container: self.container)

        let snapshot = try await store.rekordboxSnapshot(caseSensitivity: [self.dj: false])

        XCTAssertEqual(Set(snapshot.roots.map(\.id)), [self.dj, self.other])
        XCTAssertEqual(snapshot.roots.first { $0.id == self.dj }?.path, "/Music/DJ")
        XCTAssertEqual(snapshot.roots.first { $0.id == self.dj }?.caseSensitive, false)
        XCTAssertEqual(snapshot.roots.first { $0.id == self.other }?.caseSensitive, true)
        XCTAssertEqual(Set(snapshot.rows.map(\.id)), [self.a, self.b])
    }

    func testApplyWritesValuesAndDerivesCamelot() async throws {
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)

        try await store.applyRekordbox(
            self.plan([RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: self.values())]),
            fileName: "collection.xml", stamp: self.stamp, token: token
        )

        let track = try self.track(self.a)
        XCTAssertEqual(track.bpm, 126)
        XCTAssertEqual(track.musicalKey, "Fm")
        XCTAssertEqual(track.camelotKey, "4A")
        XCTAssertEqual(track.analysisSource, .rekordbox)
        XCTAssertEqual(track.rating, 3)
        XCTAssertEqual(track.ratingSource, .rekordbox)
        XCTAssertEqual(track.rekordboxPlayCount, 4)
        XCTAssertEqual(track.label, "L")
        XCTAssertEqual(track.beatGrid, Data([1]))
    }

    func testLevelReachesTheMixDataAndTheNextSnapshot() async throws {
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        var values = self.values()
        values.level = RekordboxLevel(gain: 1.5, peak: 0.5)
        try await store.applyRekordbox(self.plan([RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: values)]), tokens: [token])

        let level = try await store.mixData(rowID: self.a)?.level
        XCTAssertEqual(level, values.level)
        let row = try await store.rekordboxSnapshot().rows.first { $0.id == self.a }
        XCTAssertEqual(row?.level, values.level)
    }

    func testRatingClickedDuringImportSurvives() async throws {
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        let snapshot = try await store.rekordboxSnapshot()
        let collection = RekordboxCollection(productVersion: nil, tracks: [RekordboxTrack(
            path: "/Music/DJ/a.mp3", size: 100, duration: nil, bpm: 126, tonality: "Fm", rating: 3, playCount: nil,
            label: nil, remixer: nil, composer: nil, grouping: nil, mix: nil, beatGrid: []
        )], droppedWithoutLocation: 0)
        let plan = RekordboxImportPlanner.plan(collection, fileName: "collection.xml", sourceRootID: self.dj, library: snapshot)

        try await store.setRating(5, rowIDs: [self.a])
        try await store.applyRekordbox(plan, fileName: "collection.xml", stamp: self.stamp, token: token)

        let track = try self.track(self.a)
        XCTAssertEqual(track.rating, 5)
        XCTAssertEqual(track.ratingSource, .user)
        XCTAssertEqual(track.rekordboxRating, 3)
        XCTAssertEqual(track.bpm, 126)
    }

    func testApplyUpsertsSourceWithStampAndReport() async throws {
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        try await store.applyRekordbox(self.plan([], matched: 0), fileName: "collection.xml", stamp: self.stamp, token: token)
        let second = RekordboxFileStamp(size: 41, modifiedAt: Date(timeIntervalSince1970: 2000))
        try await store.applyRekordbox(self.plan([], matched: 0), fileName: "export.xml", stamp: second, token: token)

        let sources = try await store.rekordboxSources()
        XCTAssertEqual(sources.count, 1)
        let source = try XCTUnwrap(sources.first)
        XCTAssertEqual(source.rootID, self.dj)
        XCTAssertEqual(source.fileName, "export.xml")
        XCTAssertTrue(source.isPresent)
        XCTAssertEqual(source.stamp, second)
        XCTAssertEqual(source.lastImportAt, T.fixedDate)
        XCTAssertEqual(source.lastReport?.fileName, "collection.xml")
    }

    func testApplyPublishesPerRootChanges() async throws {
        let store = T.makeStore(self, container: self.container)
        var changes = await store.changes().makeAsyncIterator()
        let token = try await store.beginRekordboxSync(rootID: self.dj)

        try await store.applyRekordbox(self.plan([
            RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: self.values()),
            RekordboxRowWrite(rowID: self.b, rootID: self.other, values: self.values()),
        ]), fileName: "collection.xml", stamp: self.stamp, token: token)

        var received: [LibraryChange] = []
        for _ in 0 ..< 4 {
            if let change = await changes.next() {
                received.append(change)
            }
        }
        XCTAssertEqual(Set(received.map(String.init(describing:))), Set([
            LibraryChange.rowsChanged(rootID: self.dj), .rowsChanged(rootID: self.other), .mixDataChanged, .rekordboxSourcesChanged,
        ].map(String.init(describing:))))
    }

    func testRevokedTokenWritesNothing() async throws {
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        await store.revokeRekordboxSync(rootID: self.dj)

        do {
            try await store.applyRekordbox(
                self.plan([RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: self.values())]),
                fileName: "collection.xml", stamp: self.stamp, token: token
            )
            XCTFail("revoked")
        } catch {
            XCTAssertEqual(error as? LibraryStoreError, .revokedToken)
        }
        XCTAssertNil(try self.track(self.a).bpm)
        let sources = try await store.rekordboxSources()
        XCTAssertTrue(sources.isEmpty)
    }

    func testRemoveRootRevokesItsTokenOnly() async throws {
        let store = T.makeStore(self, container: self.container)
        let djToken = try await store.beginRekordboxSync(rootID: self.dj)
        let otherToken = try await store.beginRekordboxSync(rootID: self.other)

        try await store.removeRoot(id: self.other)

        do {
            try await store.applyRekordbox(self.plan([]), fileName: "x.xml", stamp: self.stamp, token: otherToken)
            XCTFail("revoked")
        } catch {
            XCTAssertEqual(error as? LibraryStoreError, .revokedToken)
        }
        try await store.applyRekordbox(
            self.plan([RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: self.values())]),
            fileName: "collection.xml", stamp: self.stamp, token: djToken
        )
        XCTAssertEqual(try self.track(self.a).bpm, 126)
    }

    func testRelocateRootRevokesToken() async throws {
        let store = T.makeRootStore(container: self.container, scope: ScopeSpy(log: EventLog()), flag: FlagSpy(log: EventLog()))
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        let moved = try T.temporaryDirectory(self)

        try await store.relocateRoot(id: self.dj, to: moved)

        do {
            try await store.applyRekordbox(self.plan([]), fileName: "x.xml", stamp: self.stamp, token: token)
            XCTFail("revoked")
        } catch {
            XCTAssertEqual(error as? LibraryStoreError, .revokedToken)
        }
    }

    /// A plan writes rows in every root; relocating any of them makes its row matches stale.
    func testRelocatingAnotherRootRevokesToken() async throws {
        let store = T.makeRootStore(container: self.container, scope: ScopeSpy(log: EventLog()), flag: FlagSpy(log: EventLog()))
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        let moved = try T.temporaryDirectory(self)

        try await store.relocateRoot(id: self.other, to: moved)

        do {
            try await store.applyRekordbox(
                self.plan([RekordboxRowWrite(rowID: self.b, rootID: self.other, values: self.values())]),
                fileName: "collection.xml", stamp: self.stamp, token: token
            )
            XCTFail("revoked")
        } catch {
            XCTAssertEqual(error as? LibraryStoreError, .revokedToken)
        }
        XCTAssertNil(try self.track(self.b).bpm)
    }

    func testRemoveRootDeletesSource() async throws {
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        try await store.applyRekordbox(self.plan([]), fileName: "collection.xml", stamp: self.stamp, token: token)

        try await store.removeRoot(id: self.dj)

        let sources = try await store.rekordboxSources()
        XCTAssertTrue(sources.isEmpty)
    }

    func testMarkAbsentKeepsValuesAndReport() async throws {
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        try await store.applyRekordbox(
            self.plan([RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: self.values())]),
            fileName: "collection.xml", stamp: self.stamp, token: token
        )

        try await store.markRekordboxSourceAbsent(rootID: self.dj)
        try await store.markRekordboxSourceAbsent(rootID: self.other) // no source: no-op

        let sources = try await store.rekordboxSources()
        let source = try XCTUnwrap(sources.first)
        XCTAssertFalse(source.isPresent)
        XCTAssertEqual(source.stamp, self.stamp)
        XCTAssertEqual(source.lastReport?.updated, 1)
        XCTAssertEqual(try self.track(self.a).bpm, 126)
    }

    func testApplySkipsDeletedRows() async throws {
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        try await store.applyRekordbox(
            self.plan([
                RekordboxRowWrite(rowID: UUID(), rootID: self.dj, values: self.values()),
                RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: self.values()),
            ]),
            fileName: "collection.xml", stamp: self.stamp, token: token
        )
        XCTAssertEqual(try self.track(self.a).bpm, 126)
    }

    func testFailedSaveRollsBackRowsAndSource() async throws {
        let store = T.makeStore(self, container: self.container, saveContext: { _ in throw CocoaError(.fileWriteUnknown) })
        let token = try await store.beginRekordboxSync(rootID: self.dj)

        do {
            try await store.applyRekordbox(
                self.plan([RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: self.values())]),
                fileName: "collection.xml", stamp: self.stamp, token: token
            )
            XCTFail("save fails")
        } catch {}

        XCTAssertNil(try self.track(self.a).bpm)
        let sources = try await store.rekordboxSources()
        XCTAssertTrue(sources.isEmpty)
    }

    func testBeginOnUnknownRootThrows() async {
        let store = T.makeStore(self, container: self.container)
        do {
            _ = try await store.beginRekordboxSync(rootID: UUID())
            XCTFail("unknown root")
        } catch {
            XCTAssertEqual(error as? LibraryStoreError, .unknownRoot)
        }
    }

    func testApplyWritesCuesAndTempoSpread() async throws {
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        var values = self.values()
        values.cues = Data([1, 2])
        values.beatGrid = RekordboxBeatGrid.pack([128.0, 128, 130].map { RekordboxBeat(start: 0, bpm: $0, meter: "4/4", beat: 1) })

        try await store.applyRekordbox(
            self.plan([RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: values)]),
            fileName: "collection.xml", stamp: self.stamp, token: token
        )

        let track = try self.track(self.a)
        XCTAssertEqual(track.cues, Data([1, 2]))
        XCTAssertEqual(try XCTUnwrap(track.tempoSpread), 2.0 / 128 * 100, accuracy: 1e-9)
        let snapshot = try await store.rekordboxSnapshot()
        XCTAssertEqual(snapshot.rows.first { $0.id == self.a }?.cues, Data([1, 2]))
    }

    func testApplyWithoutGridClearsTempoSpread() async throws {
        let context = ModelContext(self.container)
        try XCTUnwrap(context.fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == self.a }).tempoSpread = 1.5
        try context.save()
        let store = T.makeStore(self, container: self.container)
        let token = try await store.beginRekordboxSync(rootID: self.dj)
        var values = self.values()
        values.beatGrid = nil

        try await store.applyRekordbox(
            self.plan([RekordboxRowWrite(rowID: self.a, rootID: self.dj, values: values)]),
            fileName: "collection.xml", stamp: self.stamp, token: token
        )

        XCTAssertNil(try self.track(self.a).tempoSpread)
    }

    /// The database was read while the export was being imported.
    func testImportWithoutRatingsLeavesThemAlone() async throws {
        let store = T.makeStore(self, container: self.container)
        try await store.applyRekordboxRatings([self.write(rating: 5, rekordbox: 5)])
        let write = RekordboxRowWrite(
            rowID: self.a, rootID: self.dj, values: self.values(), seenRating: 5, seenSource: .rekordbox, writesRatings: false
        )
        try await store.applyRekordbox(
            self.plan([write]),
            fileName: "collection.xml", stamp: self.stamp, token: store.beginRekordboxSync(rootID: self.dj)
        )
        let track = try self.track(self.a)
        XCTAssertEqual(track.bpm, 126)
        XCTAssertEqual(track.rating, 5)
        XCTAssertEqual(track.rekordboxRating, 5)
    }

    // MARK: - Without an export (direct sync spec)

    private func tokens(_ store: LibraryStore) async throws -> [RekordboxSyncToken] {
        try await [store.beginRekordboxSync(rootID: self.dj), store.beginRekordboxSync(rootID: self.other)]
    }

    private func directPlan() -> RekordboxImportPlan {
        self.plan([(self.a, self.dj), (self.b, self.other)].map {
            var write = RekordboxRowWrite(rowID: $0, rootID: $1, values: self.values())
            write.writesRatings = false
            return write
        })
    }

    func testDirectImportLeavesExportRecordsAlone() async throws {
        let store = T.makeStore(self, container: self.container)
        try await store.applyRekordbox(
            self.plan([], matched: 7), fileName: "collection.xml", stamp: self.stamp, token: store.beginRekordboxSync(rootID: self.dj)
        )
        let before = try await store.rekordboxSources()
        try await store.applyRekordbox(self.directPlan(), tokens: self.tokens(store))
        let after = try await store.rekordboxSources()
        XCTAssertEqual(after, before)
        XCTAssertEqual(try self.track(self.a).bpm, 126)
        XCTAssertEqual(try self.track(self.b).bpm, 126)
    }

    func testDirectImportNeverChangesAStar() async throws {
        let store = T.makeStore(self, container: self.container)
        try await store.applyRekordboxRatings([self.write(rating: 4, rekordbox: 4)])
        let plan = self.directPlan(), tokens = try await self.tokens(store)
        try await store.setRating(5, rowIDs: [self.a])
        try await store.applyRekordbox(plan, tokens: tokens)
        let track = try self.track(self.a)
        XCTAssertEqual(track.bpm, 126)
        XCTAssertEqual(track.rating, 5)
        XCTAssertEqual(track.ratingSource, .user)
        XCTAssertEqual(track.rekordboxRating, 4)
    }

    func testDirectImportWritesUnavailableFolders() async throws {
        let context = ModelContext(self.container)
        try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryRoot>()).first { $0.id == self.other }).isAvailable = false
        try context.save()
        let store = T.makeStore(self, container: self.container)
        try await store.applyRekordbox(self.directPlan(), tokens: self.tokens(store))
        XCTAssertEqual(try self.track(self.b).bpm, 126)
    }

    func testDirectImportNeedsEveryToken() async throws {
        let store = T.makeStore(self, container: self.container)
        let tokens = try await self.tokens(store)
        await store.revokeRekordboxSync(rootID: self.other)
        do {
            try await store.applyRekordbox(self.directPlan(), tokens: tokens)
            XCTFail("revoked")
        } catch {
            XCTAssertEqual(error as? LibraryStoreError, .revokedToken)
        }
        XCTAssertNil(try self.track(self.a).bpm)
    }

    // MARK: - Ratings from rekordbox's database (direct ratings spec)

    private func write(rating: Int?, rekordbox: Int?, seen: Int = 0) -> RekordboxRatingWrite {
        RekordboxRatingWrite(rowID: self.a, rekordboxRating: rekordbox, rating: rating, seenRating: seen, seenSource: nil)
    }

    func testRatingLibraryHasWhatMatchingNeeds() async throws {
        let context = ModelContext(self.container)
        let track = try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == self.a })
        track.rating = 4
        track.ratingSource = .user
        track.rekordboxRating = 2
        track.rekordboxEntry = try JSONEncoder().encode(
            RekordboxEntry(location: "file://localhost/old.mp3", title: "", artist: "", trackNumber: 0, discNumber: 0, playCount: 0)
        )
        try context.save()
        let library = try await T.makeStore(self, container: self.container).rekordboxRatingLibrary(caseSensitivity: [self.dj: false])
        XCTAssertEqual(library.roots.first { $0.id == self.dj }, RekordboxRootPath(id: self.dj, path: "/Music/DJ", caseSensitive: false))
        XCTAssertEqual(library.rows.first { $0.id == self.a }, RekordboxRatingRow(
            id: self.a, rootID: self.dj, relativePath: "a.mp3", rating: 4, source: .user, lastSeen: 2, location: "file://localhost/old.mp3"
        ))
        XCTAssertEqual(library.rows.count, 1, "nothing is known about the other folder: its drive may be away")
        XCTAssertEqual(library.roots.map(\.id), [self.dj])
    }

    func testAppliesStarsFromRekordbox() async throws {
        let store = T.makeStore(self, container: self.container)
        var changes = await store.changes().makeAsyncIterator()
        try await store.applyRekordboxRatings([self.write(rating: 5, rekordbox: 5)])
        let track = try self.track(self.a)
        XCTAssertEqual(track.rating, 5)
        XCTAssertEqual(track.ratingSource, .rekordbox)
        XCTAssertEqual(track.rekordboxRating, 5)
        let change = await changes.next()
        XCTAssertEqual(change, .rowsChanged(rootID: self.dj))

        try await store.applyRekordboxRatings([
            RekordboxRatingWrite(rowID: self.a, rekordboxRating: nil, rating: nil, seenRating: 5, seenSource: .rekordbox),
        ])
        XCTAssertNil(try self.track(self.a).rekordboxRating)
        XCTAssertEqual(try self.track(self.a).rating, 5)
    }

    func testStarClickedSinceThePlanStays() async throws {
        let store = T.makeStore(self, container: self.container)
        try await store.setRating(2, rowIDs: [self.a])
        try await store.applyRekordboxRatings([self.write(rating: 5, rekordbox: 5)])
        let track = try self.track(self.a)
        XCTAssertEqual(track.rating, 2)
        XCTAssertEqual(track.ratingSource, .user)
        XCTAssertEqual(track.rekordboxRating, 5)
    }

    func testNoWritesPublishNothing() async throws {
        let store = T.makeStore(self, container: self.container)
        var changes = await store.changes().makeAsyncIterator()
        try await store.applyRekordboxRatings([])
        try await store.setRating(1, rowIDs: [self.b])
        let change = await changes.next()
        XCTAssertEqual(change, .rowsChanged(rootID: self.other))
    }
}
