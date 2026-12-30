@testable import AmpX
import AppKit
import XCTest

@MainActor
final class PlaylistRowDragTests: XCTestCase {
    private var manager: PlaylistManager!
    private var adapter: PlaylistKeyboardAdapter!

    override func setUp() async throws {
        self.manager = try PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            bookmarkStore: self.isolatedBookmarkStore(), alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.manager.tracks = ["A", "B", "C", "D", "E", "F"].map { Track(title: $0, artist: "") }
        self.adapter = PlaylistKeyboardAdapter(manager: self.manager)
    }

    private var titles: String {
        self.manager.tracks.map(\.title).joined()
    }

    private func select(_ titles: String...) {
        self.adapter.selection.selectedIDs = Set(self.manager.tracks.filter { titles.contains($0.title) }.map(\.id))
    }

    /// Presses the first row in `path`, drags through the rest and releases on the last.
    private func drag(_ path: Int...) throws {
        let rows = PlaylistRowsView(skin: ClassicModernSkin())
        rows.manager = self.manager
        rows.keyboardAdapter = self.adapter
        let frame = CGRect(x: 0, y: 0, width: 300, height: PlaylistRowLayout.rowHeight * 6)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = rows
        rows.frame = frame
        func event(_ type: NSEvent.EventType, row: Int) throws -> NSEvent {
            let point = rows.convert(NSPoint(x: 50, y: (CGFloat(row) + 0.5) * PlaylistRowLayout.rowHeight), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        try rows.mouseDown(with: event(.leftMouseDown, row: path[0]))
        for row in path.dropFirst() {
            try rows.mouseDragged(with: event(.leftMouseDragged, row: row))
        }
        try rows.mouseUp(with: event(.leftMouseUp, row: path[path.count - 1]))
    }

    func testDraggingASelectedRowMovesTheWholeSelection() throws {
        self.select("B", "C")
        try self.drag(2, 3, 4)
        XCTAssertEqual(self.titles, "ADEBCF")
        XCTAssertEqual(self.adapter.selection.selectedIDs.count, 2)
    }

    func testSeparateSelectedRowsGatherIntoABlock() throws {
        self.select("A", "C", "E")
        try self.drag(2, 3)
        XCTAssertEqual(self.titles, "BDACEF")
    }

    func testTheBlockStopsAtTheEndsOfTheList() throws {
        self.select("B", "C")
        try self.drag(1, 5, 4)
        XCTAssertEqual(self.titles, "ADEFBC")
        self.select("B", "C")
        try self.drag(5, 0)
        XCTAssertEqual(self.titles, "BCADEF")
    }

    func testDraggingAnUnselectedRowMovesOnlyThatRow() throws {
        self.select("B", "C")
        try self.drag(4, 0)
        XCTAssertEqual(self.titles, "EABCDF")
    }

    func testDroppedFilesLandBetweenTheRowsUnderThePointer() async throws {
        let rows = PlaylistRowsView(skin: ClassicModernSkin())
        rows.manager = self.manager
        let frame = CGRect(x: 0, y: 0, width: 300, height: PlaylistRowLayout.rowHeight * 8)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = rows
        rows.frame = frame
        let file = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("new.mp3")
        FileManager.default.createFile(atPath: file.path, contents: Data([0x00]))
        func fileDrag(row: CGFloat) -> FakeDrag {
            FakeDrag(file, at: rows.convert(NSPoint(x: 40, y: row * PlaylistRowLayout.rowHeight), to: nil))
        }

        XCTAssertTrue(rows.registeredDraggedTypes.contains(.fileURL))
        let picture = FakeDrag(URL(fileURLWithPath: "/Pictures/cover.jpg"), at: rows.convert(NSPoint(x: 40, y: 0), to: nil))
        XCTAssertEqual(rows.draggingEntered(picture), [])
        XCTAssertNil(rows.dropIndex)
        XCTAssertFalse(rows.performDragOperation(picture))
        XCTAssertEqual(rows.draggingEntered(fileDrag(row: 0.2)), .copy)
        XCTAssertEqual(rows.dropIndex, 0)
        XCTAssertEqual(rows.draggingUpdated(fileDrag(row: 7)), .copy)
        XCTAssertEqual(rows.dropIndex, 6)
        rows.draggingExited(nil)
        XCTAssertNil(rows.dropIndex)

        XCTAssertTrue(rows.performDragOperation(fileDrag(row: 1.9)))
        XCTAssertNil(rows.dropIndex)
        for _ in 0 ..< 100 where self.manager.tracks.count == 6 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(self.manager.tracks.firstIndex { $0.url?.lastPathComponent == "new.mp3" }, 2)
    }

    // MARK: - Scrolling (between the Playlist and the Library spec § The Playlist scrolls during a drag)

    private static let viewport = PlaylistRowLayout.rowHeight * 6
    private var windows: [NSWindow] = []

    /// 12 tracks, A to L, in a view 6 rows high.
    private func longList() -> PlaylistRowsView {
        self.manager.tracks = "ABCDEFGHIJKL".map { Track(title: String($0), artist: "") }
        let rows = PlaylistRowsView(skin: ClassicModernSkin())
        rows.manager = self.manager
        rows.keyboardAdapter = self.adapter
        let frame = CGRect(x: 0, y: 0, width: 300, height: Self.viewport)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = rows
        rows.frame = frame
        self.windows.append(window)
        return rows
    }

    private func fileDrag(_ file: URL = URL(fileURLWithPath: "/Music/new.mp3"), y: CGFloat, over rows: NSView) -> FakeDrag {
        FakeDrag(file, at: rows.convert(NSPoint(x: 40, y: y), to: nil))
    }

    private func mouse(_ type: NSEvent.EventType, y: CGFloat, in rows: PlaylistRowsView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: rows.convert(NSPoint(x: 50, y: y), to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: rows.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    func testScrollSpeedGrowsTowardTheEdge() {
        func speed(_ y: CGFloat, _ viewport: CGFloat = 200) -> CGFloat {
            PlaylistRowLayout.dragScrollSpeed(y: y, viewport: viewport)
        }
        XCTAssertEqual([100, 25, 175].map { speed($0) }, [0, 0, 0])
        XCTAssertEqual([24, 12, 0, -50].map { speed($0) }, [-60, -330, -600, -600])
        XCTAssertEqual([176, 188, 200, 900].map { speed($0) }, [60, 330, 600, 600])
        XCTAssertEqual([20, 10, 0].map { speed($0, 40) }, [0, -60, -600])
    }

    func testHoldingFilesAtTheBottomScrollsAndDropsThere() async throws {
        let rows = self.longList()
        var reported: CGFloat?
        rows.onScrollOffsetChange = { reported = $0 }
        let file = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("new.mp3")
        FileManager.default.createFile(atPath: file.path, contents: Data([0x00]))
        let bottom = self.fileDrag(file, y: Self.viewport - 0.001, over: rows)

        XCTAssertEqual(rows.draggingUpdated(bottom), .copy)
        XCTAssertEqual(rows.dropIndex, 6)
        rows.scrollDrag(by: 0.1)
        XCTAssertEqual(rows.scrollOffset, 60, accuracy: 0.5)
        XCTAssertEqual(reported, rows.scrollOffset)
        XCTAssertEqual(rows.dropIndex, 9)
        rows.scrollDrag(by: 10)
        XCTAssertEqual(rows.scrollOffset, Self.viewport)
        XCTAssertEqual(rows.dropIndex, 12)

        XCTAssertTrue(rows.performDragOperation(bottom))
        for _ in 0 ..< 100 where self.manager.tracks.count == 12 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(self.manager.tracks.last?.url?.lastPathComponent, "new.mp3")
        rows.scrollOffset = 0
        rows.scrollDrag(by: 1)
        XCTAssertEqual(rows.scrollOffset, 0, "the drop ended the drag")
    }

    func testLeavingStopsTheScroll() {
        let rows = self.longList()
        _ = rows.draggingUpdated(self.fileDrag(y: Self.viewport - 1, over: rows))
        XCTAssertTrue(rows.isDragging)
        rows.draggingExited(nil)
        XCTAssertFalse(rows.isDragging)
        rows.scrollDrag(by: 1)
        XCTAssertEqual(rows.scrollOffset, 0)
    }

    func testMovingATrackScrolls() throws {
        let rows = self.longList()
        try rows.mouseDown(with: self.mouse(.leftMouseDown, y: 5, in: rows))
        try rows.mouseDragged(with: self.mouse(.leftMouseDragged, y: Self.viewport - 1, in: rows))
        XCTAssertTrue(rows.isDragging)
        rows.scrollDrag(by: 10)
        XCTAssertEqual(self.titles, "BCDEFGHIJKLA")
        XCTAssertEqual(rows.scrollOffset, Self.viewport)
        try rows.mouseUp(with: self.mouse(.leftMouseUp, y: Self.viewport - 1, in: rows))
        XCTAssertFalse(rows.isDragging)
        rows.scrollOffset = 0
        rows.scrollDrag(by: 1)
        XCTAssertEqual(rows.scrollOffset, 0)
    }

    func testPointerFarBelowMovesOnlyToTheVisibleEdge() throws {
        let rows = self.longList()
        try rows.mouseDown(with: self.mouse(.leftMouseDown, y: 5, in: rows))
        try rows.mouseDragged(with: self.mouse(.leftMouseDragged, y: Self.viewport + 500, in: rows))
        XCTAssertEqual(self.titles, "BCDEFAGHIJKL")
        try rows.mouseUp(with: self.mouse(.leftMouseUp, y: Self.viewport + 500, in: rows))
    }

    func testScrollRunsWhileThePointerStandsStill() async throws {
        let rows = self.longList()
        _ = rows.draggingUpdated(self.fileDrag(y: Self.viewport - 1, over: rows))
        for _ in 0 ..< 100 where rows.scrollOffset < Self.viewport {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(rows.scrollOffset, Self.viewport)
        // Back to the top without leaving: the scroll starts again.
        _ = rows.draggingUpdated(self.fileDrag(y: 1, over: rows))
        for _ in 0 ..< 100 where rows.scrollOffset > 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(rows.scrollOffset, 0)
        rows.draggingExited(nil)
    }

    func testTheListDoesNotJumpToThePlayingTrackDuringADrag() async throws {
        self.manager.tracks = (0 ..< 60).map { Track(title: "\($0)", artist: "") }
        let content = PlaylistModuleContent(
            skin: ClassicModernSkin(), manager: self.manager, audioPlayer: AudioPlayer(installRemoteCommands: false)
        )
        content.frame = CGRect(x: 0, y: 0, width: 490, height: 400)
        let window = NSWindow(contentRect: content.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = content
        self.windows.append(window)
        try await Task.sleep(for: .milliseconds(100))
        let rows = try XCTUnwrap(content.subviews.compactMap { $0 as? PlaylistRowsView }.first)

        _ = rows.draggingUpdated(self.fileDrag(y: rows.bounds.midY, over: rows))
        self.manager.currentIndex = 50
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(content.scrollOffset, 0)
        rows.draggingExited(nil)
        self.manager.currentIndex = 51
        for _ in 0 ..< 100 where content.scrollOffset == 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThan(content.scrollOffset, 0)
    }
}

@MainActor
private final class FakeDrag: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: .init("PlaylistRowDragTests.\(UUID().uuidString)"))
    let draggingLocation: NSPoint

    init(_ file: URL, at location: NSPoint) {
        self.draggingLocation = location
        super.init()
        self.draggingPasteboard.clearContents()
        self.draggingPasteboard.writeObjects([file as NSURL])
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 0 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    func slideDraggedImage(to _: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options _: NSDraggingItemEnumerationOptions, for _: NSView?, classes _: [AnyClass],
        searchOptions _: [NSPasteboard.ReadingOptionKey: Any], using _: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
