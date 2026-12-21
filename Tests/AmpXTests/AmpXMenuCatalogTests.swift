@testable import AmpX
import XCTest

final class AmpXMenuCatalogTests: XCTestCase {
    func testFileItemsIncludeAddAndPlaylistIO() {
        XCTAssertEqual(
            AmpXMenuCatalog.FileItem.allCases.map(\.rawValue),
            [
                "Add Files…",
                "Add Folder…",
                "Add Library Folder…",
                "Load Playlist…",
                "Save Playlist…",
                "Export Playlist for rekordbox…",
            ]
        )
    }

    func testPlaybackItemsIncludeTransportAndToggles() {
        XCTAssertEqual(
            AmpXMenuCatalog.PlaybackItem.allCases.map(\.rawValue),
            [
                "Play",
                "Pause",
                "Stop",
                "Previous Track",
                "Next Track",
                "Shuffle",
                "Repeat",
                "Automix",
                "Automix Options",
                "Rehearse Transitions",
                "Rehearse Marked Only",
            ]
        )
    }

    func testViewPanelsMatchClassicChrome() {
        XCTAssertEqual(
            AmpXMenuCatalog.ViewPanel.allCases.map(\.rawValue),
            ["Equalizer", "Playlist", "Visualizer", "Library"]
        )
    }

    func testWindowItemDecks() {
        XCTAssertEqual(AmpXMenuCatalog.WindowItem.decks.rawValue, "Decks")
    }

    func testFileShortcutsMatchClassicHotkeysWithoutCommand() {
        XCTAssertEqual(AmpXMenuCatalog.FileShortcut.addFilesKey, "l")
        XCTAssertFalse(AmpXMenuCatalog.FileShortcut.addFilesUsesCommand)
        XCTAssertFalse(AmpXMenuCatalog.FileShortcut.addFilesUsesShift)
        XCTAssertTrue(AmpXMenuCatalog.FileShortcut.addFolderUsesShift)
        XCTAssertFalse(AmpXMenuCatalog.FileShortcut.addFolderUsesCommand)
    }
}
