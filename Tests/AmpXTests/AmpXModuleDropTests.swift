@testable import AmpX
import AppKit
import XCTest

/// First use design § Getting music in: files dropped anywhere on the Player and Playlist windows.
@MainActor
final class AmpXModuleDropTests: XCTestCase {
    @MainActor
    private final class FakeDrag: NSObject, @MainActor NSDraggingInfo {
        let draggingPasteboard: NSPasteboard

        init(_ objects: [any NSPasteboardWriting]) {
            self.draggingPasteboard = NSPasteboard(name: .init("AmpXModuleDropTests.\(UUID().uuidString)"))
            super.init()
            self.draggingPasteboard.clearContents()
            self.draggingPasteboard.writeObjects(objects)
        }

        var draggingDestinationWindow: NSWindow? { nil }
        var draggingSourceOperationMask: NSDragOperation { .copy }
        var draggingLocation: NSPoint { .zero }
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

    private var dropped: [[URL]] = []

    private func makeView() -> AmpXModuleView {
        let skin = ClassicModernSkin()
        let view = AmpXModuleView(moduleID: .player, content: AmpXModuleContent(skin: skin), skin: skin)
        view.onDropFiles = { self.dropped.append($0) }
        return view
    }

    func testDroppedFilesReachTheOwner() {
        let view = self.makeView()
        let urls = ["/Music/b.mp3", "/Music/a.flac"].map { URL(fileURLWithPath: $0) }
        let drag = FakeDrag(urls.map { $0 as NSURL })
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        XCTAssertTrue(view.performDragOperation(drag))
        XCTAssertEqual(self.dropped, [urls])
    }

    func testTextAndWebLinksAreRefused() throws {
        let view = self.makeView()
        for drag in try [FakeDrag(["some text" as NSString]), FakeDrag([XCTUnwrap(NSURL(string: "https://example.com/a.mp3"))])] {
            XCTAssertEqual(view.draggingEntered(drag), [])
            XCTAssertFalse(view.performDragOperation(drag))
        }
        XCTAssertEqual(self.dropped, [])
    }

    func testFilesThePlaylistCannotUseAreRefused() {
        let view = self.makeView()
        let drag = FakeDrag(["/Pictures/cover.jpg", "/Documents/notes.pdf"].map { NSURL(fileURLWithPath: $0) })
        XCTAssertEqual(view.draggingEntered(drag), [])
        XCTAssertFalse(view.performDragOperation(drag))
        XCTAssertEqual(self.dropped, [])
    }

    func testAMixedDropKeepsMusicFoldersAndPlaylists() {
        let view = self.makeView()
        let folder = FileManager.default.temporaryDirectory
        let music = [URL(fileURLWithPath: "/Music/a.flac"), folder, URL(fileURLWithPath: "/Music/set.m3u8")]
        let drag = FakeDrag(([URL(fileURLWithPath: "/Music/cover.jpg")] + music).map { $0 as NSURL })
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        XCTAssertTrue(view.performDragOperation(drag))
        XCTAssertEqual(self.dropped.map { $0.map(\.standardizedFileURL.path) }, [music.map(\.standardizedFileURL.path)])
    }

    func testOnlyThePlayerAndPlaylistWindowsTakeDrops() throws {
        let coordinator = AmpXHostCoordinator(
            state: AmpXModuleState(), skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore(),
            screen: AmpXTestScreen.standard, entheaEnabled: true
        )
        self.addTeardownBlock { @MainActor in coordinator.hideAllWindowsForTesting() }
        for id in AmpXModuleID.allCases {
            coordinator.reopenModule(id)
            let view = try XCTUnwrap(coordinator.moduleView(for: id), "\(id)")
            let takesDrops = view.registeredDraggedTypes.contains(.fileURL)
            XCTAssertEqual(takesDrops, id == .player || id == .playlist, "\(id)")
        }
    }
}
