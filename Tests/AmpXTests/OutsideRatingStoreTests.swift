@testable import AmpX
import XCTest

/// Ratings of files that no Library folder holds (track ratings spec § Tracks outside the Library).
final class OutsideRatingStoreTests: XCTestCase {
    private var folder: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        self.folder = try LibraryTestSupport.temporaryDirectory(self)
        self.fileURL = self.folder.appendingPathComponent("Store/OutsideRatings.json")
    }

    private func store(delay: Duration = .seconds(60)) -> OutsideRatingStore {
        OutsideRatingStore(fileURL: self.fileURL, writer: TagFileWriter(files: .live), ratingDelay: delay)
    }

    private func copy(_ fixture: String) throws -> URL {
        let fixtures = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appendingPathComponent("Library")
        let url = self.folder.appendingPathComponent(fixture)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent(fixture), to: url)
        return url
    }

    func testRatingSurvivesReopen() async throws {
        let url = try self.copy("tagged.m4a")
        await self.store().set(4, for: url)
        let ratings = await self.store().all()
        XCTAssertEqual(ratings, [TrackRatings.pathKey(url): 4])
    }

    func testClearingRemovesTheEntry() async throws {
        let url = try self.copy("tagged-v24.mp3")
        let store = self.store()
        await store.set(4, for: url)
        await store.flush()
        await store.set(0, for: url)
        await store.flush()
        let ratings = await self.store().all()
        XCTAssertEqual(ratings, [:])
        XCTAssertEqual(try TagFileIO.readRating(url), 0)
    }

    func testFingerprintFollowsTheTagWrite() async throws {
        let url = try self.copy("tagged-v24.mp3")
        let store = self.store()
        await store.set(4, for: url)
        let before = try await store.rating(fingerprint: LibraryFingerprint.read(from: url))
        XCTAssertEqual(before, 4)
        await store.flush()
        XCTAssertEqual(try TagFileIO.readRating(url), 4)
        let after = try await self.store().rating(fingerprint: LibraryFingerprint.read(from: url))
        XCTAssertEqual(after, 4)
    }

    func testRatingIsWrittenAfterTheDelay() async throws {
        let url = try self.copy("tagged-v24.mp3")
        await self.store(delay: .milliseconds(20)).set(3, for: url)
        for _ in 0 ..< 100 where try TagFileIO.readRating(url) != 3 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(try TagFileIO.readRating(url), 3)
    }

    func testUnwritableFileKeepsRating() async throws {
        let url = try self.copy("tagged-v24.mp3")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        let store = self.store()
        await store.set(4, for: url)
        await store.flush()
        XCTAssertEqual(try TagFileIO.readRating(url), 0)
        let ratings = await self.store().all()
        XCTAssertEqual(ratings[TrackRatings.pathKey(url)], 4)
    }

    func testDamagedFileStartsEmptyAndIsKeptAside() async throws {
        try FileManager.default.createDirectory(at: self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: self.fileURL)
        let store = self.store()
        let ratings = await store.all()
        XCTAssertEqual(ratings, [:])
        let aside = self.fileURL.deletingLastPathComponent().appendingPathComponent("OutsideRatings.damaged.json")
        XCTAssertEqual(try Data(contentsOf: aside), Data("not json".utf8))
        let url = try self.copy("tagged.m4a")
        await store.set(2, for: url)
        let saved = await self.store().all()
        XCTAssertEqual(saved.count, 1)
    }
}
