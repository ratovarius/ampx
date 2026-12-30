@testable import AmpX
import SwiftData
import XCTest

/// What the windows read and call (track ratings spec § How it fits).
@MainActor
final class TrackRatingsTests: XCTestCase {
    private typealias T = LibraryTestSupport

    private var directory: URL!
    private var flag: FlagSpy!
    private var controllers: [LibraryController] = []

    override func setUpWithError() throws {
        self.directory = try T.temporaryDirectory(self)
        self.flag = FlagSpy(log: EventLog())
    }

    override func tearDown() async throws {
        for controller in self.controllers {
            await controller.stop()
        }
    }

    private func outside() -> OutsideRatingStore {
        OutsideRatingStore(fileURL: nil, writer: TagFileWriter(files: .live), ratingDelay: .seconds(60))
    }

    private func makeController() -> LibraryController {
        var configuration = LibraryEngineConfiguration(
            startupFlag: self.flag, bookmarkStore: SecurityScopedBookmarkStore(userDefaults: T.isolatedDefaults(self))
        )
        configuration.storeURL = self.directory.appendingPathComponent("Store/Library.store")
        configuration.exportDelay = .milliseconds(10)
        configuration.indexTiming.throttle = .zero
        configuration.loadMetadata = FakeMetadataLoader().load
        configuration.storeDependencies = { flag in
            var dependencies = LibraryStoreDependencies(startupFlag: flag)
            dependencies.bookmarks = T.plainBookmarks
            return dependencies
        }
        let controller = LibraryController(configuration: configuration)
        self.controllers.append(controller)
        return controller
    }

    private func file(_ path: String) throws -> URL {
        let url = self.directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(path.utf8).write(to: url)
        return url
    }

    /// A library holding `DJ/a.m4a`.
    private func libraryFile(_ controller: LibraryController) async throws -> URL {
        let url = try self.file("DJ/a.m4a")
        let engine = try await controller.ensureEngine()
        _ = try await engine.addRoot(url: url.deletingLastPathComponent())
        await engine.waitUntilIdle()
        return url
    }

    private func storedRating(_ controller: LibraryController, _ url: URL) async throws -> Int? {
        let engine = try XCTUnwrap(controller.engine)
        let rows = try await engine.index.everyRow()
        let row = try XCTUnwrap(rows.first { $0.url.lastPathComponent == url.lastPathComponent })
        return try await engine.store.ratings()[row.id]
    }

    private func waitForStars(_ stars: Int, _ url: URL, _ ratings: TrackRatings) async throws {
        for _ in 0 ..< 200 where ratings.stars(for: url) != stars {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(ratings.stars(for: url), stars)
    }

    func testRatesOutsideFileWithoutAnyLibrary() async throws {
        let url = try self.file("Downloads/a.m4a")
        let outside = self.outside()
        let ratings = TrackRatings(controller: self.makeController(), outside: outside)
        ratings.rate(4, urls: [url])
        await ratings.finish()
        XCTAssertEqual(ratings.stars(for: url), 4)
        let stored = await outside.all()
        XCTAssertEqual(stored, [TrackRatings.pathKey(url): 4])
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.directory.appendingPathComponent("Store").path))

        let reopened = TrackRatings(controller: nil, outside: outside)
        try await self.waitForStars(4, url, reopened)
    }

    func testRatesLibraryRow() async throws {
        let controller = self.makeController()
        let url = try await self.libraryFile(controller)
        let outside = self.outside()
        let ratings = TrackRatings(controller: controller, outside: outside)
        ratings.rate(4, urls: [url])
        await ratings.finish()
        let stored = try await self.storedRating(controller, url)
        XCTAssertEqual(stored, 4)
        XCTAssertEqual(ratings.stars(for: url), 4)
        let outsideRatings = await outside.all()
        XCTAssertEqual(outsideRatings, [:])
    }

    /// Between the Playlist and the Library spec § Show in Library.
    func testShowInLibraryIsOnForLibraryFilesOnly() async throws {
        let first = self.makeController()
        let url = try await self.libraryFile(first)
        await first.stop()
        let controller = self.makeController()
        let ratings = TrackRatings(controller: controller, outside: self.outside())
        XCTAssertFalse(ratings.isInLibrary(url), "not open yet")
        await controller.startIfConfigured()
        for _ in 0 ..< 200 where !ratings.isInLibrary(url) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(ratings.isInLibrary(url))
        let other = self.directory.appendingPathComponent("Downloads/a.m4a")
        for outside in [other, URL(string: "https://example.com/a.m4a"), nil] {
            XCTAssertFalse(ratings.isInLibrary(outside))
        }

        let playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        playlist.tracks = [Track(title: "In", artist: "", url: url), Track(title: "Out", artist: "", url: other)]
        let rows = PlaylistRowsView(skin: ClassicModernSkin())
        rows.manager = playlist
        rows.ratings = ratings
        var shown: [URL] = []
        rows.onShowInLibrary = { shown.append($0) }
        func item(_ row: Int) throws -> (NSMenu, Int) {
            let menu = try XCTUnwrap(rows.contextMenu(forTrackAt: row))
            return (menu, menu.indexOfItem(withTitle: "Show in Library"))
        }
        let (menu, index) = try item(0)
        XCTAssertEqual(menu.item(at: index)?.isEnabled, true)
        menu.performActionForItem(at: index)
        XCTAssertEqual(shown, [url])
        let (otherMenu, otherIndex) = try item(1)
        XCTAssertEqual(otherMenu.item(at: otherIndex)?.isEnabled, false)
    }

    func testClickBeforeLibraryOpensLandsOnTheRow() async throws {
        let first = self.makeController()
        let url = try await self.libraryFile(first)
        await first.stop()

        let controller = self.makeController()
        let outside = self.outside()
        let ratings = TrackRatings(controller: controller, outside: outside)
        ratings.rate(4, urls: [url])
        await controller.startIfConfigured()
        await ratings.finish()
        let stored = try await self.storedRating(controller, url)
        XCTAssertEqual(stored, 4)
        let outsideRatings = await outside.all()
        XCTAssertEqual(outsideRatings, [:])
    }

    func testStarsShowAtOnce() throws {
        let url = try self.file("a.m4a")
        let ratings = TrackRatings(controller: nil, outside: self.outside())
        var changes = 0
        ratings.onChange.append { changes += 1 }
        ratings.rate(3, urls: [url])
        XCTAssertEqual(ratings.stars(for: url), 3)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(ratings.stars(for: nil), 0)
    }

    func testLastOfSeveralClicksWins() async throws {
        let controller = self.makeController()
        let url = try await self.libraryFile(controller)
        let ratings = TrackRatings(controller: controller, outside: self.outside())
        for stars in [1, 5, 2, 0, 3] {
            ratings.rate(stars, urls: [url])
        }
        await ratings.finish()
        let stored = try await self.storedRating(controller, url)
        XCTAssertEqual(stored, 3)
        XCTAssertEqual(ratings.stars(for: url), 3)
    }

    func testFollowsRatingsChangedElsewhere() async throws {
        let controller = self.makeController()
        let url = try await self.libraryFile(controller)
        let ratings = TrackRatings(controller: controller, outside: self.outside())
        try await self.waitForStars(0, url, ratings)
        let engine = try XCTUnwrap(controller.engine)
        let row = try await engine.index.everyRow()[0]
        try await engine.store.setRating(5, rowIDs: [row.id])
        try await self.waitForStars(5, url, ratings)
    }

    /// The scan that adds a file may already have read it when its star is clicked.
    func testFileRatedJustBeforeJoiningTheLibraryKeepsItsStars() async throws {
        let controller = self.makeController()
        _ = try await self.libraryFile(controller)
        let url = try self.file("DJ/b.m4a")
        let outside = self.outside()
        let ratings = TrackRatings(controller: controller, outside: outside)
        ratings.rate(4, urls: [url])
        await ratings.finish()
        let engine = try XCTUnwrap(controller.engine)
        // The configuration's initial rating is off here, so the scan adds the row without stars.
        let roots = try await engine.roots()
        await engine.scanner.requestScan(rootID: roots[0].id)
        await engine.waitUntilIdle()
        for _ in 0 ..< 200 {
            let stored = try? await self.storedRating(controller, url)
            guard stored != 4 else { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let stored = try await self.storedRating(controller, url)
        XCTAssertEqual(stored, 4)
        XCTAssertEqual(ratings.stars(for: url), 4)
    }

    func testUnicodeSpellingsShareARating() {
        let ratings = TrackRatings(controller: nil, outside: self.outside())
        ratings.rate(4, urls: [URL(fileURLWithPath: "/Music/Beyonce\u{301}.mp3")])
        XCTAssertEqual(ratings.stars(for: URL(fileURLWithPath: "/Music/Beyonc\u{e9}.mp3")), 4)
    }
}
