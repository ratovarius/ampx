@testable import AmpX
import XCTest

/// Reading and writing ratings in rekordbox's database (direct ratings spec § Writing safely).
final class RekordboxDatabaseTests: XCTestCase {
    private typealias S = RekordboxDatabaseTestSupport
    private var folder: URL!

    override func setUpWithError() throws {
        self.folder = try LibraryTestSupport.temporaryDirectory(self)
    }

    private func assertUnknown(_ sql: String, line: UInt = #line) throws {
        let folder = self.folder.appendingPathComponent(UUID().uuidString)
        let database = try S.make(in: folder, tracks: [("1", "/a.mp3", 3)])
        try S.open(database).execute(sql)
        XCTAssertThrowsError(try database.readRatings(), line: line) {
            XCTAssertEqual($0 as? RekordboxDatabaseError, .unknownStructure, line: line)
        }
    }

    // MARK: - Reading

    func testReadsPathAndRating() throws {
        let database = try S.make(in: self.folder, tracks: [
            ("1", "/Music/\("Ñandú".decomposedStringWithCanonicalMapping) #1.mp3", 3), ("2", "/Music/b.mp3", nil),
        ])
        let tracks = try database.readRatings().sorted { $0.id < $1.id }
        XCTAssertEqual(tracks, [
            RekordboxDatabaseTrack(id: "1", path: "/Music/Ñandú #1.mp3", rating: 3),
            RekordboxDatabaseTrack(id: "2", path: "/Music/b.mp3", rating: 0),
        ])
        XCTAssertEqual(
            Array(try XCTUnwrap(tracks.first).path.unicodeScalars), Array("/Music/Ñandú #1.mp3".precomposedStringWithCanonicalMapping.unicodeScalars)
        )
    }

    func testSkipsDeletedRows() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 3), ("2", "/b.mp3", 4)])
        try S.open(database).execute("update djmdContent set rb_local_deleted = 1 where ID = '2'")
        XCTAssertEqual(try database.readRatings().map(\.id), ["1"])
    }

    func testReadsWhileOpenElsewhere() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 3)])
        let other = try S.open(database)
        try other.execute("update djmdContent set Rating = 5")
        XCTAssertEqual(try database.readRatings().map(\.rating), [5])
        withExtendedLifetime(other) {}
    }

    func testUnknownStructuresAreRefused() throws {
        try self.assertUnknown("update djmdProperty set DBVersion = '6001'")
        try self.assertUnknown("alter table djmdContent add column New INTEGER")
        try self.assertUnknown("alter table djmdContent rename column Rating to Stars")
        try self.assertUnknown("alter table agentRegistry add column New INTEGER")
        try self.assertUnknown("create trigger t after update on djmdContent begin select 1; end")
        try self.assertUnknown("delete from agentRegistry where registry_id = 'localUpdateCount'")
        try self.assertUnknown("drop table djmdProperty")
    }
}
