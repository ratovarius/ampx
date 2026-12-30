@testable import AmpX
import Combine
import SwiftData
import XCTest

/// The composed Library window body (Library Module spec § Layout, Behaviour).
@MainActor
final class LibraryModuleContentTests: XCTestCase {
    private typealias T = LibraryTestSupport

    /// Every root walks to the same scripted entries.
    private struct StaticFileSystem: LibraryFileSystem {
        let entries: [String]

        func volume(at _: URL) async throws -> LibraryVolume {
            LibraryVolume(caseSensitive: true, typeName: "apfs")
        }

        func walk(root _: URL, volume: LibraryVolume) async throws -> LibraryWalk {
            LibraryWalk(
                entries: self.entries.enumerated().map { LibraryEntry(relativePath: $1, stat: T.stat(Int64(1000 + $0), 1)) },
                coverage: .complete, volume: volume
            )
        }

        func stat(at url: URL) async throws -> LibraryStat {
            let index = self.entries.firstIndex { url.path.hasSuffix("/" + $0) } ?? 0
            return T.stat(Int64(1000 + index), 1)
        }

        func fingerprint(at _: URL) async throws -> Data {
            Data([1])
        }

        func isReachable(_ root: URL) async -> Bool {
            FileManager.default.fileExists(atPath: root.path)
        }
    }

    private final class FakePanels: LibraryPanelPresenting {
        var folder: URL?
        var confirm = true
        private(set) var confirmations: [(String, String)] = []
        private(set) var errors: [String] = []
        private(set) var directories: [URL?] = []

        func chooseFolder(title _: String) async -> URL? {
            self.folder
        }

        func chooseFolder(title _: String, directory: URL?) async -> URL? {
            self.directories.append(directory)
            return self.folder
        }

        func confirmRemove(message: String, info: String) async -> Bool {
            self.confirmations.append((message, info))
            return self.confirm
        }

        func showError(_ message: String) {
            self.errors.append(message)
        }
    }

    private var directory: URL!
    private var storeURL: URL!
    private var flag: FlagSpy!
    private var panels: FakePanels!
    private var audio: MockAudioPlayer!
    private var playlist: PlaylistManager!
    private var defaults: UserDefaults!
    private var controllers: [LibraryController] = []
    private var contents: [LibraryModuleContent] = []

    override func setUpWithError() throws {
        self.directory = try T.temporaryDirectory(self)
        self.storeURL = self.directory.appendingPathComponent("Store/Library.store")
        self.flag = FlagSpy(log: EventLog())
        self.panels = FakePanels()
        self.audio = MockAudioPlayer()
        self.defaults = T.isolatedDefaults(self)
        self.playlist = PlaylistManager(
            audioPlayer: self.audio, restoreBookmarks: false, restorePlaylist: false,
            bookmarkStore: SecurityScopedBookmarkStore(userDefaults: T.isolatedDefaults(self)),
            stateStore: PlaylistStateStore(userDefaults: T.isolatedDefaults(self)), alertPresenter: SilentPlaylistAlertPresenter()
        )
    }

    override func tearDown() async throws {
        self.contents.forEach { $0.windowDidClose() }
        for controller in self.controllers {
            await controller.stop()
        }
    }

    private func makeController(entries: [String] = ["a.mp3", "b.mp3", "c.mp3"]) -> LibraryController {
        let scope = ScopeSpy()
        var configuration = LibraryEngineConfiguration(
            startupFlag: self.flag, bookmarkStore: SecurityScopedBookmarkStore(userDefaults: T.isolatedDefaults(self))
        )
        configuration.storeURL = self.storeURL
        configuration.fileSystem = StaticFileSystem(entries: entries)
        configuration.exportDelay = .milliseconds(10)
        configuration.indexTiming.throttle = .zero
        configuration.loadMetadata = FakeMetadataLoader().load
        configuration.watcherLatency = 0.1
        configuration.storeDependencies = { flag in
            var dependencies = LibraryStoreDependencies(startupFlag: flag)
            dependencies.scope = scope.scope
            dependencies.bookmarks = LibraryTestSupport.plainBookmarks
            return dependencies
        }
        let controller = LibraryController(configuration: configuration)
        self.controllers.append(controller)
        return controller
    }

    private func makeContent(controller: LibraryController?) -> LibraryModuleContent {
        let content = LibraryModuleContent(
            skin: ClassicModernSkin(), controller: controller, playlist: self.playlist, audioPlayer: nil,
            panels: self.panels, defaults: self.defaults
        )
        content.frame = CGRect(origin: .zero, size: CGSize(width: 1000, height: 470))
        content.layoutSubtreeIfNeeded()
        self.contents.append(content)
        return content
    }

    private func folder(_ name: String) throws -> URL {
        let url = self.directory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Waits (bounded) until `condition` holds, yielding to let tasks and streams run.
    private func eventually(_ condition: () -> Bool, timeout: TimeInterval = 5, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "condition not met in \(timeout) s", line: line)
    }

    /// A content whose engine has one root with the given entries, scanned and shown.
    private func readyContent(entries: [String] = ["a.mp3", "b.mp3", "c.mp3"]) async throws
        -> (LibraryModuleContent, LibraryController, UUID)
    {
        let controller = self.makeController(entries: entries)
        let content = self.makeContent(controller: controller)
        let engine = try await controller.ensureEngine()
        let rootID = try await engine.addRoot(url: self.folder("DJ"))
        await engine.waitUntilIdle()
        await self.eventually { content.table.rows.count == entries.count }
        return (content, controller, rootID)
    }

    // MARK: - Layout

    func testFramesAtMinimumDefaultWide() {
        for size in [CGSize(width: 910, height: 391.5), CGSize(width: 1000, height: 471.5), CGSize(width: 1800, height: 900)] {
            let frames = LibraryModuleLayout.frames(size: size)
            let all = [frames.toolbar, frames.genre, frames.artist, frames.table, frames.sidebar, frames.footer]
            let bounds = CGRect(origin: .zero, size: size)
            XCTAssertTrue(all.allSatisfy { bounds.contains($0) && $0.width > 0 && $0.height > 0 }, "\(size)")
            XCTAssertEqual(frames.genre.width, LibraryModuleLayout.facetColumnWidth)
            XCTAssertEqual(frames.sidebar.width, LibraryMixesSidebarView.width)
            XCTAssertGreaterThanOrEqual(frames.table.width, 370, "\(size)")
            XCTAssertLessThanOrEqual(frames.genre.maxX, frames.table.minX)
            XCTAssertLessThanOrEqual(frames.table.maxX, frames.sidebar.minX)
            XCTAssertLessThanOrEqual(frames.genre.maxY, frames.artist.minY)
            XCTAssertLessThanOrEqual(frames.toolbar.maxY, frames.table.minY)
            XCTAssertLessThanOrEqual(frames.table.maxY, frames.footer.minY)
        }
    }

    func testPanesKeepTheSameMarginToTheFrameAsTheOtherWindows() {
        let size = CGSize(width: 1000, height: 471.5)
        let frames = LibraryModuleLayout.frames(size: size)
        let inset = AmpXMetrics.contentFrameInsets
        let playlistWell = PlaylistModuleContent.rowsWellRect(for: AmpXMetrics.playlistRows)
        let margin = playlistWell.minX - inset.left
        XCTAssertEqual(frames.toolbar.minX - inset.left, margin, accuracy: 1)
        XCTAssertEqual(size.width - inset.right - frames.toolbar.maxX, margin, accuracy: 1)
    }

    func testEmptyStateIsCentredOnTheRows() {
        let content = self.makeContent(controller: nil)
        let rows = content.table.convert(content.table.rowsViewport, to: content)
        XCTAssertEqual(content.emptyButton.frame.midX, rows.midX, accuracy: 0.5)
    }

    private func services(titles: [String], missing: String? = nil) -> LibraryBrowserServices {
        let rows = titles.map { title in
            LibraryRow(
                id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/\(title).mp3"), title: title, artist: "Artist",
                album: "", albumArtist: "", genre: title == "c" ? "House" : "Techno", trackNumber: nil, duration: 300, fileSize: 1,
                bpm: 128, musicalKey: "Am", camelotKey: "8A", bitrate: 0, bitrateIsDerived: false, codec: "mp3",
                isAvailable: title != missing, searchKey: title, tempoSpread: 0
            )
        }
        return LibraryBrowserServices(
            query: { query, generation in query.evaluate(rows: rows, snapshotVersion: 0, generation: generation) },
            rows: { ids in rows.filter { ids.contains($0.id) } },
            versions: { AsyncStream { _ in } },
            progress: { AsyncStream { _ in } },
            roots: { [] }
        )
    }

    // MARK: - Show in Library (between the Playlist and the Library spec § Show in Library)

    private func selectedTitles(_ content: LibraryModuleContent) -> [String] {
        content.table.rows.filter { content.table.selection.ids.contains($0.id) }.map(\.title)
    }

    private func show(_ title: String, in content: LibraryModuleContent) async {
        await content.show(URL(fileURLWithPath: "/Music/\(title).mp3"))
    }

    func testShowSelectsTheTrackAndScrollsToIt() async throws {
        let content = await self.mixingContent(titles: (10 ..< 70).map { "t\($0)" })
        content.toolbar.onSearch?("t")
        content.selectAllRows()
        await self.show("t69", in: content)
        XCTAssertEqual(self.selectedTitles(content), ["t69"])
        let index = try XCTUnwrap(content.table.rows.firstIndex { $0.title == "t69" })
        XCTAssertEqual(content.table.selection.focused, content.table.rows[index].id)
        XCTAssertTrue(content.table.visibleRowRange.contains(index))
        XCTAssertFalse(content.table.visibleRowRange.contains(0))
        XCTAssertEqual(content.filter.search, "t", "a filter that doesn't hide it stays")
        XCTAssertEqual(content.sidebar.referenceLines.first, "Artist – t69")
    }

    func testShowClearsAFilterThatHidesTheTrack() async {
        let content = await self.mixingContent()
        content.table.onSortClick?(.title)
        content.table.onSortClick?(.title)
        content.toolbar.onSearch?("a")
        await self.eventually { content.table.rows.map(\.title) == ["a"] }
        await self.show("c", in: content)
        XCTAssertEqual(content.table.rows.map(\.title), ["c", "b", "a"], "the sort stays")
        XCTAssertEqual(content.filter.search, "")
        XCTAssertEqual(content.toolbar.search.committedText, "")
        XCTAssertEqual(self.selectedTitles(content), ["c"])
    }

    func testShowFindsAMissingFile() async {
        let content = await self.mixingContent(missing: "b")
        await self.show("b", in: content)
        XCTAssertEqual(self.selectedTitles(content), ["b"])
    }

    func testShowRightAfterReopening() async throws {
        let content = await self.mixingContent()
        content.windowDidClose()
        content.attach(model: LibraryBrowserModel(
            services: self.services(titles: ["a", "b", "c", "d"]), playlist: self.playlist, bookmarkStore: .shared, beep: {}
        ))
        await self.show("d", in: content)
        XCTAssertEqual(self.selectedTitles(content), ["d"])
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(self.selectedTitles(content), ["d"])
        XCTAssertEqual(content.table.rows.count, 4)
    }

    /// The reopened window counts as visible only a moment later.
    func testShowAfterClosingTheWindow() async throws {
        let (content, controller, _) = try await self.readyContent()
        content.windowDidClose()
        let url = try self.folder("DJ").appendingPathComponent("b.mp3")
        await content.show(url)
        XCTAssertEqual(content.table.selection.ids.count, 1)
        let id = try XCTUnwrap(content.table.selection.ids.first)
        XCTAssertEqual(content.table.rows.first { $0.id == id }?.url.lastPathComponent, "b.mp3")
        await controller.stop()
    }

    func testShowClosesTheReport() async {
        let content = await self.mixingContent()
        content.reportView.isHidden = false
        content.tagSummaryView.isHidden = false
        await self.show("b", in: content)
        XCTAssertTrue(content.reportView.isHidden)
        XCTAssertTrue(content.tagSummaryView.isHidden)
    }

    func testShowIgnoresAFileThatLeftTheLibrary() async {
        let content = await self.mixingContent()
        await self.show("a", in: content)
        content.toolbar.onSearch?("a")
        await self.eventually { content.table.rows.count == 1 }
        await self.show("gone", in: content)
        XCTAssertEqual(content.filter.search, "a")
        XCTAssertEqual(self.selectedTitles(content), ["a"])
    }

    /// Tracks that mix with each other; SELECTED is on.
    private func mixingContent(
        titles: [String] = ["a", "b", "c"],
        missing: String? = nil,
        matches: (@Sendable (LibraryRow, Double, [LibraryRow], AutomixSettings) async -> MixesWellResult)? = nil,
        updates: AsyncStream<Void>? = nil
    ) async -> LibraryModuleContent {
        var services = self.services(titles: titles, missing: missing)
        if let matches {
            services.matches = matches
        }
        if let updates {
            services.matchesUpdates = { updates }
        }
        let content = self.makeContent(controller: nil)
        content.attach(model: LibraryBrowserModel(services: services, playlist: self.playlist, bookmarkStore: .shared, beep: {}))
        content.sidebar.selectedButton.action?()
        await self.eventually { content.table.rows.count == titles.count }
        return content
    }

    /// Between the Playlist and the Library spec § MIXES WELL leaves out.
    func testMatchesLeaveOutThePlaylist() async throws {
        let content = await self.mixingContent()
        try self.pressDown(content)
        await self.eventually { content.sidebar.lines.contains("Artist – b") && content.sidebar.lines.contains("Artist – c") }
        self.playlist.addTracks([Track(title: "other name", artist: "", url: URL(fileURLWithPath: "/Music/b.mp3"))])
        await self.eventually { !content.sidebar.lines.contains("Artist – b") }
        XCTAssertTrue(content.sidebar.lines.contains("Artist – c"))
        XCTAssertEqual(content.sidebar.referenceLines.first, "Artist – a")
        self.playlist.clearPlaylist()
        await self.eventually { content.sidebar.lines.contains("Artist – b") }
    }

    func testPlaylistMatchIgnoresUnicodeForm() async throws {
        let title = "Lubó".precomposedStringWithCanonicalMapping
        self.playlist.addTracks([Track(
            title: "x", artist: "", url: URL(fileURLWithPath: "/Music/\(title.decomposedStringWithCanonicalMapping).mp3")
        )])
        let content = await self.mixingContent(titles: ["a", "b", title])
        try self.pressDown(content)
        await self.eventually { content.sidebar.lines.contains("Artist – b") }
        XCTAssertFalse(content.sidebar.lines.contains("Artist – \(title)"))
    }

    private func pressDown(_ content: LibraryModuleContent) throws {
        let down = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 125
        ))
        XCTAssertTrue(content.handleKey(down))
    }

    /// Better mixes spec § Order by sound: the answer for the track before never replaces the current list.
    func testLateMatchesOfAnotherTrackAreDropped() async throws {
        let content = await self.mixingContent { reference, tempo, rows, _ in
            if reference.title == "a" {
                try? await Task.sleep(for: .milliseconds(300))
            }
            return MixesWell.matches(reference: reference, tempo: tempo, rows: rows)
        }
        try self.pressDown(content)
        try await Task.sleep(for: .milliseconds(50))
        try self.pressDown(content)
        XCTAssertEqual(content.sidebar.referenceLines.first, "Artist – b")
        await self.eventually { content.sidebar.lines.count >= 2 }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(content.sidebar.lines.contains("Artist – a"), "\(content.sidebar.lines)")
        XCTAssertFalse(content.sidebar.lines.contains("Artist – b"))
    }

    /// The first sync brings vocals and sound after the list is on screen.
    func testMatchesFollowNewMixData() async {
        let clashes = SendableBox(false)
        let (updates, continuation) = AsyncStream.makeStream(of: Void.self)
        let content = await self.mixingContent(matches: { reference, tempo, rows, _ in
            let clash = await MainActor.run { clashes.value }
            return MixesWell.matches(reference: reference, tempo: tempo, rows: clash ? rows.filter { $0.title != "b" } : rows)
        }, updates: updates)
        content.selectAllRows()
        await self.eventually { content.sidebar.lines.contains("Artist – b") }
        clashes.value = true
        continuation.yield()
        await self.eventually { !content.sidebar.lines.contains("Artist – b") }
    }

    func testMatchesFollowTheBlendLength() async {
        let asked = SendableBox<[Int]>([])
        let content = await self.mixingContent { reference, tempo, rows, settings in
            await MainActor.run { asked.value.append(settings.blendBars) }
            return MixesWell.matches(reference: reference, tempo: tempo, rows: rows)
        }
        let (link, store) = self.automixLink()
        store.settings.blendBars = 16
        content.automix = link
        content.selectAllRows()
        await self.eventually { asked.value.last == 16 }
        store.settings.blendBars = 32
        await self.eventually { asked.value.last == 32 }
    }

    func testArrowKeysMoveTheMixesWellReference() async throws {
        let content = await self.mixingContent()
        for title in ["a", "b"] {
            try self.pressDown(content)
            XCTAssertEqual(content.sidebar.referenceLines.first, "Artist – \(title)")
        }
    }

    func testSelectAllGivesMixesWellAReference() async {
        let content = await self.mixingContent()
        content.selectAllRows()
        XCTAssertEqual(content.sidebar.referenceLines.first, "Artist – a")
    }

    func testFilteringOutTheFocusedRowKeepsAReference() async {
        let content = await self.mixingContent()
        content.table.handleRowClick(atY: 5, modifiers: [], clickCount: 1)
        content.table.handleRowClick(atY: 2 * 22 + 5, modifiers: .shift, clickCount: 1)
        XCTAssertEqual(content.sidebar.referenceLines.first, "Artist – c")
        content.genreList.onClick?(.text("Techno"), false)
        await self.eventually { content.table.rows.count == 2 }
        XCTAssertEqual(content.sidebar.referenceLines.first, "Artist – a")
    }

    // MARK: - Menus

    func testRowMenuRatesTheSelection() async throws {
        let (first, controller, _) = try await self.readyContent()
        _ = first
        let ratings = TrackRatings(
            controller: controller,
            outside: OutsideRatingStore(fileURL: nil, writer: TagFileWriter(files: .live), ratingDelay: .seconds(60))
        )
        let content = LibraryModuleContent(
            skin: ClassicModernSkin(), controller: controller, playlist: self.playlist, audioPlayer: nil,
            panels: self.panels, defaults: self.defaults, ratings: ratings
        )
        content.frame = CGRect(origin: .zero, size: CGSize(width: 1000, height: 470))
        self.contents.append(content)
        await self.eventually { content.table.rows.count == 3 }
        content.table.selection.selectAll(order: content.table.rows.prefix(2).map(\.id))
        let menu = content.rowMenu(for: content.table.rows[0])
        let four = try XCTUnwrap(menu.items.first { $0.title == "Rating" }?.submenu?.items[3])
        _ = try (four.target as? NSObject)?.perform(XCTUnwrap(four.action))
        XCTAssertEqual(content.table.rows.map { ratings.stars(for: $0.url) }, [4, 4, 0])
        await ratings.finish()
        await self.eventually { content.table.rows.map(\.rating) == [4, 4, 0] }
    }

    func testRowMenuActsOnTheSelection() async throws {
        let content = await self.mixingContent()
        self.playlist.addTracks([Track(title: "Before", artist: "")])
        let table = content.table
        let point = CGPoint(x: 40, y: table.rowsViewport.minY + 22 + 5)
        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: table.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let menu = try XCTUnwrap(table.menu(for: click))
        XCTAssertEqual(table.selection.ids, [table.rows[1].id], "right-clicking selects the row")
        XCTAssertEqual(
            menu.items.map { $0.isSeparatorItem ? "-" : $0.title },
            ["Play Now", "Add to Playlist", "-", "Get Info", "Show in Finder"]
        )

        menu.performActionForItem(at: 1)
        await self.eventually { self.playlist.tracks.count == 2 }
        XCTAssertEqual(self.playlist.currentIndex, -1, "adding does not play")
        content.selectAllRows()
        try XCTUnwrap(table.menu(for: click)).performActionForItem(at: 0)
        await self.eventually { self.playlist.tracks.count == 5 }
        XCTAssertEqual(self.playlist.tracks.map(\.title), ["Before", "b", "a", "b", "c"])
        XCTAssertEqual(self.playlist.currentIndex, 2)

        var revealed: [URL] = []
        content.revealInFinder = { revealed += $0 }
        menu.performActionForItem(at: 4)
        XCTAssertEqual(revealed, [table.rows[1].url])
    }

    func testEditSelectAllReachesTheLibrary() async {
        let content = await self.mixingContent()
        content.table.tryToPerform(#selector(NSResponder.selectAll(_:)), with: nil)
        XCTAssertEqual(content.table.selection.ids.count, 3)
    }

    // MARK: - Query mapping

    func testQueryIgnoresMarkedText() {
        let content = self.makeContent(controller: nil)
        let search = content.toolbar.search
        search.insertText("caf", replacementRange: NSRange(location: NSNotFound, length: 0))
        search.setMarkedText(
            "´",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertEqual(content.filter.search, "caf")
        search.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(content.filter.search, "café")
    }

    func testOutOfRangeBpmIsDropped() {
        let content = self.makeContent(controller: nil)
        for text in ["9223372036854775808", String(repeating: "9", count: 400)] {
            content.toolbar.bpmMin.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            content.toolbar.bpmMin.insertNewline(nil)
            XCTAssertNil(content.filter.bpmMin)
            XCTAssertEqual(content.toolbar.bpmMin.committedText, "")
        }
    }

    func testSearchFacetBpmMissingDriveQuery() {
        let content = self.makeContent(controller: nil)
        content.toolbar.search.insertText("deep", replacementRange: NSRange(location: NSNotFound, length: 0))
        content.genreList.counts = [.text("House"): 3, .text("Techno"): 2]
        content.genreList.onClick?(.text("House"), false)
        content.toolbar.bpmMin.insertText("130", replacementRange: NSRange(location: NSNotFound, length: 0))
        content.toolbar.bpmMin.insertNewline(nil)
        content.toolbar.bpmMax.insertText("120", replacementRange: NSRange(location: NSNotFound, length: 0))
        content.toolbar.bpmMax.insertNewline(nil)
        content.footer.onToggleMissing?()
        content.table.onSortClick?(.bpm)
        let query = content.filter.query
        XCTAssertEqual(query.search, "deep")
        XCTAssertEqual(query.genres, [.text("House")])
        XCTAssertEqual(query.bpmRange, 120 ... 130)
        XCTAssertTrue(query.onlyUnavailable)
        XCTAssertEqual(query.sort, .bpm)
        XCTAssertEqual(content.genreList.selected, [.text("House")])

        content.toolbar.clearButton.action?()
        XCTAssertEqual(content.filter.query, LibraryQuery(sort: .bpm))
        XCTAssertEqual(content.toolbar.search.committedText, "")
    }

    func testFooterShowsScanOnlyWhileRunning() {
        let id = UUID()
        let walking = ScanProgress(rootID: id, phase: .walking, done: 0, total: 0)
        XCTAssertEqual(LibraryModuleContent.displayedProgress(walking), walking)
        XCTAssertNil(LibraryModuleContent.displayedProgress(ScanProgress(rootID: id, phase: .parsing, done: 3, total: 3)))
        XCTAssertNil(LibraryModuleContent.displayedProgress(ScanProgress(rootID: id, phase: .finished, done: 0, total: 0)))
        XCTAssertNil(LibraryModuleContent.displayedProgress(nil))
    }

    // MARK: - Actions

    func testDoubleClickReplacesAndPlays() async throws {
        let (content, _, _) = try await self.readyContent()
        self.playlist.addTracks([Track(title: "Old", artist: "Old")])
        let target = content.table.rows[1]
        content.table.onActivate?(target.id)
        await self.eventually { self.playlist.tracks.map(\.title) == [target.title] }
        XCTAssertEqual(self.audio.loadTrackCalls.last?.title, target.title)
    }

    func testEnqueueAppendsSelection() async throws {
        let (content, _, _) = try await self.readyContent()
        self.playlist.addTracks([Track(title: "Old", artist: "Old")])
        var selection = LibrarySelection()
        selection.selectAll(order: content.table.rows.map(\.id))
        content.table.selection = selection
        content.table.onSelectionChange?(selection)
        content.footer.enqueueButton.action?()
        await self.eventually { self.playlist.tracks.count == 4 }
        XCTAssertEqual(self.playlist.tracks.first?.title, "Old")
        XCTAssertTrue(self.audio.loadTrackCalls.isEmpty)
    }

    func testSelectAllEnqueuesInDisplayOrder() async {
        let rows = (0 ..< 11000).map { index in
            LibraryRow(
                id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/\(index).mp3"),
                title: String(format: "%05d", index), artist: "Artist", album: "", albumArtist: "",
                genre: nil, trackNumber: nil, duration: 60, fileSize: 1, bpm: nil, musicalKey: nil,
                bitrate: 0, bitrateIsDerived: false, codec: "mp3", isAvailable: true,
                searchKey: String(format: "%05d", index)
            )
        }
        let services = LibraryBrowserServices(
            query: { query, generation in query.evaluate(rows: rows, snapshotVersion: 0, generation: generation) },
            rows: { ids in rows.filter { ids.contains($0.id) } },
            versions: { AsyncStream { _ in } },
            progress: { AsyncStream { _ in } },
            roots: { [] }
        )
        let content = self.makeContent(controller: nil)
        content.attach(model: LibraryBrowserModel(services: services, playlist: self.playlist, bookmarkStore: .shared, beep: {}))
        content.table.onSortClick?(.title)
        await self.eventually { content.table.rows.count == 11000 }

        let start = ContinuousClock.now
        content.selectAllRows()
        await content.enqueueSelection(append: false)
        let elapsed = (ContinuousClock.now - start) / .seconds(1)
        XCTAssertEqual(self.playlist.tracks.count, 11000)
        XCTAssertEqual(self.playlist.tracks.prefix(3).map(\.title), ["00000", "00001", "00002"])
        if AmpXTestEnvironment.enforcesTimeBudgets {
            XCTAssertLessThan(elapsed, 1)
        }
    }

    func testPlayingTrackOutsideFilterStillDrivesMatches() async {
        func row(_ title: String, genre: String, bpm: Double) -> LibraryRow {
            LibraryRow(
                id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/\(title).mp3"),
                title: title, artist: "Artist", album: "", albumArtist: "", genre: genre, trackNumber: nil,
                duration: 300, fileSize: 1, bpm: bpm, musicalKey: "Am", camelotKey: "8A",
                bitrate: 0, bitrateIsDerived: false, codec: "mp3", isAvailable: true,
                searchKey: "\(title) \(genre)".lowercased(), tempoSpread: 0
            )
        }
        let playing = row("playing", genre: "Techno", bpm: 128)
        let candidate = row("candidate", genre: "Techno", bpm: 129)
        let house = row("deep", genre: "House", bpm: 122)
        let rows = [playing, candidate, house]
        let services = LibraryBrowserServices(
            query: { query, generation in query.evaluate(rows: rows, snapshotVersion: 0, generation: generation) },
            rows: { ids in rows.filter { ids.contains($0.id) } },
            versions: { AsyncStream { _ in } },
            progress: { AsyncStream { _ in } },
            roots: { [] }
        )
        let player = AudioPlayer(installRemoteCommands: false)
        let content = LibraryModuleContent(
            skin: ClassicModernSkin(), controller: nil, playlist: self.playlist, audioPlayer: player,
            panels: self.panels, defaults: self.defaults
        )
        content.frame = CGRect(origin: .zero, size: CGSize(width: 1000, height: 470))
        self.contents.append(content)
        content.attach(model: LibraryBrowserModel(services: services, playlist: self.playlist, bookmarkStore: .shared, beep: {}))
        content.toolbar.onSearch?("house")
        await self.eventually { content.table.rows.map(\.title) == ["deep"] }

        player.currentTrack = Track(title: "playing", artist: "Artist", url: playing.url)

        await self.eventually { content.sidebar.lines.first == "Artist – candidate" }
        XCTAssertEqual(content.sidebar.referenceLines, ["Artist – playing", "128 BPM · Am · 8A"])
        content.sidebar.selectedMatchID = candidate.id
        content.sidebar.queueButton.action?()
        await self.eventually { self.playlist.tracks.map(\.title) == ["candidate"] }
    }

    // MARK: - Automix (DJ mode spec Revision 2 § Continue with MIXES WELL)

    private func automixLink(enabled: Bool = true, tempo: Double? = nil) -> (LibraryAutomixLink, AutomixSettingsStore) {
        let store = AutomixSettingsStore(defaults: self.defaults)
        store.settings.enabled = enabled
        return (LibraryAutomixLink(settings: store, effectiveTempo: { tempo }, tempoChanges: Just(tempo).eraseToAnyPublisher()), store)
    }

    func testPlayingReferenceUsesEffectiveTempoWhenAutomixOn() async {
        func row(_ title: String, bpm: Double) -> LibraryRow {
            LibraryRow(
                id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/\(title).mp3"),
                title: title, artist: "Artist", album: "", albumArtist: "", genre: "Techno", trackNumber: nil,
                duration: 300, fileSize: 1, bpm: bpm, musicalKey: "Am", camelotKey: "8A",
                bitrate: 0, bitrateIsDerived: false, codec: "mp3", isAvailable: true,
                searchKey: title, tempoSpread: 0
            )
        }
        let playing = row("playing", bpm: 128)
        let fast = row("fast", bpm: 139)
        let rows = [playing, fast]
        let services = LibraryBrowserServices(
            query: { query, generation in query.evaluate(rows: rows, snapshotVersion: 0, generation: generation) },
            rows: { ids in rows.filter { ids.contains($0.id) } },
            versions: { AsyncStream { _ in } },
            progress: { AsyncStream { _ in } },
            roots: { [] }
        )
        let player = AudioPlayer(installRemoteCommands: false)
        let content = LibraryModuleContent(
            skin: ClassicModernSkin(), controller: nil, playlist: self.playlist, audioPlayer: player,
            panels: self.panels, defaults: self.defaults
        )
        content.frame = CGRect(origin: .zero, size: CGSize(width: 1000, height: 470))
        self.contents.append(content)
        content.automix = self.automixLink(tempo: 133.26).0
        content.attach(model: LibraryBrowserModel(services: services, playlist: self.playlist, bookmarkStore: .shared, beep: {}))
        player.currentTrack = Track(title: "playing", artist: "Artist", url: playing.url)

        await self.eventually { content.sidebar.lines.first == "Artist – fast" }
        XCTAssertEqual(content.sidebar.referenceLines, ["Artist – playing", "@ 133.3 BPM · Am · 8A"])
    }

    func testReferenceCardShowsTempo() {
        let sidebar = LibraryMixesSidebarView(skin: ClassicModernSkin())
        let row = LibraryRow(
            id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/x.mp3"), title: "x", artist: "A", album: "",
            albumArtist: "", genre: nil, trackNumber: nil, duration: 300, fileSize: 1, bpm: 124, musicalKey: "Fm",
            camelotKey: "4A", bitrate: 0, bitrateIsDerived: false, codec: "mp3", isAvailable: true, searchKey: "x"
        )
        sidebar.updateReference(row, tempo: 126.4)
        XCTAssertEqual(sidebar.referenceLines, ["A – x", "@ 126.4 BPM · Fm · 4A"])
        sidebar.updateReference(row, tempo: nil)
        XCTAssertEqual(sidebar.referenceLines, ["A – x", "124 BPM · Fm · 4A"])
    }

    // MARK: - States and roots

    func testEmptyStateThenAddFolderOpensEngine() async throws {
        let controller = self.makeController()
        let content = self.makeContent(controller: controller)
        await controller.startIfConfigured()
        XCTAssertTrue(content.isShowingEmptyState)
        // Drawn by the table: the content's own drawing sits under the opaque table.
        await self.eventually { content.table.placeholder == "No library folders yet" }
        self.panels.folder = try self.folder("DJ")
        await content.addFolder()
        XCTAssertEqual(controller.state, .ready)
        let roots = try await controller.engine?.roots()
        XCTAssertEqual(roots?.count, 1)
        await self.eventually { content.table.rows.count == 3 && !content.isShowingEmptyState }
        await self.eventually { content.table.placeholder == nil }
    }

    func testEngineErrorShowsErrorState() async throws {
        try FileManager.default.createDirectory(at: self.storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try LibraryTestSchemaV7.makeContainer(url: self.storeURL)
        self.flag.setHasRoots(true)
        let controller = self.makeController()
        let content = self.makeContent(controller: controller)
        await controller.startIfConfigured()
        await self.eventually { content.errorMessage != nil }
        XCTAssertEqual(content.errorMessage, "This library was saved by a newer version of AmpX and was left untouched.")
        await self.eventually { content.table.placeholder == content.errorMessage }
    }

    func testRemoveAsksAndRemoves() async throws {
        let (content, controller, rootID) = try await self.readyContent()
        self.panels.confirm = false
        await content.removeRoot(rootID)
        XCTAssertEqual(self.panels.confirmations.first?.0, "Remove \"DJ\" from the library?")
        XCTAssertEqual(
            self.panels.confirmations.first?.1,
            "Its 3 tracks and their ratings and play counts will be removed. The files are not deleted."
        )
        var roots = try await controller.engine?.roots()
        XCTAssertEqual(roots?.count, 1, "declined")
        self.panels.confirm = true
        await content.removeRoot(rootID)
        roots = try await controller.engine?.roots()
        XCTAssertEqual(roots?.count, 0)
    }

    func testOverlapErrorShown() async throws {
        let (content, _, _) = try await self.readyContent()
        self.panels.folder = self.directory.appendingPathComponent("DJ")
        await content.addFolder()
        XCTAssertEqual(self.panels.errors, ["That folder overlaps a folder already in the library."])
    }

    func testRootsMenuListsRoots() async throws {
        let (content, _, _) = try await self.readyContent()
        await self.eventually { content.rootsMenu().items.count == 3 }
        XCTAssertEqual(content.rootsMenu().items.last?.title, "DJ")
    }

    // MARK: - Persistence and lifetime

    func testPreferencesPersistColumnsSortMixesMode() {
        let content = self.makeContent(controller: nil)
        var columns = LibraryColumnSet.default
        columns.toggle(.number)
        content.table.onColumnsChange?(columns)
        content.table.onSortClick?(.genre)
        content.sidebar.selectedButton.action?()

        let reopened = self.makeContent(controller: nil)
        XCTAssertEqual(reopened.table.columns, columns)
        XCTAssertEqual(reopened.filter.query.sort, .genre)
        XCTAssertTrue(reopened.sidebar.followsSelection)
    }

    func testWindowCloseKeepsEngineRunning() async throws {
        let (content, controller, _) = try await self.readyContent()
        XCTAssertNotNil(content.model)
        content.windowDidClose()
        XCTAssertNil(content.model)
        XCTAssertNotNil(controller.engine)
    }

}

// MARK: - rekordbox

extension LibraryModuleContentTests {

    private func rekordboxContent() async -> (LibraryModuleContent, AsyncStream<RekordboxSyncState>.Continuation, LibraryRootSnapshot) {
        let root = LibraryRootSnapshot(
            id: UUID(), url: URL(fileURLWithPath: "/Music/DJ", isDirectory: true), displayPath: "/Music/DJ",
            isAvailable: true, unreadableFolderCount: 0, lastCompletedScanAt: nil
        )
        let services = LibraryBrowserServices(
            query: { query, generation in query.evaluate(rows: [], snapshotVersion: 0, generation: generation) },
            rows: { _ in [] },
            versions: { AsyncStream { _ in } },
            progress: { AsyncStream { _ in } },
            roots: { [root] }
        )
        let content = self.makeContent(controller: nil)
        content.attach(model: LibraryBrowserModel(services: services, playlist: self.playlist, bookmarkStore: .shared, beep: {}))
        await self.eventually { content.model?.roots.count == 1 }
        let (stream, continuation) = AsyncStream.makeStream(of: RekordboxSyncState.self)
        content.attachRekordbox(stream)
        return (content, continuation, root)
    }

    private func syncedState(_ root: LibraryRootSnapshot, matched: Int = 5) -> RekordboxSyncState {
        var report = RekordboxSyncReport(fileName: "collection.xml")
        report.matched = matched
        let source = RekordboxSourceSnapshot(
            rootID: root.id, fileName: "collection.xml", isPresent: true,
            stamp: RekordboxFileStamp(size: 1, modifiedAt: .distantPast), lastImportAt: Date(), lastReport: report
        )
        return RekordboxSyncState(status: .idle(lastSync: source.lastImportAt), sources: [source])
    }

    func testIndicatorAppearsAfterImport() async {
        let (content, states, root) = await self.rekordboxContent()
        XCTAssertTrue(content.footer.rekordboxButton.isHidden)
        states.yield(self.syncedState(root))
        await self.eventually { !content.footer.rekordboxButton.isHidden }
        XCTAssertTrue(content.footer.rekordboxButton.label?.hasPrefix("REKORDBOX ") == true)
    }

    func testAllowRekordboxAnalysisGrantsAndNotifies() async throws {
        let access = RekordboxAnalysisAccess(defaults: T.isolatedDefaults(self), bookmarks: T.plainBookmarks)
        let content = LibraryModuleContent(
            skin: ClassicModernSkin(), controller: nil, playlist: self.playlist, audioPlayer: nil,
            panels: self.panels, defaults: self.defaults, analysisAccess: access
        )
        self.contents.append(content)
        var granted = 0
        content.onRekordboxAnalysisGranted = { granted += 1 }

        self.panels.folder = try self.folder("NotRekordbox")
        await content.allowRekordboxAnalysis()
        XCTAssertEqual(self.panels.errors, ["That folder has no rekordbox analysis (share/PIONEER/USBANLZ)."])
        XCTAssertEqual(self.panels.directories, [RekordboxAnalysisAccess.suggestedFolder])
        XCTAssertFalse(access.isGranted)

        let rekordbox = try self.folder("rekordbox")
        try FileManager.default.createDirectory(
            at: RekordboxAnalysisAccess.analysisFolder(in: rekordbox), withIntermediateDirectories: true
        )
        self.panels.folder = rekordbox
        await content.allowRekordboxAnalysis()
        XCTAssertTrue(access.isGranted)
        XCTAssertEqual(granted, 1)

        self.panels.folder = nil
        await content.allowRekordboxAnalysis()
        XCTAssertEqual(granted, 1, "cancelled panel")
    }

    private final class FakeTagWriting: TagWriting, @unchecked Sendable {
        var isEnabled = false
        var summary = TagWriteSummary(filesToUpdate: 2, perField: [.bpm: 2])
        private(set) var calls: [String] = []
        var report: TagWriteReport?

        func setEnabled(_ enabled: Bool) {
            self.isEnabled = enabled
            self.calls.append("enabled \(enabled)")
        }

        func preview(rowIDs: Set<UUID>?) async -> TagWriteSummary {
            self.calls.append("preview \(rowIDs?.count ?? -1)")
            return self.summary
        }

        func write(rowIDs: Set<UUID>?, onlyDue: Bool) async -> TagWriteReport {
            self.calls.append("write \(rowIDs?.count ?? -1) \(onlyDue)")
            return TagWriteReport(written: 2)
        }

        func lastReport() -> TagWriteReport? {
            self.report
        }
    }

    private func tagContent(_ writer: FakeTagWriting) -> LibraryModuleContent {
        let content = LibraryModuleContent(
            skin: ClassicModernSkin(), controller: nil, playlist: self.playlist, audioPlayer: nil,
            panels: self.panels, defaults: self.defaults, tagWriter: writer
        )
        content.frame = CGRect(origin: .zero, size: CGSize(width: 1000, height: 470))
        self.contents.append(content)
        return content
    }

    func testTurningTagWritingOnShowsSummaryThenWrites() async {
        let writer = FakeTagWriting()
        let content = self.tagContent(writer)
        await content.toggleTagWriting()
        XCTAssertFalse(content.tagSummaryView.isHidden)
        XCTAssertEqual(content.tagSummaryView.summaryLines.first, "2 files to update")
        XCTAssertEqual(writer.calls, ["preview -1"])

        content.tagSummaryView.writeButton.action?()
        await self.eventually { writer.calls.count == 3 }
        XCTAssertEqual(writer.calls, ["preview -1", "enabled true", "write -1 false"])
        XCTAssertTrue(content.tagSummaryView.isHidden)
    }

    func testCancelLeavesTagWritingOff() async {
        let writer = FakeTagWriting()
        let content = self.tagContent(writer)
        await content.toggleTagWriting()
        content.tagSummaryView.cancelButton.action?()
        XCTAssertTrue(content.tagSummaryView.isHidden)
        XCTAssertFalse(writer.isEnabled)
        XCTAssertEqual(writer.calls, ["preview -1"])
    }

    func testTurningTagWritingOffIsImmediate() async {
        let writer = FakeTagWriting()
        writer.isEnabled = true
        let content = self.tagContent(writer)
        await content.toggleTagWriting()
        XCTAssertEqual(writer.calls, ["enabled false"])
        XCTAssertTrue(content.tagSummaryView.isHidden)
    }

    func testWriteTagsForSelectionUsesSelectionAndKeepsSetting() async {
        let rows = (0 ..< 3).map { index in
            LibraryRow(
                id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/\(index).mp3"),
                title: "\(index)", artist: "Artist", album: "", albumArtist: "", genre: nil, trackNumber: nil,
                duration: 60, fileSize: 1, bpm: nil, musicalKey: nil, bitrate: 0, bitrateIsDerived: false, codec: "mp3",
                isAvailable: true, searchKey: "\(index)"
            )
        }
        let services = LibraryBrowserServices(
            query: { query, generation in query.evaluate(rows: rows, snapshotVersion: 0, generation: generation) },
            rows: { ids in rows.filter { ids.contains($0.id) } },
            versions: { AsyncStream { _ in } },
            progress: { AsyncStream { _ in } },
            roots: { [] }
        )
        let writer = FakeTagWriting()
        let content = self.tagContent(writer)
        content.attach(model: LibraryBrowserModel(services: services, playlist: self.playlist, bookmarkStore: .shared, beep: {}))
        await self.eventually { content.table.rows.count == 3 }
        content.selectAllRows()

        await content.writeTagsForSelection()
        content.tagSummaryView.writeButton.action?()
        await self.eventually { writer.calls.count == 2 }
        XCTAssertEqual(writer.calls, ["preview 3", "write 3 false"])
        XCTAssertFalse(writer.isEnabled)
    }

    func testReportShowsTagSectionsOnlyWithEntries() {
        let view = LibraryRekordboxReportView(skin: ClassicModernSkin())
        var report = RekordboxSyncReport(fileName: "collection.xml")
        report.matched = 3
        view.show(report, tags: TagWriteReport(written: 3))
        XCTAssertFalse(view.entryLines.contains("TEMPO HALF OR DOUBLE: CHECK IN REKORDBOX"))
        view.show(report, tags: TagWriteReport(written: 1, skippedReadOnly: ["/r.mp3"], failed: ["/f.mp3"], halfDouble: ["/h.mp3"]))
        XCTAssertEqual(view.entryLines, [
            "TEMPO HALF OR DOUBLE: CHECK IN REKORDBOX", "/h.mp3", "TAGS NOT WRITTEN", "/r.mp3", "/f.mp3",
        ])
    }

    func testReportTextIsAccessible() {
        let view = LibraryRekordboxReportView(skin: ClassicModernSkin())
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        var report = RekordboxSyncReport(fileName: "collection.xml")
        report.matched = 3
        report.unmatched = ["/Music/Old/a.mp3"]
        view.show(report)
        view.layoutSubtreeIfNeeded()

        let texts = (view.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityValue() as? String }
        XCTAssertTrue(texts.contains("3 of 4 tracks matched"), "\(texts)")
        XCTAssertTrue(texts.contains("/Music/Old/a.mp3"), "\(texts)")
        XCTAssertTrue((view.accessibilityChildren() ?? []).contains { ($0 as? NSView) === view.closeButton })
    }

    func testRootsItemOpensReport() async throws {
        let (content, states, root) = await self.rekordboxContent()
        states.yield(self.syncedState(root, matched: 7))
        await self.eventually { content.rekordboxState.sources.count == 1 }
        let submenu = try XCTUnwrap(content.rootsMenu().items.first { $0.submenu != nil }?.submenu)
        let index = try XCTUnwrap(submenu.items.firstIndex { $0.title == "View rekordbox Report" })
        submenu.performActionForItem(at: index)
        XCTAssertFalse(content.reportView.isHidden)
        XCTAssertEqual(content.reportView.report?.matched, 7)
        content.reportView.closeButton.action?()
        XCTAssertTrue(content.reportView.isHidden)

        submenu.performActionForItem(at: index)
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        XCTAssertTrue(content.handleKey(escape))
        XCTAssertTrue(content.reportView.isHidden)
        XCTAssertFalse(content.handleKey(escape), "Esc with no report open is not the Library's")
    }

    func testIndicatorClickOpensLatestReport() async {
        let (content, states, root) = await self.rekordboxContent()
        states.yield(self.syncedState(root, matched: 3))
        await self.eventually { !content.footer.rekordboxButton.isHidden }
        content.footer.rekordboxButton.action?()
        XCTAssertFalse(content.reportView.isHidden)
        XCTAssertEqual(content.reportView.report?.matched, 3)
    }

    // MARK: - Ratings to import

    private func button(_ toImport: Int, syncedAt date: Date = Date()) -> LibraryFooterView {
        let footer = LibraryFooterView(skin: ClassicModernSkin())
        footer.frame = LibraryModuleLayout.frames(size: CGSize(width: 910, height: 470)).footer
        footer.update(
            trackCount: 12345, totalDuration: 999 * 3600, progress: nil, missing: 1234, showingMissing: false,
            rekordbox: .idle(lastSync: date), toImport: toImport
        )
        footer.layoutSubtreeIfNeeded()
        return footer
    }

    func testFooterShowsTracksToImport() throws {
        let date = try XCTUnwrap(Calendar.current.date(bySettingHour: 14, minute: 30, second: 0, of: Date()))
        XCTAssertEqual(self.button(7, syncedAt: date).rekordboxButton.label, "REKORDBOX 14:30 · 7 TO IMPORT")
        XCTAssertEqual(self.button(0, syncedAt: date).rekordboxButton.label, "REKORDBOX 14:30")
        XCTAssertEqual(LibraryFooterView.rekordboxText(.syncing, toImport: 7), "REKORDBOX SYNCING")
    }

    func testFooterFitsAt910Points() throws {
        let earlier = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -40, to: Date()))
        let footer = self.button(123, syncedAt: earlier)
        let button = footer.rekordboxButton
        let text = AmpXLabel(
            text: button.label ?? "", color: .clear, fontSize: AmpXMetrics.keyLabelFontSize, weight: AmpXButton.keyLabelWeight
        ).measuredSize(skin: ClassicModernSkin())
        XCTAssertGreaterThanOrEqual(button.frame.width, text.width + 16)
        XCTAssertLessThan(footer.missingButton.frame.maxX, button.frame.minX)
        XCTAssertLessThan(button.frame.maxX, footer.rootsButton.frame.minX)
        XCTAssertGreaterThan(footer.missingButton.frame.minX, footer.lampRect.maxX)
        XCTAssertEqual(self.button(0).rekordboxButton.frame.width, 150)
    }

    func testFooterAndReportFollowTheTracksToImport() async {
        let (content, states, root) = await self.rekordboxContent()
        states.yield(self.syncedState(root, matched: 3))
        await self.eventually { !content.footer.rekordboxButton.isHidden }
        let (stream, pending) = AsyncStream.makeStream(of: [UUID: [String]].self)
        content.attachRekordboxPending(stream)
        pending.yield([root.id: ["/Music/DJ/a.mp3", "/Music/DJ/b.mp3"]])
        await self.eventually { content.footer.rekordboxButton.label?.hasSuffix(" · 2 TO IMPORT") == true }
        content.footer.rekordboxButton.action?()
        XCTAssertEqual(content.reportView.entryLines, ["TO IMPORT IN REKORDBOX", "/Music/DJ/a.mp3", "/Music/DJ/b.mp3"])
        pending.yield([:])
        await self.eventually { content.footer.rekordboxButton.label?.contains("IMPORT") == false }
    }

    func testReportListsTracksToImport() {
        let view = LibraryRekordboxReportView(skin: ClassicModernSkin())
        var report = RekordboxSyncReport(fileName: "collection.xml")
        report.unmatched = ["/Music/Old/a.mp3"]
        view.show(report, toImport: ["/Music/DJ/new.flac"])
        XCTAssertEqual(view.entryLines, [
            "TO IMPORT IN REKORDBOX", "/Music/DJ/new.flac", "NOT IN ANY LIBRARY FOLDER", "/Music/Old/a.mp3",
        ])
        XCTAssertTrue(LibraryRekordboxReportView.headings.contains("TO IMPORT IN REKORDBOX"))
    }

    func testReportListsRatingsNotWritten() {
        let view = LibraryRekordboxReportView(skin: ClassicModernSkin())
        let tags = TagWriteReport(written: 0, skippedReadOnly: ["/r.mp3"], ratingsNotWritten: ["/r.mp3", "/s.flac"])
        view.show(RekordboxSyncReport(fileName: "collection.xml"), tags: tags)
        XCTAssertEqual(view.entryLines, ["TAGS NOT WRITTEN", "/r.mp3", "/s.flac"])
    }

    func testNoExportShowsNothing() async throws {
        let (content, states, _) = await self.rekordboxContent()
        states.yield(RekordboxSyncState(status: .hidden, sources: []))
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        XCTAssertTrue(content.footer.rekordboxButton.isHidden)
        XCTAssertTrue(content.reportView.isHidden)
        let submenu = try XCTUnwrap(content.rootsMenu().items.first { $0.submenu != nil }?.submenu)
        XCTAssertFalse(submenu.items.contains { $0.title.hasPrefix("rekordbox") || $0.title == "View rekordbox Report" })
        XCTAssertTrue(self.panels.errors.isEmpty)
    }
}
