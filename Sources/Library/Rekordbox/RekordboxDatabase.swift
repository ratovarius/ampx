import CryptoKit
import Foundation

struct RekordboxDatabaseTrack: Sendable, Equatable {
    let id: String
    /// NFC.
    let path: String
    let rating: Int
}

struct RekordboxDatabaseRating: Sendable, Equatable {
    let trackID: String
    /// The library row it comes from.
    let rowID: UUID
    let stars: Int
}

/// The ratings in rekordbox's own database (direct ratings spec). The only code that knows its SQL.
struct RekordboxDatabase: Sendable {
    static let fileName = "master.db"

    let file: URL
    let key: String
    let backupFolder: URL
    var now: @Sendable () -> Date = { Date() }

    /// Works while rekordbox is open.
    func readRatings() throws(RekordboxDatabaseError) -> [RekordboxDatabaseTrack] {
        let connection = try SQLCipherConnection(file: self.file, key: self.key, mode: .readOnly)
        try Self.recognise(connection)
        return try Self.tracks(connection)
    }

    /// `decide` gets the ratings as they are, with the database held. Returns what was written.
    func write(
        _ decide: ([RekordboxDatabaseTrack]) -> [RekordboxDatabaseRating]
    ) throws(RekordboxDatabaseError) -> [RekordboxDatabaseRating] {
        let connection = try SQLCipherConnection(file: self.file, key: self.key, mode: .exclusive)
        try Self.recognise(connection)
        let tracks = try Self.tracks(connection)
        let ratings = decide(tracks)
        guard !ratings.isEmpty else { return [] }
        do {
            try self.backUpOncePerDay(connection)
            try connection.execute("begin immediate")
            for rating in ratings {
                try Self.write(rating, connection)
            }
            try Self.check(ratings, before: tracks, connection)
            try connection.execute("commit")
        } catch {
            _ = try? connection.execute("rollback")
            throw .undone(String(describing: error))
        }
        return ratings
    }

    /// What rekordbox 7.3.0 changes when a rating is edited there. 257 marks a cloud-synced track for upload.
    private static func write(_ rating: RekordboxDatabaseRating, _ connection: SQLCipherConnection) throws {
        let counted = try connection.execute(
            """
            update agentRegistry set int_1 = int_1 + 1, updated_at = strftime('%Y-%m-%d %H:%M:%f +00:00', 'now')
            where registry_id = 'localUpdateCount'
            """
        )
        let rated = try connection.execute(
            """
            update djmdContent set Rating = ?, TrackInfoUpdated = cast(coalesce(TrackInfoUpdated, '0') + 1 as text),
                rb_data_status = case when coalesce(usn, 0) != 0 then 257 else 0 end,
                rb_local_usn = (select int_1 from agentRegistry where registry_id = 'localUpdateCount'),
                updated_at = strftime('%Y-%m-%d %H:%M:%f +00:00', 'now')
            where ID = ?
            """,
            [String(rating.stars), rating.trackID]
        )
        guard counted == 1, rated == 1 else { throw RekordboxDatabaseError.undone("a rating changed \(rated) tracks") }
    }

    private static func check(
        _ ratings: [RekordboxDatabaseRating], before: [RekordboxDatabaseTrack], _ connection: SQLCipherConnection
    ) throws {
        let stars = Dictionary(ratings.map { ($0.trackID, $0.stars) }, uniquingKeysWith: { _, last in last })
        let expected = before.map { RekordboxDatabaseTrack(id: $0.id, path: $0.path, rating: stars[$0.id] ?? $0.rating) }
        guard try self.tracks(connection) == expected else { throw RekordboxDatabaseError.undone("other tracks changed") }
        guard try connection.query("pragma integrity_check") == [["ok"]] else { throw RekordboxDatabaseError.undone("integrity check") }
    }

    // MARK: - Backups

    private static let keptBackups = 5

    /// Through SQLite, never as a file copy: closing another handle on the file would drop this connection's lock.
    private func backUpOncePerDay(_ connection: SQLCipherConnection) throws {
        let files = FileManager.default
        try files.createDirectory(at: self.backupFolder, withIntermediateDirectories: true)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let backup = self.backupFolder.appendingPathComponent("master-\(day.string(from: self.now())).db")
        guard !files.fileExists(atPath: backup.path) else { return }
        let partial = backup.appendingPathExtension("partial")
        try? files.removeItem(at: partial)
        try connection.backup(to: partial)
        try files.moveItem(at: partial, to: backup)
        let all = try files.contentsOfDirectory(atPath: self.backupFolder.path).filter { $0.hasPrefix("master-") && $0.hasSuffix(".db") }
        for name in all.sorted().dropLast(Self.keptBackups) {
            try files.removeItem(at: self.backupFolder.appendingPathComponent(name))
        }
    }

    private static func tracks(_ connection: SQLCipherConnection) throws(RekordboxDatabaseError) -> [RekordboxDatabaseTrack] {
        try connection.query("select ID, FolderPath, Rating from djmdContent where coalesce(rb_local_deleted, 0) = 0").compactMap { row in
            guard let id = row[0], let path = row[1] else { return nil }
            return RekordboxDatabaseTrack(id: id, path: path.precomposedStringWithCanonicalMapping, rating: row[2].flatMap { Int($0) } ?? 0)
        }
    }

    // MARK: - Structure

    private static let knownVersion = "6000"
    /// SHA-256 of the `table.name type` lines of `djmdContent` and `agentRegistry`, in rekordbox 7.3.0.
    private static let knownColumns = "2ad6933fb690328ce72be87dfcb109c8663efb7544c2772181058169879eb8e3"

    /// A trigger would change more than what AmpX writes, so a database with one is not known either.
    private static func recognise(_ connection: SQLCipherConnection) throws(RekordboxDatabaseError) {
        do {
            var columns: [String] = []
            for table in ["djmdContent", "agentRegistry"] {
                columns += try connection.query("pragma table_info(\(table))").map { "\(table).\($0[1] ?? "") \($0[2] ?? "")" }
            }
            let hash = SHA256.hash(data: Data(columns.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
            guard hash == self.knownColumns,
                  try connection.query("select DBVersion from djmdProperty") == [[self.knownVersion]],
                  try connection.query("select count(*) from sqlite_master where type = 'trigger'") == [["0"]],
                  try connection.query("select count(int_1) from agentRegistry where registry_id = 'localUpdateCount'") == [["1"]]
            else { throw RekordboxDatabaseError.unknownStructure }
        } catch RekordboxDatabaseError.inUse {
            throw .inUse
        } catch {
            throw .unknownStructure
        }
    }
}
