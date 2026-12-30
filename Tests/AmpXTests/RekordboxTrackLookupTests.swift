@testable import AmpX
import os
import XCTest

/// What rekordbox knows about a file it has open (follow rekordbox spec § How it works, 2).
final class RekordboxTrackLookupTests: XCTestCase {
    private typealias S = RekordboxDatabaseTestSupport

    private var folder: URL!
    private var database: RekordboxDatabase!
    private let opened = OSAllocatedUnfairLock(initialState: 0)

    override func setUpWithError() throws {
        self.folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.database = try S.make(in: self.folder, tracks: [("1", "/Music/a.flac", 0)])
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: self.folder)
    }

    private func lookup() -> RekordboxTrackLookup {
        let folder = self.folder, database = self.database, opened = self.opened
        return RekordboxTrackLookup(folder: { folder }, database: { _ in
            opened.withLock { $0 += 1 }
            return database
        })
    }

    private func analyse(_ id: String, firstBeat: Double = 0.2) throws {
        let analysis = self.folder.appendingPathComponent("share/PIONEER/USBANLZ/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: analysis, withIntermediateDirectories: true)
        try ANLZTestData.dat(path: "?/a.flac", firstBeat: (firstBeat, 140, 1)).write(to: analysis.appendingPathComponent("ANLZ0000.DAT"))
        try ANLZTestData.ext(mood: 1, endBeat: 65, entries: [(1, 1), (33, 5)], masked: true)
            .write(to: analysis.appendingPathComponent("ANLZ0000.EXT"))
        try S.open(self.database).execute(
            "update djmdContent set AnalysisDataPath = '/PIONEER/USBANLZ/\(id)/ANLZ0000.DAT' where ID = '\(id)'"
        )
    }

    private func deck(_ lookup: RekordboxTrackLookup, _ path: String) async throws -> AutomixStatus.Deck {
        try await lookup.deck(path: path, url: URL(fileURLWithPath: path), duration: 300)
    }

    func testReadsATrackByItsPath() async throws {
        try self.analyse("1")
        let connection = try S.open(self.database)
        try connection.execute("insert into djmdKey (ID, ScaleName) values ('k', 'Am')")
        try connection.execute("insert into djmdArtist (ID, Name) values ('a', 'Artist')")
        try connection.execute("insert into djmdGenre (ID, Name) values ('g', 'Psy-Trance')")
        try connection.execute("update djmdContent set KeyID = 'k', ArtistID = 'a', GenreID = 'g', BPM = 14000 where ID = '1'")

        let deck = try await self.deck(self.lookup(), "/Music/a.flac")
        XCTAssertEqual(deck.title, "Artist - Title")
        XCTAssertEqual(deck.camelot, "8A")
        XCTAssertEqual(deck.genre, "Psy-Trance")
        XCTAssertEqual(deck.bpm, 140)
        XCTAssertEqual(deck.duration, 300)
        XCTAssertEqual(try XCTUnwrap(deck.grid).time(ofBeat: 0), 0.2, accuracy: 0.0001)
        XCTAssertEqual(deck.phrases?.phrases.map(\.kind), [.intro, .chorus])
    }

    func testMatchesADecomposedPath() async throws {
        try S.open(self.database).execute(
            "update djmdContent set FolderPath = ? where ID = '1'", ["/Music/Café.flac".decomposedStringWithCanonicalMapping]
        )
        let deck = try await self.deck(self.lookup(), "/Music/Café.flac".precomposedStringWithCanonicalMapping)
        XCTAssertEqual(deck.title, "Title")
    }

    func testShiftsTheGridOfAnMP3() async throws {
        let mp3 = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "tagged-v24", withExtension: "mp3", subdirectory: "Library"))
        let padding = EncoderPadding.seconds(for: mp3)
        XCTAssertGreaterThan(padding, 0.01)
        try self.analyse("1", firstBeat: 0.5)
        let deck = try await self.lookup().deck(path: "/Music/a.flac", url: mp3, duration: 10)
        XCTAssertEqual(try XCTUnwrap(deck.grid).time(ofBeat: 0), 0.5 - padding, accuracy: 0.0001)
    }

    func testUnknownAndUnanalysedFilesHaveNoGrid() async throws {
        let lookup = self.lookup()
        let unanalysed = try await self.deck(lookup, "/Music/a.flac")
        XCTAssertEqual(unanalysed.title, "Title")
        XCTAssertNil(unanalysed.grid)
        let unknown = try await self.deck(lookup, "/Music/New Song.flac")
        XCTAssertEqual(unknown.title, "New Song")
        XCTAssertNil(unknown.grid)
    }

    func testReadsTheDatabaseAgainOnlyWhenItMayHaveMore() async throws {
        try self.analyse("1")
        let lookup = self.lookup()
        _ = try await self.deck(lookup, "/Music/a.flac")
        _ = try await self.deck(lookup, "/Music/a.flac")
        XCTAssertEqual(self.opened.withLock { $0 }, 1)

        try S.open(self.database).execute(
            "insert into djmdContent (ID, FolderPath, Title, rb_local_deleted) values ('2', '/Music/b.flac', 'Later', 0)"
        )
        let added = try await self.deck(lookup, "/Music/b.flac")
        XCTAssertEqual(added.title, "Later")
        XCTAssertNil(added.grid)
        try self.analyse("2")
        let analysed = try await self.deck(lookup, "/Music/b.flac")
        XCTAssertNotNil(analysed.grid, "analysed after it was first looked up")
    }

    func testNoFolderAndNoKeyThrow() async {
        let folder = self.folder
        await self.assertFails(RekordboxTrackLookup(folder: { nil }, database: { _ in nil }), .noFolder)
        await self.assertFails(RekordboxTrackLookup(folder: { folder }, database: { _ in nil }), .noDatabase)
        let missing = RekordboxDatabase(
            file: self.folder.appendingPathComponent("none.db"), key: S.key, backupFolder: self.folder
        )
        await self.assertFails(RekordboxTrackLookup(folder: { folder }, database: { _ in missing }), .noDatabase)
    }

    private func assertFails(_ lookup: RekordboxTrackLookup, _ failure: RekordboxTrackLookup.Failure, line: UInt = #line) async {
        do {
            _ = try await self.deck(lookup, "/Music/a.flac")
            XCTFail("expected \(failure)", line: line)
        } catch {
            XCTAssertEqual(error as? RekordboxTrackLookup.Failure, failure, line: line)
        }
    }
}
