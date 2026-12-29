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

/// What rekordbox's database says about a track, except its beatgrid (direct sync spec).
struct RekordboxDatabaseDetails: Sendable, Equatable {
    /// As stored.
    let path: String
    let size: Int64?
    let duration: Double?
    /// nil before the track is analyzed.
    let bpm: Double?
    let tonality: String?
    let rating, playCount: Int
    let label, remixer, composer, grouping, mix: String?
    let title, artist: String
    let trackNumber, discNumber: Int
    /// The `.DAT` file, from rekordbox's `share` folder: `/PIONEER/USBANLZ/…/ANLZ0000.DAT`.
    let analysisPath: String?
    let cues: [RekordboxCue]
    /// nil when rekordbox has none or it isn't one AmpX understands.
    var level: RekordboxLevel?
    var genre: String?
}

/// Tracks and ratings in rekordbox's own database (direct ratings and direct sync specs). The only code that knows its SQL.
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

    /// Works while rekordbox is open.
    func readTracks() throws(RekordboxDatabaseError) -> [RekordboxDatabaseDetails] {
        let connection = try SQLCipherConnection(file: self.file, key: self.key, mode: .readOnly)
        // One transaction, so no track has half of a change.
        try connection.execute("begin")
        try Self.recognise(connection)
        let cues = try Self.cues(connection)
        let levels = try Self.levels(connection)
        let rows = try connection.query(
            """
            select c.ID, c.FolderPath, c.FileSize, c.Length, c.BPM, k.ScaleName, c.Rating, c.DJPlayCount, l.Name, r.Name, o.Name,
                g.Commnt, c.Subtitle, c.Title, a.Name, c.TrackNo, c.DiscNo, c.AnalysisDataPath, n.Name
            from djmdContent c
                left join djmdKey k on k.ID = c.KeyID
                left join djmdLabel l on l.ID = c.LabelID
                left join djmdArtist r on r.ID = c.RemixerID
                left join djmdArtist o on o.ID = c.ComposerID
                left join djmdArtist a on a.ID = c.ArtistID
                left join djmdColor g on g.ID = c.ColorID
                left join djmdGenre n on n.ID = c.GenreID
            where coalesce(c.rb_local_deleted, 0) = 0
            """
        )
        try connection.execute("commit")
        return rows.compactMap { row in
            guard let id = row[0], let path = row[1] else { return nil }
            func text(_ column: Int) -> String? {
                row[column].flatMap { $0.isEmpty ? nil : $0 }
            }
            func number(_ column: Int) -> Int {
                row[column].flatMap { Int($0) } ?? 0
            }
            return RekordboxDatabaseDetails(
                path: path, size: row[2].flatMap { Int64($0) }, duration: row[3].flatMap { Double($0) },
                bpm: number(4) > 0 ? Double(number(4)) / 100 : nil, tonality: text(5), rating: number(6), playCount: number(7),
                label: text(8), remixer: text(9), composer: text(10), grouping: text(11), mix: text(12),
                title: row[13] ?? "", artist: row[14] ?? "", trackNumber: number(15), discNumber: number(16),
                analysisPath: text(17), cues: cues[id] ?? [], level: levels[id], genre: text(18)
            )
        }
    }

    /// By track, in the order of their slots.
    private static func cues(_ connection: SQLCipherConnection) throws(RekordboxDatabaseError) -> [String: [RekordboxCue]] {
        var cues: [String: [RekordboxCue]] = [:]
        for row in try connection.query(
            "select ContentID, Kind, InMsec, OutMsec, Comment from djmdCue where coalesce(rb_local_deleted, 0) = 0"
        ) {
            guard let track = row[0], let slot = row[1].flatMap({ Int($0) }).flatMap(self.cueNumber),
                  let start = row[2].flatMap({ Double($0) })
            else { continue }
            let end = row[3].flatMap { Double($0) }.flatMap { $0 > 0 ? $0 / 1000 : nil }
            cues[track, default: []].append(
                RekordboxCue(number: slot, type: end == nil ? 0 : 4, start: start / 1000, end: end, name: row[4] ?? "")
            )
        }
        return cues.mapValues { $0.sorted { ($0.number, $0.start) < ($1.number, $1.start) } }
    }

    /// By track. One with two different levels has none.
    private static func levels(_ connection: SQLCipherConnection) throws(RekordboxDatabaseError) -> [String: RekordboxLevel] {
        var levels: [String: RekordboxLevel?] = [:]
        for row in try connection.query(
            "select ContentID, GainHigh, GainLow, PeakHigh, PeakLow from djmdMixerParam where coalesce(rb_local_deleted, 0) = 0"
        ) {
            guard let track = row[0] else { continue }
            var level: RekordboxLevel?
            if let gain = self.factor(row[1], row[2]), let peak = self.factor(row[3], row[4]),
               (0.05 ... 20).contains(gain), (0.01 ... 10).contains(peak)
            {
                level = RekordboxLevel(gain: gain, peak: peak)
            }
            if let known = levels[track], known != level {
                level = nil
            }
            levels.updateValue(level, forKey: track)
        }
        return levels.compactMapValues(\.self)
    }

    /// A 32-bit float stored in two halves.
    private static func factor(_ high: String?, _ low: String?) -> Double? {
        guard let high = high.flatMap({ UInt16($0) }), let low = low.flatMap({ UInt16($0) }) else { return nil }
        return Double(Float(bitPattern: UInt32(high) << 16 | UInt32(low)))
    }

    /// `djmdCue.Kind`: 0 is a memory cue, 1 to 3 are hot cues A to C, 5 to 9 are D to H.
    private static func cueNumber(kind: Int) -> Int? {
        switch kind {
        case 0 ... 3: kind - 1
        case 5 ... 9: kind - 2
        default: nil
        }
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
    private static let knownTables = [
        "djmdContent", "agentRegistry", "djmdCue", "djmdKey", "djmdLabel", "djmdArtist", "djmdColor", "djmdMixerParam",
    ]
    /// SHA-256 of the `table.name type` lines of `knownTables`, in rekordbox 7.3.0.
    private static let knownColumns = "9a2cdf98009c510561c6a3c8c760caa96972d05b48bd2e45dbecab947381e922"

    /// A trigger would change more than what AmpX writes, so a database with one is not known either.
    private static func recognise(_ connection: SQLCipherConnection) throws(RekordboxDatabaseError) {
        do {
            var columns: [String] = []
            for table in self.knownTables {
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
