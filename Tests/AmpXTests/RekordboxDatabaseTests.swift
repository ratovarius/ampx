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
        let path = try XCTUnwrap(tracks.first).path
        XCTAssertEqual(Array(path.unicodeScalars), Array(path.precomposedStringWithCanonicalMapping.unicodeScalars))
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
        try self.assertUnknown("alter table djmdCue add column New INTEGER")
        try self.assertUnknown("drop table djmdColor")
        try self.assertUnknown("alter table djmdMixerParam add column Extra INTEGER")
    }

    // MARK: - Details

    func testReadsEveryDetail() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/Music/a.mp3", 4)])
        let connection = try S.open(database)
        try connection.execute("insert into djmdKey (ID, ScaleName) values ('k', 'Am')")
        try connection.execute("insert into djmdLabel (ID, Name) values ('l', 'Label')")
        try connection.execute("insert into djmdArtist (ID, Name) values ('a', 'Artist'), ('r', 'Remixer'), ('c', 'Composer')")
        try connection.execute("insert into djmdColor (ID, Commnt) values ('1', 'Pink')")
        try connection.execute(
            """
            update djmdContent set FileSize = 9000000000, Length = 361, BPM = 12750, KeyID = 'k', DJPlayCount = 7, LabelID = 'l',
                ArtistID = 'a', RemixerID = 'r', ComposerID = 'c', ColorID = '1', Subtitle = 'Extended', TrackNo = 3, DiscNo = 2,
                AnalysisDataPath = '/PIONEER/USBANLZ/ab/cd/ANLZ0000.DAT'
            """
        )
        XCTAssertEqual(try database.readTracks(), [RekordboxDatabaseDetails(
            path: "/Music/a.mp3", size: 9_000_000_000, duration: 361, bpm: 127.5, tonality: "Am", rating: 4, playCount: 7,
            label: "Label", remixer: "Remixer", composer: "Composer", grouping: "Pink", mix: "Extended",
            title: "Title", artist: "Artist", trackNumber: 3, discNumber: 2,
            analysisPath: "/PIONEER/USBANLZ/ab/cd/ANLZ0000.DAT", cues: []
        )])
    }

    func testMissingDetailsAreNil() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/Music/a.mp3", nil)])
        try S.open(database).execute("update djmdContent set BPM = 0, KeyID = '0', ColorID = '0', Subtitle = '', Title = null")
        XCTAssertEqual(try database.readTracks(), [RekordboxDatabaseDetails(
            path: "/Music/a.mp3", size: nil, duration: nil, bpm: nil, tonality: nil, rating: 0, playCount: 0,
            label: nil, remixer: nil, composer: nil, grouping: nil, mix: nil,
            title: "", artist: "", trackNumber: 0, discNumber: 0, analysisPath: nil, cues: []
        )])
    }

    private func cues(_ values: [String]) throws -> [RekordboxCue] {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 0), ("2", "/b.mp3", 0)])
        let connection = try S.open(database)
        for (index, value) in values.enumerated() {
            try connection.execute(
                "insert into djmdCue (ID, ContentID, Kind, InMsec, OutMsec, Comment, rb_local_deleted) values ('\(index)', '1', \(value))"
            )
        }
        let tracks = try database.readTracks()
        XCTAssertEqual(tracks.first { $0.path == "/b.mp3" }?.cues, [])
        return try XCTUnwrap(tracks.first { $0.path == "/a.mp3" }).cues
    }

    func testReadsEveryCueSlot() throws {
        let kinds = [10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0]
        let cues = try self.cues(kinds.map { "\($0), \($0)500, -1, null, 0" } + ["1, 9000, -1, 'deleted', 1", "0, 100, -1, 'first', 0"])
        XCTAssertEqual(cues.map(\.number), [-1, -1, 0, 1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(cues.map(\.start), [0.1, 0.5, 1.5, 2.5, 3.5, 5.5, 6.5, 7.5, 8.5, 9.5])
        XCTAssertEqual(cues.prefix(2).map(\.name), ["first", ""])
        XCTAssertTrue(cues.allSatisfy { $0.type == 0 && $0.end == nil })
    }

    func testReadsALoop() throws {
        XCTAssertEqual(try self.cues(["1, 5000, 9000, 'Loop', 0"]), [RekordboxCue(number: 0, type: 4, start: 5, end: 9, name: "Loop")])
    }

    func testDetailsSkipDeletedTracks() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 3), ("2", "/b.mp3", 4)])
        try S.open(database).execute("update djmdContent set rb_local_deleted = 1 where ID = '2'")
        XCTAssertEqual(try database.readTracks().map(\.path), ["/a.mp3"])
    }

    /// The levels of `/a.mp3`, whose mixer rows are `(GainHigh, GainLow, PeakHigh, PeakLow, rb_local_deleted)`.
    private func level(_ rows: [String]) throws -> RekordboxLevel? {
        let database = try S.make(in: self.folder.appendingPathComponent(UUID().uuidString), tracks: [("1", "/a.mp3", 3)])
        let connection = try S.open(database)
        for (index, row) in rows.enumerated() {
            try connection.execute(
                """
                insert into djmdMixerParam (ID, ContentID, GainHigh, GainLow, PeakHigh, PeakLow, rb_local_deleted)
                values ('\(index)', '1', \(row))
                """
            )
        }
        let tracks = try database.readTracks()
        XCTAssertEqual(tracks.map(\.title), ["Title"])
        return tracks.first?.level
    }

    /// Better mixes spec § Data. A level is a 32-bit float in two halves.
    func testReadsGainAndPeak() throws {
        XCTAssertEqual(try self.level(["16320, 0, 16128, 0, 0"]), RekordboxLevel(gain: 1.5, peak: 0.5))
        XCTAssertEqual(try self.level(["16320, 0, 16128, 0, null", "16320, 0, 16128, 0, 0"]), RekordboxLevel(gain: 1.5, peak: 0.5))
        let low = try XCTUnwrap(self.level(["16256, 65530, 16256, 0, 0"]))
        XCTAssertEqual(low.gain, Double(Float(bitPattern: 0x3F80_FFFA)))
    }

    func testUnexpectedLevelIsNoData() throws {
        XCTAssertNil(try self.level([]))
        for halves in [
            "0, 0, 16128, 0",
            "32704, 0, 16128, 0",
            "16320, 70000, 16128, 0",
            "16320, -1, 16128, 0",
            "16320, null, 16128, 0",
            "16320, 0, 0, 0",
            "16320, 0, 16800, 0",
            "16900, 0, 16128, 0",
        ] {
            XCTAssertNil(try self.level([halves + ", 0"]), halves)
        }
        XCTAssertNil(try self.level(["16320, 0, 16128, 0, 0", "16256, 0, 16128, 0, 0"]), "two levels for one track")
        XCTAssertNil(try self.level(["16320, 0, 16128, 0, 1"]), "deleted")
    }

    // MARK: - Writing

    private func write(_ stars: [String: Int], to database: RekordboxDatabase) throws -> [RekordboxDatabaseRating] {
        try database.write { _ in
            stars.sorted { $0.key < $1.key }.map { RekordboxDatabaseRating(trackID: $0.key, rowID: UUID(), stars: $0.value) }
        }
    }

    /// Every column of every row, by table and key.
    private func dump(_ database: RekordboxDatabase) throws -> [String: [String: String?]] {
        let connection = try S.open(database)
        var result: [String: [String: String?]] = [:]
        for table in ["djmdContent", "agentRegistry", "djmdProperty"] {
            let columns = try connection.query("pragma table_info(\(table))").compactMap { $0[1] }
            for row in try connection.query("select * from \(table)") {
                result["\(table) \(row[0] ?? "")"] = Dictionary(uniqueKeysWithValues: zip(columns, row))
            }
        }
        return result
    }

    private func backups(_ database: RekordboxDatabase) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: database.backupFolder.path)) ?? []).sorted()
    }

    func testWritesOnlyTheRatingAndItsBookkeeping() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5), ("2", "/b.mp3", 3)])
        var expected = try self.dump(database)
        XCTAssertEqual(try self.write(["1": 2], to: database).map(\.stars), [2])

        let after = try self.dump(database)
        for (key, column, value) in [
            ("djmdContent 1", "Rating", "2"), ("djmdContent 1", "TrackInfoUpdated", "5"), ("djmdContent 1", "rb_local_usn", "101"),
            ("djmdContent 1", "rb_data_status", "0"), ("agentRegistry localUpdateCount", "int_1", "101"),
        ] {
            expected[key]?[column] = value
        }
        for key in ["djmdContent 1", "agentRegistry localUpdateCount"] {
            let stamp = try XCTUnwrap(after[key]?["updated_at"] ?? nil)
            XCTAssertNotNil(stamp.wholeMatch(of: /\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} \+00:00/), stamp)
            expected[key]?["updated_at"] = stamp
        }
        XCTAssertEqual(after, expected)
        XCTAssertEqual(
            try S.open(database)
                .query("select typeof(Rating), typeof(TrackInfoUpdated), typeof(rb_local_usn) from djmdContent where ID = '1'"),
            [["integer", "text", "integer"]]
        )
    }

    func testDecidesFromTheRatingsItIsAboutToChange() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        var seen: [Int] = []
        _ = try database.write { tracks in
            seen = tracks.map(\.rating)
            return []
        }
        XCTAssertEqual(seen, [5])
    }

    func testEachTrackTakesTheNextCounterValue() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a", 1), ("2", "/b", 1), ("3", "/c", 1)])
        _ = try self.write(["1": 2, "2": 3, "3": 4], to: database)
        XCTAssertEqual(
            try S.open(database).query("select rb_local_usn, Rating from djmdContent order by ID"), [
                ["101", "2"],
                ["102", "3"],
                ["103", "4"],
            ]
        )
    }

    func testClearedRatingAndFirstEdit() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        try S.open(database).execute("update djmdContent set TrackInfoUpdated = null")
        _ = try self.write(["1": 0], to: database)
        XCTAssertEqual(try S.open(database).query("select Rating, TrackInfoUpdated from djmdContent"), [["0", "1"]])
    }

    func testCloudTrackIsMarkedForUpload() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        try S.open(database).execute("update djmdContent set usn = 7")
        _ = try self.write(["1": 2], to: database)
        XCTAssertEqual(try S.open(database).query("select rb_data_status from djmdContent"), [["257"]])
    }

    func testRefusesWhileOpenElsewhere() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        let other = try S.open(database)
        XCTAssertThrowsError(try self.write(["1": 2], to: database)) { XCTAssertEqual($0 as? RekordboxDatabaseError, .inUse) }
        XCTAssertEqual(try other.query("select Rating from djmdContent"), [["5"]])
        XCTAssertEqual(self.backups(database), [])
    }

    func testNothingToWriteMakesNoBackup() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        let before = try self.dump(database)
        XCTAssertEqual(try self.write([String: Int](), to: database), [])
        XCTAssertEqual(try self.dump(database), before)
        XCTAssertEqual(self.backups(database), [])
    }

    func testFirstWriteOfTheDayBacksUp() throws {
        var database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        database.now = { LibraryTestSupport.fixedDate }
        _ = try self.write(["1": 2], to: database)
        _ = try self.write(["1": 3], to: database)
        let names = self.backups(database)
        XCTAssertEqual(names.count, 1)
        let name = try XCTUnwrap(names.first)
        XCTAssertNotNil(name.wholeMatch(of: /master-2023-11-1[45]\.db/), name)
        let backup = RekordboxDatabase(file: database.backupFolder.appendingPathComponent(name), key: S.key, backupFolder: self.folder)
        XCTAssertEqual(try backup.readRatings().map(\.rating), [5])
    }

    func testKeepsTheLastFiveBackups() throws {
        var database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        try FileManager.default.createDirectory(at: database.backupFolder, withIntermediateDirectories: true)
        try Data().write(to: database.backupFolder.appendingPathComponent("mine.txt"))
        var made: [String] = []
        for day in 0 ..< 7 {
            database.now = { LibraryTestSupport.fixedDate.addingTimeInterval(Double(day) * 86400) }
            _ = try self.write(["1": day % 5], to: database)
            made = Array(Set(made + self.backups(database))).sorted()
        }
        XCTAssertEqual(made.count, 8)
        XCTAssertEqual(self.backups(database), made.filter { $0.hasPrefix("master-") }.suffix(5) + ["mine.txt"])
    }

    /// As after a crash: the last changes are only in the `-wal` file.
    func testBackupHasRatingsLeftInTheWAL() throws {
        let running = try S.make(in: self.folder.appendingPathComponent("running"), tracks: [("1", "/a.mp3", 5), ("2", "/b.mp3", 5)])
        let connection = try S.open(running)
        try connection.execute("update djmdContent set Rating = 1")
        let folder = self.folder.appendingPathComponent("crashed")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for suffix in ["", "-wal"] {
            try FileManager.default.copyItem(atPath: running.file.path + suffix, toPath: folder.path + "/master.db" + suffix)
        }
        withExtendedLifetime(connection) {}
        let crashed = RekordboxDatabase(
            file: folder.appendingPathComponent("master.db"), key: S.key, backupFolder: folder.appendingPathComponent("backups")
        )
        _ = try self.write(["1": 4], to: crashed)
        XCTAssertEqual(try S.ratings(crashed), ["1": "4", "2": "1"])
        let name = try XCTUnwrap(self.backups(crashed).first)
        let backup = RekordboxDatabase(file: crashed.backupFolder.appendingPathComponent(name), key: S.key, backupFolder: folder)
        XCTAssertEqual(try S.ratings(backup), ["1": "1", "2": "1"])
    }

    private func assertUndone(_ stars: [String: Int], in database: RekordboxDatabase, line: UInt = #line) throws {
        let before = try self.dump(database)
        XCTAssertThrowsError(try self.write(stars, to: database), line: line) {
            guard case .undone = $0 as? RekordboxDatabaseError else { return XCTFail("\($0)", line: line) }
        }
        XCTAssertEqual(try self.dump(database), before, line: line)
    }

    func testFailedBackupWritesNothing() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        try Data().write(to: database.backupFolder)
        try self.assertUndone(["1": 2], in: database)
    }

    func testUnknownTrackUndoesEverything() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        try self.assertUndone(["1": 2, "9": 2], in: database)
    }

    func testUnknownStructureIsNeverWritten() throws {
        let database = try S.make(in: self.folder, tracks: [("1", "/a.mp3", 5)])
        try S.open(database).execute("update djmdProperty set DBVersion = '6001'")
        let before = try self.dump(database)
        XCTAssertThrowsError(try self.write(["1": 2], to: database)) { XCTAssertEqual($0 as? RekordboxDatabaseError, .unknownStructure) }
        XCTAssertEqual(try self.dump(database), before)
        XCTAssertEqual(self.backups(database), [])
    }
}
