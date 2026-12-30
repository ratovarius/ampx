@testable import AmpX
import AppKit
import XCTest

/// First use design § Getting music in: what an empty Playlist shows.
@MainActor
final class PlaylistEmptyViewTests: XCTestCase {
    private final class PickerSpy: PlaylistManager {
        var pickers: [String] = []

        override func showFilePicker() {
            self.pickers.append("files")
        }

        override func showFolderPicker() {
            self.pickers.append("folder")
        }
    }

    private var audio: AudioPlayer!

    override func setUp() async throws {
        self.audio = AudioPlayer(installRemoteCommands: false, startEngine: false)
    }

    override func tearDown() async throws {
        self.audio = nil
    }

    private func makeContent(_ manager: PlaylistManager? = nil) -> (PlaylistModuleContent, PlaylistManager) {
        let manager = manager ?? PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        return (PlaylistModuleContent(skin: ClassicModernSkin(), manager: manager, audioPlayer: self.audio), manager)
    }

    func testShowsOnlyWhileThePlaylistIsEmpty() {
        let (content, manager) = self.makeContent()
        waitForMainQueue()
        XCTAssertFalse(content.emptyView.isHidden)
        manager.addTracks([Track(title: "A", artist: "Artist")])
        waitForMainQueue()
        XCTAssertTrue(content.emptyView.isHidden)
        manager.tracks = []
        waitForMainQueue()
        XCTAssertFalse(content.emptyView.isHidden)
        content.referencePresentation = AmpXReferenceRenderingTests.playlistReference
        XCTAssertTrue(content.emptyView.isHidden)
    }

    /// The saved playlist loads after the window opens; the hint must not flash before it.
    func testStaysHiddenWhileTheSavedPlaylistLoads() throws {
        let suite = "PlaylistEmptyViewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = PlaylistStateStore(userDefaults: defaults)
        state.saveState(PersistedPlaylistState(
            trackPaths: ["/tmp/missing-\(UUID().uuidString).mp3"], currentIndex: 0, shuffleEnabled: false, repeatEnabled: false
        ))
        let (content, manager) = self.makeContent(PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: true,
            bookmarkStore: SecurityScopedBookmarkStore(userDefaults: defaults), stateStore: state,
            alertPresenter: SilentPlaylistAlertPresenter()
        ))
        XCTAssertTrue(manager.isRestoringState)
        XCTAssertTrue(content.emptyView.isHidden)
        waitForMainQueue(until: { !content.emptyView.isHidden })
        XCTAssertFalse(content.emptyView.isHidden, "nothing could be restored")
    }

    /// A large folder takes a while: the hint must not ask for the music again, nor Play for files.
    func testSaysSoWhileMusicIsBeingAdded() throws {
        let suite = "PlaylistEmptyViewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let spy = PickerSpy(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            bookmarkStore: SecurityScopedBookmarkStore(userDefaults: defaults),
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        let (content, _) = self.makeContent(spy)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PlaylistEmptyViewTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        spy.importDroppedURLs([folder])
        XCTAssertFalse(content.emptyView.isHidden)
        XCTAssertEqual(content.emptyView.title, "ADDING MUSIC…")
        XCTAssertTrue(content.emptyView.addFilesKey.isHidden)
        XCTAssertTrue(content.emptyView.addFolderKey.isHidden)
        XCTAssertTrue(spy.startIfNothingLoaded(isActive: false))
        XCTAssertEqual(spy.pickers, [])

        waitForMainQueue(until: { content.emptyView.title == "DROP MUSIC HERE" })
        XCTAssertEqual(content.emptyView.title, "DROP MUSIC HERE", "the folder had no music")
        XCTAssertFalse(content.emptyView.addFilesKey.isHidden)

        let song = folder.appendingPathComponent("song.mp3")
        try Data([0]).write(to: song)
        spy.importDroppedURLs([song])
        XCTAssertEqual(content.emptyView.title, "ADDING MUSIC…")
        waitForMainQueue(until: { spy.tracks.count == 1 })
        XCTAssertTrue(content.emptyView.isHidden)
        XCTAssertFalse(spy.isAddingTracks)
    }

    func testKeysOpenThePickers() {
        let spy = PickerSpy(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        let (content, _) = self.makeContent(spy)
        content.emptyView.addFilesKey.action?()
        content.emptyView.addFolderKey.action?()
        XCTAssertEqual(spy.pickers, ["files", "folder"])
    }

    func testFitsTheSmallestPlaylist() {
        let (content, _) = self.makeContent()
        let empty = content.emptyView
        content.frame = CGRect(x: 0, y: 0, width: AmpXMetrics.minimumPlaylistWidth, height: 400)
        for (height, showsText) in [(AmpXMetrics.minimumPlaylistViewportHeight, false), (AmpXMetrics.defaultPlaylistViewportHeight, true)] {
            content.setRowViewportHeight(height)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(empty.bounds.height, height, accuracy: 0.5)
            XCTAssertEqual(empty.showsText, showsText)
            for key in [empty.addFilesKey, empty.addFolderKey] {
                XCTAssertTrue(empty.bounds.contains(key.frame), "\(key.frame) in \(empty.bounds)")
                XCTAssertTrue(key.bounds.insetBy(dx: 3, dy: 0).contains(key.labelRect))
            }
            XCTAssertFalse(empty.addFilesKey.frame.intersects(empty.addFolderKey.frame))
        }
    }

    func testIsReadAloud() {
        let empty = self.makeContent().0.emptyView
        XCTAssertEqual(empty.addFilesKey.accessibilityTitle, "Add Files")
        XCTAssertEqual(empty.addFolderKey.accessibilityTitle, "Add Folder")
        XCTAssertEqual(empty.accessibilityLabel(), "The playlist is empty. Drop files, folders or playlists here.")
    }
}
