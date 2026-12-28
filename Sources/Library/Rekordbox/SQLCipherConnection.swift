import Foundation

enum RekordboxDatabaseError: Error, Equatable {
    /// Another program has it open.
    case inUse
    case unknownStructure
    case cannotOpen(String)
    /// The write failed or did not check out, and nothing of it was kept.
    case undone(String)
}

/// One connection to an encrypted SQLite file. Not Sendable: opened, used and closed inside one call.
final class SQLCipherConnection {
    enum Mode {
        case readOnly, readWrite, create
        /// `.inUse` while anything else has the file open, even idle; nothing can open it until this connection closes.
        case exclusive

        fileprivate var flags: Int32 {
            switch self {
            case .readOnly: SQLITE_OPEN_READONLY
            case .readWrite, .exclusive: SQLITE_OPEN_READWRITE
            case .create: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
            }
        }
    }

    private let handle: OpaquePointer
    private let key: String

    init(file: URL, key: String, mode: Mode) throws(RekordboxDatabaseError) {
        var opened: OpaquePointer?
        let code = sqlite3_open_v2(file.path, &opened, mode.flags, nil)
        guard let opened, code == SQLITE_OK else {
            sqlite3_close_v2(opened)
            throw Self.error(code)
        }
        self.handle = opened
        self.key = key
        sqlite3_busy_timeout(opened, 1000)
        _ = try self.query("pragma key = '\(key.replacingOccurrences(of: "'", with: "''"))'")
        if mode == .exclusive {
            // Before the first read: later, an idle connection elsewhere would go unnoticed.
            _ = try self.query("pragma locking_mode = exclusive")
        }
        // The key is only checked when something is read.
        _ = try self.query("select count(*) from sqlite_master")
    }

    deinit {
        sqlite3_close_v2(self.handle)
    }

    /// The number of rows changed.
    @discardableResult
    func execute(_ sql: String, _ values: [String] = []) throws(RekordboxDatabaseError) -> Int {
        let before = sqlite3_total_changes(self.handle)
        _ = try self.run(sql, values)
        return Int(sqlite3_total_changes(self.handle) - before)
    }

    func query(_ sql: String) throws(RekordboxDatabaseError) -> [[String?]] {
        try self.run(sql, [])
    }

    /// Copies to a new file with the same key, including what is still in the `-wal` file.
    func backup(to file: URL) throws(RekordboxDatabaseError) {
        let copy = try SQLCipherConnection(file: file, key: self.key, mode: .create)
        guard let backup = sqlite3_backup_init(copy.handle, "main", self.handle, "main") else {
            throw Self.error(sqlite3_errcode(copy.handle))
        }
        let code = withExtendedLifetime(copy) {
            sqlite3_backup_step(backup, -1)
            return sqlite3_backup_finish(backup)
        }
        guard code == SQLITE_OK else { throw Self.error(code) }
    }

    private func run(_ sql: String, _ values: [String]) throws(RekordboxDatabaseError) -> [[String?]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        var code = sqlite3_prepare_v2(self.handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK else { throw Self.error(code) }
        // SQLite copies the text: Swift's pointer ends with the call.
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            code = sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient)
            guard code == SQLITE_OK else { throw Self.error(code) }
        }
        var rows: [[String?]] = []
        while true {
            code = sqlite3_step(statement)
            guard code == SQLITE_ROW else { break }
            rows.append((0 ..< sqlite3_column_count(statement)).map { column in
                sqlite3_column_text(statement, column).map { String(cString: $0) }
            })
        }
        guard code == SQLITE_DONE else { throw Self.error(code) }
        return rows
    }

    /// SQLite's general text for the code: its detailed message can quote the SQL, and so the key.
    private static func error(_ code: Int32) -> RekordboxDatabaseError {
        switch code & 0xFF {
        case SQLITE_BUSY, SQLITE_LOCKED: .inUse
        default: .cannotOpen("\(sqlite3_errstr(code).map { String(cString: $0) } ?? "error") (\(code))")
        }
    }
}
