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
                "Play/Pause",
                "Play",
                "Pause",
                "Stop",
                "Previous Track",
                "Next Track",
                "Volume Up",
                "Volume Down",
                "Shuffle",
                "Repeat",
                "Automix",
                "Automix Options",
                "Mix Now",
                "Rehearse Transitions",
                "Rehearse Marked Only",
                "Show Remaining Time",
                "Normalize Volume (ReplayGain)",
            ]
        )
    }

    func testViewPanelsMatchClassicChrome() {
        XCTAssertEqual(
            AmpXMenuCatalog.ViewPanel.allCases.map(\.rawValue),
            ["Equalizer", "Playlist", "Library", "Automix", "Visualizer"]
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
