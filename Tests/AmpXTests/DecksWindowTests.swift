import AVFoundation
@testable import AmpX
import XCTest

/// Practice Decks plan Task 8 and Review Focus 4: opening and closing DECKS.
@MainActor
final class DecksWindowTests: XCTestCase {
    private var player: AudioPlayer!
    private var controller: DecksController!
    private var window: DecksWindowController!

    override func setUp() async throws {
        self.player = AudioPlayer(installRemoteCommands: false)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let avEngine = AVAudioEngine()
        try avEngine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        let playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(),
            restoreBookmarks: false,
            restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.controller = DecksController(
            playlist: playlist,
            source: EmptyDecksTrackSource(),
            engine: DecksAudioEngine(engine: avEngine)
        )
        self.window = DecksWindowController(controller: self.controller, mainPlayer: self.player)
    }

    override func tearDown() async throws {
        self.window.close()
    }

    func testTitleIsDecks() {
        XCTAssertEqual(self.window.window?.title, "DECKS")
    }

    func testShowingPausesAPlayingMainPlayer() {
        self.player.isPlaying = true
        self.window.showWindow(nil)
        XCTAssertEqual(self.player.testing_lastTransportAction, .pause)
        XCTAssertTrue(self.controller.engine.isRunning)
    }

    func testShowingLeavesAPausedMainPlayerAlone() {
        self.window.showWindow(nil)
        XCTAssertNil(self.player.testing_lastTransportAction)
    }

    func testClosingStopsTheConsoleAndDoesNotResumeTheMainPlayer() {
        self.player.isPlaying = true
        self.window.showWindow(nil)
        self.player.isPlaying = false
        self.window.close()
        XCTAssertFalse(self.controller.engine.isRunning)
        XCTAssertEqual(self.player.testing_lastTransportAction, .pause)
    }

    func testClosingCallsOnClose() {
        var closed = false
        self.window.onClose = { closed = true }
        self.window.showWindow(nil)
        self.window.close()
        XCTAssertTrue(closed)
    }
}

private struct EmptyDecksTrackSource: DecksTrackSource {
    func info(for _: Track) async -> DeckTrackInfo {
        DeckTrackInfo(bpm: nil, camelotKey: nil, grid: nil, cues: [])
    }
}
