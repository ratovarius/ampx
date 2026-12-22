import AVFoundation
@testable import AmpX
import XCTest

/// Practice Decks plan Task 8 and Review Focus 4: opening and closing DECKS.
@MainActor
final class DecksWindowTests: XCTestCase {
    private var player: AudioPlayer!
    private var controller: DecksController!
    private var window: DecksWindowController!
    private var playlist: PlaylistManager!

    override func setUp() async throws {
        self.player = AudioPlayer(installRemoteCommands: false)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let avEngine = AVAudioEngine()
        try avEngine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        self.playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(),
            restoreBookmarks: false,
            restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.controller = DecksController(
            playlist: self.playlist,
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

    /// A media key, or a double-click in the Playlist, while practising.
    func testStartingTheMainPlayerPausesTheDecks() async throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("decks-window-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
            buffer.frameLength = 44100
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        }
        self.playlist.addTracks([Track(title: "t", artist: "a", duration: 1, url: url)])
        self.window.showWindow(nil)
        self.window.tick()
        for deck in 0 ..< 2 {
            self.controller.load(deck: deck)
            await self.controller.pendingLoad(deck)?.value
            self.controller.playPressed(deck: deck)
        }
        self.window.tick()
        XCTAssertTrue(self.controller.decks.allSatisfy(\.isPlaying))
        self.player.isPlaying = true
        self.window.tick()
        XCTAssertFalse(self.controller.decks.contains(where: \.isPlaying))
        XCTAssertTrue(self.player.isPlaying)
    }

    func testClosingCallsOnClose() {
        var closed = false
        self.window.onClose = { closed = true }
        self.window.showWindow(nil)
        self.window.close()
        XCTAssertTrue(closed)
    }

    private func key(_ code: Int, down: Bool = true, repeat isRepeat: Bool = false, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: self.window.window?.windowNumber ?? 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: isRepeat, keyCode: UInt16(code)
        ))
    }

    /// The app's Winamp hotkeys (Z/X/C/V/B) match in any key window; DECKS keeps its keys.
    func testAppKeyRouterYieldsToDecks() throws {
        XCTAssertTrue(AmpXKeyRouter.yieldsKeys(to: try XCTUnwrap(self.window.window)))
        XCTAssertFalse(AmpXKeyRouter.yieldsKeys(to: NSWindow()))
        XCTAssertFalse(AmpXKeyRouter.yieldsKeys(to: nil))
    }

    /// Bare L is File ▸ Add Files…; in DECKS it is deck 2's jog, so the window claims it before the menu.
    func testConsoleKeysWinOverBareMenuShortcuts() throws {
        self.window.showWindow(nil)
        let content = try XCTUnwrap(self.window.window?.contentView)
        XCTAssertTrue(content.performKeyEquivalent(with: try self.key(37))) // L
        XCTAssertEqual(self.controller.decks[1].tempo.bend, 0.03, accuracy: 1e-9)
        for unmapped in [9, 11, 5] { // V and B are the main player's Stop and Next Track; G
            XCTAssertTrue(content.performKeyEquivalent(with: try self.key(unmapped)))
        }
        XCTAssertFalse(content.performKeyEquivalent(with: try self.key(37, flags: .command))) // ⌘L stays the menu's
    }

    func testKeysDriveTheMixer() throws {
        self.window.showWindow(nil)
        let panel = try XCTUnwrap(self.window.panelView)
        XCTAssertTrue(self.window.window?.firstResponder === panel)
        panel.keyDown(with: try self.key(3)) // F: fader 1 up
        panel.keyDown(with: try self.key(3, repeat: true))
        XCTAssertEqual(self.controller.mixer.channels[0].fader, 0.05, accuracy: 1e-9)
        panel.keyDown(with: try self.key(15)) // R: LOW 1 down
        XCTAssertEqual(self.controller.mixer.channels[0].low, 0.45, accuracy: 1e-9)
        panel.keyDown(with: try self.key(123)) // ←
        XCTAssertEqual(self.controller.mixer.crossfader, 0.45, accuracy: 1e-9)
        panel.keyDown(with: try self.key(49)) // Space
        XCTAssertEqual(self.controller.mixer.crossfader, 0.5, accuracy: 1e-9)
        panel.keyDown(with: try self.key(8)) // C: headphones cue 1
        panel.keyDown(with: try self.key(8, repeat: true))
        XCTAssertTrue(self.controller.mixer.channels[0].cue)
    }

    /// macOS repeats only the last key pressed, so the panel repeats held keys itself.
    func testTwoHeldKeysRepeatTogether() throws {
        self.window.showWindow(nil)
        let panel = try XCTUnwrap(self.window.panelView)
        self.controller.mixer.channels[0].fader = 0.5
        self.controller.mixer.channels[1].fader = 0.5
        panel.keyDown(with: try self.key(2)) // D: fader 1 down
        panel.keyDown(with: try self.key(38)) // J: fader 2 up
        for _ in 0 ..< 14 {
            panel.repeatHeldKeys()
        }
        XCTAssertEqual(self.controller.mixer.channels[0].fader, 0.35, accuracy: 1e-9)
        XCTAssertEqual(self.controller.mixer.channels[1].fader, 0.65, accuracy: 1e-9)
        panel.keyUp(with: try self.key(2, down: false))
        panel.repeatHeldKeys()
        panel.repeatHeldKeys()
        XCTAssertEqual(self.controller.mixer.channels[0].fader, 0.35, accuracy: 1e-9)
        XCTAssertEqual(self.controller.mixer.channels[1].fader, 0.7, accuracy: 1e-9)
    }

    /// Key-ups go to another window once DECKS loses focus.
    func testLosingFocusReleasesHeldKeys() throws {
        self.window.showWindow(nil)
        let panel = try XCTUnwrap(self.window.panelView)
        panel.keyDown(with: try self.key(38)) // J
        panel.keyDown(with: try self.key(1)) // S: jog deck 1
        self.window.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        for _ in 0 ..< 14 {
            panel.repeatHeldKeys()
        }
        XCTAssertEqual(self.controller.mixer.channels[1].fader, 0.05, accuracy: 1e-9)
        XCTAssertEqual(self.controller.decks[0].tempo.bend, 0)
    }

    func testJogKeyBendsWhileHeld() throws {
        self.window.showWindow(nil)
        let panel = try XCTUnwrap(self.window.panelView)
        panel.keyDown(with: try self.key(1)) // S: jog deck 1 +3%
        XCTAssertEqual(self.controller.decks[0].tempo.bend, 0.03, accuracy: 1e-9)
        panel.keyUp(with: try self.key(1, down: false))
        XCTAssertEqual(self.controller.decks[0].tempo.bend, 0)
    }

    func testShiftKeyIsTheConsoleShift() throws {
        self.window.showWindow(nil)
        let panel = try XCTUnwrap(self.window.panelView)
        let shift = try XCTUnwrap(NSEvent.keyEvent(
            with: .flagsChanged, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56
        ))
        panel.flagsChanged(with: shift)
        XCTAssertTrue(self.controller.shiftHeld)
    }
}

private struct EmptyDecksTrackSource: DecksTrackSource {
    func info(for _: Track) async -> DeckTrackInfo {
        DeckTrackInfo(bpm: nil, camelotKey: nil, grid: nil, cues: [])
    }
}
