@testable import AmpX
import XCTest

@MainActor
final class PlaylistRowContextMenuTests: XCTestCase {
    private var player: MockAudioPlayer!
    private var manager: PlaylistManager!
    private var adapter: PlaylistKeyboardAdapter!

    /// XCTest's setUp() is nonisolated; create the NSView from a MainActor helper instead.
    override func setUp() {
        super.setUp()
        self.player = MockAudioPlayer()
        self.manager = PlaylistManager(
            audioPlayer: self.player,
            restoreBookmarks: false,
            restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.adapter = PlaylistKeyboardAdapter(manager: self.manager)
    }

    private func makeRows() -> PlaylistRowsView {
        let rows = PlaylistRowsView(skin: ClassicModernSkin())
        rows.manager = self.manager
        rows.keyboardAdapter = self.adapter
        return rows
    }

    private func tracks(_ names: String...) -> [Track] {
        names.map { Track(title: $0, artist: "Artist", url: URL(fileURLWithPath: "/tmp/\($0).wav")) }
    }

    private func perform(_ title: String, in menu: NSMenu) throws {
        let index = menu.indexOfItem(withTitle: title)
        XCTAssertGreaterThanOrEqual(index, 0, "missing \(title)")
        guard index >= 0 else { throw XCTSkip("missing \(title)") }
        menu.performActionForItem(at: index)
    }

    func testMenuListsClassicRowActions() throws {
        let rows = self.makeRows()
        self.manager.addTracks(self.tracks("A"))
        let menu = try XCTUnwrap(rows.contextMenu(forTrackAt: 0))
        XCTAssertEqual(
            menu.items.map { $0.isSeparatorItem ? "-" : $0.title },
            ["Play", "Get Info", "Show in Finder", "-", "Remove from Playlist", "Move to Trash…"]
        )
        XCTAssertNil(rows.contextMenu(forTrackAt: 1))
    }

    func testShowInLibraryIsBelowShowInFinder() throws {
        let rows = self.makeRows()
        rows.onShowInLibrary = { _ in }
        self.manager.addTracks(self.tracks("A"))
        let menu = try XCTUnwrap(rows.contextMenu(forTrackAt: 0))
        XCTAssertEqual(menu.items.prefix(5).map(\.title), ["Play", "Get Info", "Show in Finder", "Show in Library", ""])
        XCTAssertFalse(menu.items[3].isEnabled, "nothing says it is in the library")
    }

    func testRightClickOnUnselectedRowSelectsOnlyThatRow() throws {
        let rows = self.makeRows()
        let tracks = self.tracks("A", "B", "C")
        self.manager.addTracks(tracks)
        self.adapter.selection.selectAll(orderedIDs: [tracks[0].id, tracks[1].id])
        _ = try XCTUnwrap(rows.contextMenu(forTrackAt: 2))
        XCTAssertEqual(self.adapter.selection.selectedIDs, [tracks[2].id])
    }

    func testRightClickInsideSelectionKeepsIt() throws {
        let rows = self.makeRows()
        let tracks = self.tracks("A", "B", "C")
        self.manager.addTracks(tracks)
        self.adapter.selection.selectAll(orderedIDs: [tracks[0].id, tracks[1].id])
        _ = try XCTUnwrap(rows.contextMenu(forTrackAt: 1))
        XCTAssertEqual(self.adapter.selection.selectedIDs, [tracks[0].id, tracks[1].id])
    }

    func testPlayStartsTheClickedTrack() throws {
        let rows = self.makeRows()
        self.manager.addTracks(self.tracks("A", "B"))
        let menu = try XCTUnwrap(rows.contextMenu(forTrackAt: 1))
        try self.perform("Play", in: menu)
        XCTAssertEqual(self.manager.currentIndex, 1)
    }

    func testRemoveFromPlaylistRemovesTheSelection() throws {
        let rows = self.makeRows()
        let tracks = self.tracks("A", "B", "C")
        self.manager.addTracks(tracks)
        self.adapter.selection.selectAll(orderedIDs: [tracks[0].id, tracks[1].id])
        let menu = try XCTUnwrap(rows.contextMenu(forTrackAt: 0))
        try self.perform("Remove from Playlist", in: menu)
        XCTAssertEqual(self.manager.tracks.map(\.id), [tracks[2].id])
        XCTAssertTrue(self.adapter.selection.selectedIDs.isEmpty)
    }

    func testShowInFinderRevealsTheClickedTrack() throws {
        let rows = self.makeRows()
        let tracks = self.tracks("A", "B")
        self.manager.addTracks(tracks)
        var revealed: [URL] = []
        rows.revealInFinder = { revealed += $0 }
        try self.perform("Show in Finder", in: XCTUnwrap(rows.contextMenu(forTrackAt: 1)))
        XCTAssertEqual(revealed, [tracks[1].url])
    }

    func testMoveToTrashAsksOnceAndTrashesTheSelection() throws {
        let rows = self.makeRows()
        let folder = try LibraryTestSupport.temporaryDirectory(self)
        let files = ["one", "two"].map { folder.appendingPathComponent("ampx-trash-\($0)-\(UUID().uuidString).wav") }
        files.forEach { FileManager.default.createFile(atPath: $0.path, contents: Data([0x00, 0x01])) }
        let keep = self.tracks("Keep")[0]
        let doomed = files.map { Track(title: $0.lastPathComponent, artist: "Artist", url: $0) }
        self.manager.tracks = [doomed[0], keep, doomed[1]]
        self.adapter.selection.selectAll(orderedIDs: doomed.map(\.id))

        var confirmed: [[URL]] = []
        rows.confirmDiskRemoval = { urls in
            confirmed.append(urls)
            return false
        }
        try self.perform("Move to Trash…", in: XCTUnwrap(rows.contextMenu(forTrackAt: 2)))
        XCTAssertEqual(confirmed, [files])
        XCTAssertEqual(self.manager.tracks.count, 3)
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })

        rows.confirmDiskRemoval = { _ in true }
        try self.perform("Move to Trash…", in: XCTUnwrap(rows.contextMenu(forTrackAt: 2)))
        XCTAssertEqual(self.manager.tracks.map(\.id), [keep.id])
        XCTAssertFalse(files.contains { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertTrue(self.adapter.selection.selectedIDs.isEmpty)
    }

    func testFooterMenusShowTheirShortcuts() throws {
        let footer = PlaylistFooterView(
            skin: ClassicModernSkin(), manager: self.manager, audioPlayer: AudioPlayer(installRemoteCommands: false, startEngine: false),
            keyboardAdapter: self.adapter
        )
        let expected: [(String, [String], [String])] = [
            ("ADD", ["Add Files…", "Add Folder…"], ["l", "l"]),
            ("REM", ["Remove", "Crop", "Clear Playlist"], ["\u{8}", "\u{8}", "\u{8}"]),
            ("SEL", ["Select All", "Select None", "Invert Selection"], ["a", "", "i"]),
            (
                "MISC", ["Sort by Title", "Sort by Filename", "Sort by Path", "Reverse", "Randomize", "Get Info"],
                ["1", "2", "3", "r", "r", "3"]
            ),
            ("LIST OPTS", ["New Playlist", "Save Playlist…", "Load Playlist…"], ["", "s", "o"]),
        ]
        for (label, titles, keys) in expected {
            let items = try XCTUnwrap(footer.makeMenu(for: label)).items.filter { !$0.isSeparatorItem }
            XCTAssertEqual(items.map(\.title), titles)
            XCTAssertEqual(items.map(\.keyEquivalent), keys, label)
            XCTAssertTrue(items.allSatisfy { $0.target != nil }, label)
        }
        self.manager.addTracks(self.tracks("A", "B"))
        try self.perform("Select All", in: XCTUnwrap(footer.makeMenu(for: "SEL")))
        XCTAssertEqual(self.adapter.selection.selectedIDs.count, 2)
    }

    func testEditSelectAllReachesThePlaylist() {
        let content = PlaylistModuleContent(
            skin: ClassicModernSkin(), manager: self.manager, audioPlayer: AudioPlayer(installRemoteCommands: false, startEngine: false)
        )
        self.manager.addTracks(self.tracks("A", "B"))
        content.setEffectivelyVisible(true)
        content.selectAll(nil)
        AmpXPlaylistKeyboard.removeSelectedTracks()
        content.setEffectivelyVisible(false)
        XCTAssertTrue(self.manager.tracks.isEmpty)
    }
}
