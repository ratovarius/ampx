@testable import AmpX
import AppKit
import XCTest

@MainActor
final class PlaylistRowDragTests: XCTestCase {
    private var manager: PlaylistManager!
    private var adapter: PlaylistKeyboardAdapter!

    override func setUp() {
        super.setUp()
        self.manager = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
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
