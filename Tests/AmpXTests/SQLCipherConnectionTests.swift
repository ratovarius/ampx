@testable import AmpX
import SwiftData
import XCTest

final class SQLCipherConnectionTests: XCTestCase {
    private typealias T = LibraryTestSupport
    private var file: URL!

    override func setUpWithError() throws {
        self.file = try T.temporaryDirectory(self).appendingPathComponent("test.db")
    }

    private func makeFile() throws {
        let connection = try SQLCipherConnection(file: self.file, key: "test-key", mode: .create)
        try connection.execute("create table names (name text)")
        XCTAssertEqual(try connection.execute("insert into names values (?)", ["ñ"]), 1)
    }

    func testWritesAndReadsAnEncryptedFile() throws {
        try self.makeFile()
        XCTAssertEqual(
            try SQLCipherConnection(file: self.file, key: "test-key", mode: .readWrite).query("select name, null from names"),
            [["ñ", nil]]
        )
        XCTAssertNotEqual(try Data(contentsOf: self.file).prefix(15), Data("SQLite format 3".utf8))
    }

    func testWrongKeyCannotOpen() throws {
        try self.makeFile()
        XCTAssertThrowsError(try SQLCipherConnection(file: self.file, key: "it's wrong", mode: .readOnly)) {
            guard case .cannotOpen = $0 as? RekordboxDatabaseError else { return XCTFail("\($0)") }
        }
    }

    func testMissingFileIsNotCreated() {
        for mode in [SQLCipherConnection.Mode.readOnly, .readWrite] {
            XCTAssertThrowsError(try SQLCipherConnection(file: self.file, key: "test-key", mode: mode)) {
                guard case .cannotOpen = $0 as? RekordboxDatabaseError else { return XCTFail("\($0)") }
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.file.path))
    }

    func testReadsWALFileOpenOrClosedElsewhere() throws {
        try self.makeFile()
        do {
            let other = try SQLCipherConnection(file: self.file, key: "test-key", mode: .readWrite)
            XCTAssertEqual(try other.query("pragma journal_mode = wal"), [["wal"]])
            try other.execute("insert into names values ('b')")
            XCTAssertEqual(
                try SQLCipherConnection(file: self.file, key: "test-key", mode: .readOnly).query("select count(*) from names"), [["2"]]
            )
        }
        XCTAssertEqual(
            try SQLCipherConnection(file: self.file, key: "test-key", mode: .readOnly).query("select count(*) from names"), [["2"]]
        )
    }

    func testBackupOpensWithTheSameKey() throws {
        try self.makeFile()
        let copy = self.file.deletingLastPathComponent().appendingPathComponent("copy.db")
        try SQLCipherConnection(file: self.file, key: "test-key", mode: .readOnly).backup(to: copy)
        XCTAssertEqual(try SQLCipherConnection(file: copy, key: "test-key", mode: .readOnly).query("select name from names"), [["ñ"]])
    }

    func testSwiftDataStillWorksBesideIt() throws {
        try self.makeFile()
        let connection = try SQLCipherConnection(file: self.file, key: "test-key", mode: .readWrite)
        let container = try LibraryContainerFactory.make(url: self.file.deletingLastPathComponent().appendingPathComponent("Library.store"))
        try T.seedRoot(container, id: UUID())
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<LibraryRoot>()), 1)
        XCTAssertEqual(try connection.query("select name from names"), [["ñ"]])
    }
}
