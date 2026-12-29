@testable import AmpX
import Foundation
import XCTest

/// An encrypted database with the structure of rekordbox 7.3.0's, version 6000 (direct ratings spec § Checks).
enum RekordboxDatabaseTestSupport {
    static let key = "test-key"
    static let contentColumns = """
    ID VARCHAR(255), FolderPath VARCHAR(255), FileNameL VARCHAR(255), FileNameS VARCHAR(255), Title VARCHAR(255), ArtistID
    VARCHAR(255), AlbumID VARCHAR(255), GenreID VARCHAR(255), BPM INTEGER, Length INTEGER, TrackNo INTEGER, BitRate INTEGER,
    BitDepth INTEGER, Commnt TEXT, FileType INTEGER, Rating INTEGER, ReleaseYear INTEGER, RemixerID VARCHAR(255), LabelID
    VARCHAR(255), OrgArtistID VARCHAR(255), KeyID VARCHAR(255), StockDate VARCHAR(255), ColorID VARCHAR(255), DJPlayCount
    INTEGER, ImagePath VARCHAR(255), MasterDBID VARCHAR(255), MasterSongID VARCHAR(255), AnalysisDataPath VARCHAR(255),
    SearchStr VARCHAR(255), FileSize INTEGER, DiscNo INTEGER, ComposerID VARCHAR(255), Subtitle VARCHAR(255), SampleRate
    INTEGER, DisableQuantize INTEGER, Analysed INTEGER, ReleaseDate VARCHAR(255), DateCreated VARCHAR(255), ContentLink
    INTEGER, Tag VARCHAR(255), ModifiedByRBM VARCHAR(255), HotCueAutoLoad VARCHAR(255), DeliveryControl VARCHAR(255),
    DeliveryComment VARCHAR(255), CueUpdated VARCHAR(255), AnalysisUpdated VARCHAR(255), TrackInfoUpdated VARCHAR(255),
    Lyricist VARCHAR(255), ISRC VARCHAR(255), SamplerTrackInfo INTEGER, SamplerPlayOffset INTEGER, SamplerGain FLOAT,
    VideoAssociate VARCHAR(255), LyricStatus INTEGER, ServiceID INTEGER, OrgFolderPath VARCHAR(255), Reserved1 TEXT,
    Reserved2 TEXT, Reserved3 TEXT, Reserved4 TEXT, ExtInfo TEXT, rb_file_id VARCHAR(255), DeviceID VARCHAR(255),
    rb_LocalFolderPath VARCHAR(255), SrcID VARCHAR(255), SrcTitle VARCHAR(255), SrcArtistName VARCHAR(255), SrcAlbumName
    VARCHAR(255), SrcLength INTEGER, UUID VARCHAR(255), rb_data_status INTEGER, rb_local_data_status INTEGER,
    rb_local_deleted TINYINT(1), rb_local_synced TINYINT(1), usn BIGINT, rb_local_usn BIGINT, created_at DATETIME,
    updated_at DATETIME
    """
    static let registryColumns = """
    registry_id VARCHAR(255), id_1 VARCHAR(255), id_2 VARCHAR(255), int_1 BIGINT, int_2 BIGINT, str_1 VARCHAR(255), str_2
    VARCHAR(255), date_1 DATETIME, date_2 DATETIME, text_1 TEXT, text_2 TEXT, created_at DATETIME, updated_at DATETIME
    """

    /// rekordbox's other tables that AmpX reads, by name; each ends with `commonColumns`.
    private static let detailTables = [
        ("djmdCue", """
        ContentID VARCHAR(255), InMsec INTEGER, InFrame INTEGER, InMpegFrame INTEGER, InMpegAbs INTEGER, OutMsec INTEGER, OutFrame
        INTEGER, OutMpegFrame INTEGER, OutMpegAbs INTEGER, Kind INTEGER, Color INTEGER, ColorTableIndex INTEGER, ActiveLoop INTEGER,
        Comment VARCHAR(255), BeatLoopSize INTEGER, CueMicrosec INTEGER, InPointSeekInfo VARCHAR(255), OutPointSeekInfo VARCHAR(255),
        ContentUUID VARCHAR(255)
        """),
        ("djmdKey", "ScaleName VARCHAR(255), Seq INTEGER"),
        ("djmdLabel", "Name VARCHAR(255)"),
        ("djmdArtist", "Name VARCHAR(255), SearchStr VARCHAR(255)"),
        ("djmdGenre", "Name VARCHAR(255)"),
        ("djmdColor", "ColorCode INTEGER, SortKey INTEGER, Commnt VARCHAR(255)"),
        ("djmdMixerParam", "ContentID VARCHAR(255), GainHigh INTEGER, GainLow INTEGER, PeakHigh INTEGER, PeakLow INTEGER"),
    ]
    private static let commonColumns = """
    UUID VARCHAR(255), rb_data_status INTEGER, rb_local_data_status INTEGER, rb_local_deleted TINYINT(1), rb_local_synced
    TINYINT(1), usn BIGINT, rb_local_usn BIGINT, created_at DATETIME, updated_at DATETIME
    """

    static func make(in folder: URL, tracks: [(id: String, path: String, rating: Int?)] = []) throws -> RekordboxDatabase {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = RekordboxDatabase(
            file: folder.appendingPathComponent(RekordboxDatabase.fileName), key: self.key,
            backupFolder: folder.appendingPathComponent("backups", isDirectory: true)
        )
        let connection = try SQLCipherConnection(file: database.file, key: self.key, mode: .create)
        _ = try connection.query("pragma journal_mode = wal")
        try connection.execute("create table djmdContent (\(self.contentColumns), primary key (ID))")
        try connection.execute("create table agentRegistry (\(self.registryColumns), primary key (registry_id))")
        for (table, columns) in self.detailTables {
            try connection.execute("create table \(table) (ID VARCHAR(255), \(columns), \(self.commonColumns), primary key (ID))")
        }
        try connection.execute("create table djmdProperty (DBID VARCHAR(255) primary key, DBVersion VARCHAR(255))")
        try connection.execute("insert into djmdProperty values ('1', '6000')")
        try connection.execute("insert into agentRegistry (registry_id, int_1) values ('localUpdateCount', 100), ('other', 7)")
        for track in tracks {
            try connection.execute(
                """
                insert into djmdContent (ID, FolderPath, Title, Rating, TrackInfoUpdated, rb_local_deleted, rb_local_usn, updated_at)
                values (?, ?, 'Title', \(track.rating.map(String.init) ?? "null"), '4', 0, 50, '2026-01-01 00:00:00.000 +00:00')
                """,
                [track.id, track.path]
            )
        }
        return database
    }

    static func open(_ database: RekordboxDatabase) throws -> SQLCipherConnection {
        try SQLCipherConnection(file: database.file, key: self.key, mode: .readWrite)
    }

    /// `ID: Rating` as stored, for the tracks that are not deleted.
    static func ratings(_ database: RekordboxDatabase) throws -> [String: String?] {
        try Dictionary(uniqueKeysWithValues: self.open(database).query("select ID, Rating from djmdContent").map { ($0[0] ?? "", $0[1]) })
    }
}
