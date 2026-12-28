import CryptoKit
import Foundation

struct RekordboxDatabaseTrack: Sendable, Equatable {
    let id: String
    /// NFC.
    let path: String
    let rating: Int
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
