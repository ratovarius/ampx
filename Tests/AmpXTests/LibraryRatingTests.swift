@testable import AmpX
import SwiftData
import XCTest

/// Star ratings in the library (track ratings spec § How it fits).
final class LibraryRatingTests: XCTestCase {
    private typealias T = LibraryTestSupport
    private let root = UUID()
    private let a = UUID()
    private let b = UUID()
    private var container: ModelContainer!

    override func setUpWithError() throws {
        self.container = try LibraryContainerFactory.make(url: nil)
        try T.seedRoot(self.container, id: self.root)
        try T.seedTrack(self.container, id: self.a, rootID: self.root, path: "a.mp3")
        try T.seedTrack(self.container, id: self.b, rootID: self.root, path: "b.mp3")
    }

    private func track(_ id: UUID) throws -> LibraryTrack {
        try XCTUnwrap(ModelContext(self.container).fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id })
    }

    func testSetRatingStoresUserRatingAndPublishesOncePerRoot() async throws {
        let store = T.makeStore(self, container: self.container)
        var changes = await store.changes().makeAsyncIterator()

        try await store.setRating(4, rowIDs: [self.a, self.b])
        try await store.setRating(9, rowIDs: [self.b])

        XCTAssertEqual(try self.track(self.a).rating, 4)
        XCTAssertEqual(try self.track(self.a).ratingSource, .user)
        XCTAssertEqual(try self.track(self.b).rating, 5)
        let first = await changes.next()
        let second = await changes.next()
        XCTAssertEqual(first, .rowsChanged(rootID: self.root))
        XCTAssertEqual(second, .rowsChanged(rootID: self.root))
        // A third buffered change would come before this one.
        try await store.setRating(1, rowIDs: [UUID()])
        try await store.markUnavailable(id: self.root)
        let third = await changes.next()
        XCTAssertEqual(third, .rootsChanged(rootID: self.root))
    }

    func testSetRatingClearsToZeroAndStaysUser() async throws {
        let store = T.makeStore(self, container: self.container)
        try await store.setRating(4, rowIDs: [self.a])
        try await store.setRating(0, rowIDs: [self.a])
        XCTAssertEqual(try self.track(self.a).rating, 0)
        XCTAssertEqual(try self.track(self.a).ratingSource, .user)
    }

    func testRowCarriesRating() async throws {
        let store = T.makeStore(self, container: self.container)
        try await store.setRating(4, rowIDs: [self.a])
        let index = await LibraryIndex(container: self.container, changes: store.changes())
        let rows = try await index.everyRow()
        XCTAssertEqual(rows.first { $0.id == self.a }?.rating, 4)
        XCTAssertEqual(rows.first { $0.id == self.b }?.rating, 0)
    }

    func testSortByRatingPutsUnratedLastBothWays() {
        let rows = [0, 5, 2].enumerated().map { index, rating in
            var row = LibraryRow(
                id: UUID(), rootID: self.root, url: URL(fileURLWithPath: "/\(index).mp3"), title: "\(index)", artist: "A",
                album: "", albumArtist: "", genre: nil, trackNumber: nil, duration: 1, fileSize: 1, bpm: nil, musicalKey: nil,
                bitrate: 0, bitrateIsDerived: false, codec: "mp3", isAvailable: true, searchKey: ""
            )
            row.rating = rating
            return row
        }
        XCTAssertEqual(LibraryQuery(sort: .rating, ascending: true).sorted(rows).map(\.rating), [2, 5, 0])
        XCTAssertEqual(LibraryQuery(sort: .rating, ascending: false).sorted(rows).map(\.rating), [5, 2, 0])
    }
}
