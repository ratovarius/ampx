@testable import AmpX
import AppKit
import XCTest

/// Help plan Task 7: the first three steps, to try in the pictures.
@MainActor
final class HelpStartTests: XCTestCase {
    private var help: HelpWindowController!
    private var hosts: AmpXHostCoordinator!
    private var player: AudioPlayer!
    private var playlistPlayer: MockAudioPlayer!
    private var playlist: HelpSpyPlaylist!
    private var running = 0
    private var time = 1000.0

    override func setUp() async throws {
        self.player = AudioPlayer(installRemoteCommands: false, startEngine: false)
        self.playlistPlayer = MockAudioPlayer()
        self.playlist = HelpSpyPlaylist(
            audioPlayer: self.playlistPlayer, restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.hosts = AmpXHostCoordinator(
            state: AmpXModuleState(), skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: self.player, playlistManager: self.playlist, entheaEnabled: false, terminate: {}
        )
        self.help = HelpWindowController(hosts: self.hosts, audioPlayer: self.player, playlistManager: self.playlist)
        self.running = 0
    }

    override func tearDown() async throws {
        self.help.close()
        self.hosts.hideAllWindowsForTesting()
        self.help = nil
        self.hosts = nil
        self.playlist = nil
        self.player = nil
    }

    private func open(step: Int, reducesMotion: Bool = false) throws -> HelpStartView {
        self.help.show(.start)
        let view = try XCTUnwrap(self.help.content.chapterView as? HelpStartView)
        view.end()
        view.reducesMotion = { reducesMotion }
        view.ticker.displayLinkStarter = { [weak self] _ in self?.running += 1 }
        view.ticker.displayLinkStopper = { [weak self] _ in self?.running -= 1 }
        view.begin()
        view.show(step: step)
        return view
    }

    /// Lets the demo run for `seconds`.
    private func run(_ view: HelpStartView, _ seconds: Double) {
        for _ in 0 ... Int((seconds * 20).rounded()) {
            view.ticker.tick(at: self.time)
            self.time += 0.05
        }
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in view: NSView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    private func key(_ code: UInt16) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
        ))
    }

    private func drag(_ folder: HelpFolderView, by offset: CGPoint) throws {
        let picture = try XCTUnwrap(folder.superview)
        let start = CGPoint(x: folder.frame.midX, y: folder.frame.midY)
        try folder.mouseDown(with: self.mouse(.leftMouseDown, start, in: picture))
        let end = CGPoint(x: start.x + offset.x, y: start.y + offset.y)
        try folder.mouseDragged(with: self.mouse(.leftMouseDragged, end, in: picture))
        try folder.mouseUp(with: self.mouse(.leftMouseUp, end, in: picture))
    }

    // MARK: - Add your music

    func testDraggingTheFolderFillsThePlaylist() throws {
        let view = try self.open(step: 0)
        let picture = try XCTUnwrap(view.picture as? HelpFolderPicture)
        XCTAssertEqual(view.title.stringValue, "Drag a folder of music onto the Playlist. Try it here.")
        XCTAssertEqual(picture.playlist?.referencePresentation, HelpSamples.noTracks)
        let home = picture.folder.frame

        try self.drag(picture.folder, by: CGPoint(x: 20, y: 120))
        XCTAssertEqual(picture.folder.frame, home)
        XCTAssertEqual(picture.playlist?.referencePresentation, HelpSamples.noTracks)
        XCTAssertTrue(picture.dropOutline.isHidden)

        try self.drag(picture.folder, by: CGPoint(x: 300, y: -20))
        XCTAssertTrue(picture.folder.isHidden)
        XCTAssertEqual(picture.playlist?.referencePresentation, HelpSamples.tracks)
        XCTAssertEqual(view.title.stringValue, "Your music is in the Playlist. Next: press Play.")
        XCTAssertTrue(picture.dropOutline.isHidden)
        XCTAssertTrue(self.playlist.tracks.isEmpty)
        XCTAssertEqual(self.playlist.pickerCount, 0)
    }

    func testReturnOnTheFolderDropsIt() throws {
        let view = try self.open(step: 0)
        let picture = try XCTUnwrap(view.picture as? HelpFolderPicture)
        XCTAssertTrue(view.focusViews.contains { $0 === picture.folder })
        XCTAssertTrue(picture.folder.accessibilityPerformPress())
        XCTAssertEqual(picture.playlist?.referencePresentation, HelpSamples.tracks)
        XCTAssertFalse(view.focusViews.contains { $0 === picture.folder })
        XCTAssertEqual(self.running, 0)
    }

    func testReturnOnTheFolderLeavesTheFocusOnNext() throws {
        let view = try self.open(step: 0)
        let picture = try XCTUnwrap(view.picture as? HelpFolderPicture)
        self.help.window?.makeFirstResponder(picture.folder)
        XCTAssertTrue(try self.help.content.performKeyEquivalent(with: self.key(36)))
        XCTAssertTrue(picture.folder.isHidden)
        XCTAssertTrue(self.help.window?.firstResponder === view.nextKey)
    }

    func testTheDemoRunsOnceAndStopsWhenTouched() throws {
        let view = try self.open(step: 0)
        var picture = try XCTUnwrap(view.picture as? HelpFolderPicture)
        XCTAssertEqual(self.running, 1)
        self.run(view, 2)
        XCTAssertEqual(picture.playlist?.referencePresentation, HelpSamples.noTracks)
        XCTAssertFalse(picture.dropOutline.isHidden, "over the Playlist by now")
        self.run(view, 0.3)
        XCTAssertEqual(picture.playlist?.referencePresentation, HelpSamples.tracks)
        XCTAssertEqual(self.running, 0)

        view.stepKeys[0].action?()
        picture = try XCTUnwrap(view.picture as? HelpFolderPicture)
        XCTAssertEqual(self.running, 1)
        self.run(view, 1)
        try picture.folder.mouseDown(with: self.mouse(.leftMouseDown, CGPoint(x: 5, y: 5), in: picture.folder))
        XCTAssertEqual(self.running, 0)
        XCTAssertTrue(picture.pointer.isHidden)
        self.run(view, 3)
        XCTAssertEqual(picture.playlist?.referencePresentation, HelpSamples.noTracks)
    }

    // MARK: - Press Play

    func testPlayStartsThePictureOnly() throws {
        let view = try self.open(step: 1)
        let picture = try XCTUnwrap(view.picture as? HelpPlayPicture)
        XCTAssertEqual(picture.player?.referencePresentation, HelpSamples.idle)
        XCTAssertEqual(view.caps.keys, ["Space"])
        let play = try XCTUnwrap(picture.playKey)
        let content = try XCTUnwrap(self.help.window?.contentView)
        let point = play.convert(CGPoint(x: play.bounds.midX, y: play.bounds.midY), to: content.superview)
        XCTAssertTrue(content.hitTest(point) === play)

        XCTAssertTrue(play.accessibilityPerformPress())
        XCTAssertEqual(picture.player?.referencePresentation, HelpSamples.playing)
        XCTAssertEqual(view.title.stringValue, "It plays. ▶ turns green, and the display dances to the music.")
        XCTAssertEqual(self.running, 0)
        XCTAssertEqual(self.playlistPlayer.playCallCount, 0)
        XCTAssertNil(self.player.testing_lastTransportAction)
        XCTAssertEqual(self.playlist.pickerCount, 0)
    }

    /// The step says so; a focused key keeps its own Space.
    func testTheSpaceBarPlaysThePicture() throws {
        let view = try self.open(step: 1, reducesMotion: true)
        self.help.window?.makeFirstResponder(view.stepKeys[0])
        XCTAssertTrue(try self.help.content.performKeyEquivalent(with: self.key(49)))
        XCTAssertEqual(view.step, 0)

        view.show(step: 1)
        let picture = try XCTUnwrap(view.picture as? HelpPlayPicture)
        self.help.window?.makeFirstResponder(nil)
        XCTAssertTrue(try self.help.content.performKeyEquivalent(with: self.key(49)))
        XCTAssertEqual(picture.player?.referencePresentation, HelpSamples.playing)
        XCTAssertEqual(self.playlistPlayer.playCallCount, 0)
        XCTAssertNil(self.player.testing_lastTransportAction)
    }

    func testPlayIsPressedOnceByItself() throws {
        let view = try self.open(step: 1)
        let picture = try XCTUnwrap(view.picture as? HelpPlayPicture)
        self.run(view, 1.8)
        XCTAssertEqual(picture.player?.referencePresentation, HelpSamples.idle)
        self.run(view, 0.2)
        XCTAssertEqual(picture.player?.referencePresentation, HelpSamples.playing)
        XCTAssertEqual(self.running, 0)
    }

    // MARK: - Find the other windows

    func testTheFourKeysShowAndHide() throws {
        let view = try self.open(step: 2)
        let picture = try XCTUnwrap(view.picture as? HelpWindowsPicture)
        func shown() -> [AmpXModuleID] {
            HelpWindowsPicture.windows.filter { picture.stages[$0]?.isHidden == false }
        }
        XCTAssertEqual(picture.keys.map(\.label), ["EQ", "PL", "LIB", "automix"])
        XCTAssertEqual(shown(), [.equalizer, .playlist])
        XCTAssertEqual(picture.keys.map(\.isActive), [true, true, false, false])

        picture.keys[0].action?()
        picture.keys[2].action?()
        XCTAssertEqual(shown(), [.playlist, .library])
        XCTAssertEqual(picture.keys.map(\.isActive), [false, true, true, false])
        XCTAssertEqual(picture.player?.referencePresentation?.equalizerOpen, false)
        XCTAssertEqual(picture.player?.referencePresentation?.libraryOpen, true)
        XCTAssertEqual(picture.hint.stringValue, "Library: search all your music")

        picture.player?.automixLight.action?()
        XCTAssertEqual(shown(), [.playlist, .library, .automix])
        XCTAssertTrue(self.hosts.state.closed.contains(.library))
        XCTAssertEqual(self.running, 0)

        for stage in picture.stages.values {
            XCTAssertTrue(picture.bounds.contains(stage.frame))
            XCTAssertFalse(stage.frame.intersects(picture.hint.frame))
            XCTAssertFalse(picture.keys.contains { $0.frame.intersects(stage.frame) })
        }
        XCTAssertTrue(picture.bounds.contains(picture.keys[3].frame))
    }

    func testThePictureKeysWorkToo() throws {
        let view = try self.open(step: 2)
        let picture = try XCTUnwrap(view.picture as? HelpWindowsPicture)
        let content = try XCTUnwrap(self.help.window?.contentView)
        let rect = try XCTUnwrap(HelpPart.parts(of: .player).first { $0.name == "EQ, PL and LIB" }?.locate(picture.playerStage.module))
        let point = picture.playerStage.module.convert(CGPoint(x: rect.minX + 10, y: rect.midY), to: content.superview)
        let key = try XCTUnwrap(content.hitTest(point) as? AmpXButton)
        XCTAssertTrue(key.accessibilityPerformPress())
        XCTAssertEqual(picture.stages[.equalizer]?.isHidden, true)
    }

    // MARK: - The chapter

    func testNextLeadsToExplore() throws {
        let view = try self.open(step: 0)
        XCTAssertEqual(view.nextKey.label, "NEXT ▶")
        view.nextKey.action?()
        XCTAssertEqual(view.step, 1)
        view.nextKey.action?()
        XCTAssertEqual(view.step, 2)
        XCTAssertEqual(view.stepKeys.map(\.isActive), [false, false, true])
        XCTAssertEqual(view.stepKeys.map { $0.isAccessibilitySelected() }, [false, false, true])
        XCTAssertEqual(view.nextKey.label, "EXPLORE ▶")
        XCTAssertTrue(view.caps.isHidden)
        view.nextKey.action?()
        XCTAssertEqual(self.help.content.chapter, .explore)
        XCTAssertEqual(self.running, 0)
    }

    func testReduceMotionWaitsForTheUser() throws {
        let view = try self.open(step: 0, reducesMotion: true)
        XCTAssertEqual(self.running, 0)
        let picture = try XCTUnwrap(view.picture as? HelpFolderPicture)
        XCTAssertTrue(picture.pointer.isHidden)
        try self.drag(picture.folder, by: CGPoint(x: 300, y: -20))
        XCTAssertEqual(picture.playlist?.referencePresentation, HelpSamples.tracks)
        view.nextKey.action?()
        XCTAssertEqual(self.running, 0)
        XCTAssertTrue(try XCTUnwrap((view.picture as? HelpPlayPicture)?.playKey).accessibilityPerformPress())
        XCTAssertEqual(view.title.stringValue, "It plays. ▶ turns green, and the display dances to the music.")
    }

    func testNothingRunsOutOfSight() throws {
        let view = try self.open(step: 0)
        XCTAssertEqual(self.running, 1)
        self.help.show(.problems)
        XCTAssertEqual(self.running, 0)
        self.help.show(.start)
        XCTAssertEqual(self.running, 1)
        XCTAssertTrue(self.help.content.chapterView === view)
        self.help.close()
        XCTAssertEqual(self.running, 0)
    }

    func testARealFileIsNotAccepted() {
        func types(_ view: NSView) -> [NSPasteboard.PasteboardType] {
            view.registeredDraggedTypes + view.subviews.flatMap(types)
        }
        for step in 0 ... 2 {
            (self.help.content.chapterView as? HelpStartView)?.show(step: step)
            XCTAssertEqual(types(self.help.content), [])
        }
        self.help.show(.explore)
        for id in HelpPart.windows {
            (self.help.content.chapterView as? HelpExploreView)?.show(id, part: 0)
            XCTAssertEqual(types(self.help.content), [], "\(id)")
        }
    }

    func testTheTextsFit() throws {
        for step in 0 ... 2 {
            let view = try self.open(step: step)
            (view.picture as? HelpFolderPicture)?.folder.drop()
            _ = (view.picture as? HelpPlayPicture)?.playKey?.accessibilityPerformPress()
            XCTAssertLessThanOrEqual(view.text.frame.maxY, HelpContentView.chapterFrame.height - 6)
            XCTAssertLessThan(view.text.frame.maxX, view.nextKey.frame.minX)
            XCTAssertEqual(view.title.frame.height, view.title.height(width: 5000), "one line")
            XCTAssertLessThan(view.stepKeys[step].labelRect.maxX, view.stepKeys[step].bounds.maxX - 8)
        }
    }
}
