@testable import AmpX
import XCTest

/// The collection made from rekordbox's database and analysis files (direct sync spec § What).
final class RekordboxDirectCollectionTests: XCTestCase {
    private typealias S = RekordboxDatabaseTestSupport
    private static let analysisPath = "/PIONEER/USBANLZ/ab/cd/ANLZ0000.DAT"

    private var folder: URL!
    private var database: RekordboxDatabase!
    private var collection: RekordboxDirectCollection!

    private var gridFile: URL {
        self.folder.appendingPathComponent("share" + Self.analysisPath)
    }

    override func setUpWithError() throws {
        self.folder = try LibraryTestSupport.temporaryDirectory(self)
        try self.make(tracks: [("1", "/Music/a.mp3", 3)])
        try S.open(self.database).execute(
            """
            update djmdContent set BPM = 12000, KeyID = 'k', FileSize = 100, Length = 60, AnalysisDataPath = '\(Self.analysisPath)'
            """
        )
        try S.open(self.database).execute("insert into djmdKey (ID, ScaleName) values ('k', 'Am')")
    }

    private func make(tracks: [(id: String, path: String, rating: Int?)]) throws {
        let database = try S.make(in: self.folder, tracks: tracks), folder = self.folder!
        self.database = database
        self.collection = RekordboxDirectCollection(folder: { folder }, database: { _ in database })
    }

    private func write(_ dat: Data, modified: Date = LibraryTestSupport.fixedDate) throws {
        try FileManager.default.createDirectory(at: self.gridFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try dat.write(to: self.gridFile)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: self.gridFile.path)
    }

    private func track() async throws -> RekordboxTrack {
        let tracks = try await self.collection.read().tracks
        XCTAssertEqual(tracks.count, 1)
        return try XCTUnwrap(tracks.first)
    }

    func testLocationIsWrittenAsRekordboxDoes() {
        XCTAssertEqual(
            RekordboxDirectCollection.location("/Music/\("Ñandú".decomposedStringWithCanonicalMapping) & Co [1] 100%.mp3"),
            "file://localhost/Music/%c3%91and%c3%ba%20%26%20Co%20%5b1%5d%20100%25.mp3"
        )
        XCTAssertEqual(
            RekordboxDirectCollection.location("/a/b's (x) #1, c+d.mp3"), "file://localhost/a/b%27s%20(x)%20#1,%20c+d.mp3"
        )
    }

    func testTracksCarryTheirLevel() async throws {
        try S.open(self.database).execute(
            "insert into djmdMixerParam (ID, ContentID, GainHigh, GainLow, PeakHigh, PeakLow) values ('1', '1', 16320, 0, 16128, 0)"
        )
        let track = try await self.track()
        XCTAssertEqual(track.level, RekordboxLevel(gain: 1.5, peak: 0.5))
    }

    func testEqualsTheExportOfTheSameTracks() async throws {
        try self.write(ANLZTestData.dat(beats: ANLZTestData.steadyBeats(16, bpm: 120, from: 165)))
        let connection = try S.open(self.database)
        try connection.execute("update djmdContent set FolderPath = '/Music/DJ/a & b.mp3', Title = 'One', TrackNo = 2, DJPlayCount = 5")
        try connection.execute("update djmdContent set LabelID = 'l', ArtistID = 'a', Subtitle = 'Dub'")
        try connection.execute("insert into djmdLabel (ID, Name) values ('l', 'Label')")
        try connection.execute("insert into djmdArtist (ID, Name) values ('a', 'Artist')")
        try connection.execute(
            "insert into djmdCue (ID, ContentID, Kind, InMsec, OutMsec, Comment) values ('1', '1', 5, 2165, -1, 'Drop'), ('2', '1', 1, 165, 4165, '')"
        )
        let export = try RekordboxCollectionParser.parse(Data(
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <DJ_PLAYLISTS Version="1.0.0"><PRODUCT Name="rekordbox" Version="7.3.0" Company="AlphaTheta"/><COLLECTION Entries="1">
            <TRACK TrackID="1" Name="One" Artist="Artist" Composer="" Grouping="" Size="100" TotalTime="60" DiscNumber="0" TrackNumber="2"
             AverageBpm="120.00" PlayCount="5" Rating="153" Location="file://localhost/Music/DJ/a%20%26%20b.mp3" Remixer="" Tonality="Am"
             Label="Label" Mix="Dub"><TEMPO Inizio="0.165" Bpm="120.00" Metro="4/4" Battito="1"/>
            <POSITION_MARK Name="" Type="4" Start="0.165" End="4.165" Num="0"/>
            <POSITION_MARK Name="Drop" Type="0" Start="2.165" Num="3"/></TRACK>
            </COLLECTION></DJ_PLAYLISTS>
            """.utf8
        ))
        let direct = try await self.collection.read()
        XCTAssertEqual(direct.tracks, export.tracks)
    }

    func testMissingOrDamagedGridIsUnknown() async throws {
        let missing = try await self.track()
        XCTAssertTrue(missing.keepsBeatGrid)
        XCTAssertEqual(missing.bpm, 120)
        XCTAssertEqual(missing.tonality, "Am")

        let good = ANLZTestData.dat(beats: ANLZTestData.steadyBeats(16, bpm: 120))
        try self.write(good.dropLast(20))
        let damaged = try await self.track()
        XCTAssertTrue(damaged.keepsBeatGrid)

        try self.write(good)
        let track = try await self.track()
        XCTAssertFalse(track.keepsBeatGrid)
        XCTAssertEqual(track.beatGrid, [RekordboxBeat(start: 0, bpm: 120, meter: "4/4", beat: 1)])
    }

    func testTrackWithoutAnalysisKeepsTheGrid() async throws {
        try S.open(self.database).execute("update djmdContent set AnalysisDataPath = null, BPM = 0")
        let track = try await self.track()
        XCTAssertTrue(track.keepsBeatGrid)
        XCTAssertNil(track.bpm)
    }

    func testNoBeatsIsAnEmptyGrid() async throws {
        try self.write(ANLZTestData.dat(beats: []))
        let track = try await self.track()
        XCTAssertFalse(track.keepsBeatGrid)
        XCTAssertEqual(track.beatGrid, [])
    }

    func testUnchangedGridFilesAreReadOnce() async throws {
        try self.write(ANLZTestData.dat(beats: ANLZTestData.steadyBeats(16, bpm: 120)))
        _ = try await self.track()
        let changed = ANLZTestData.dat(beats: ANLZTestData.steadyBeats(16, bpm: 125))
        try self.write(changed)
        let sameStamp = try await self.track()
        XCTAssertEqual(sameStamp.beatGrid.first?.bpm, 120)
        try self.write(changed, modified: LibraryTestSupport.fixedDate.addingTimeInterval(1))
        let newStamp = try await self.track()
        XCTAssertEqual(newStamp.beatGrid.first?.bpm, 125)
    }

    func testStreamingTracksAreLeftOut() async throws {
        try S.open(self.database).execute("insert into djmdContent (ID, FolderPath) values ('2', 'spotify:track:1')")
        let collection = try await self.collection.read()
        XCTAssertEqual(collection.tracks.map(\.path), ["/Music/a.mp3"])
        XCTAssertEqual(collection.droppedWithoutLocation, 1)
    }

    func testNoFolderIsAnError() async throws {
        let database = try XCTUnwrap(self.database)
        let collection = RekordboxDirectCollection(folder: { nil }, database: { _ in database })
        do {
            _ = try await collection.read()
            XCTFail("read without a folder")
        } catch {
            XCTAssertEqual(error as? RekordboxDatabaseError, .cannotOpen("no folder"))
        }
    }
}
