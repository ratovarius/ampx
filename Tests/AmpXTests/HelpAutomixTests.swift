@testable import AmpX
import AppKit
import XCTest

/// Help plan Task 6: a mix to watch, in the real Automix window's words.
@MainActor
final class HelpAutomixTests: XCTestCase {
    private var help: HelpWindowController!
    private var hosts: AmpXHostCoordinator!
    private var player: AudioPlayer!
    private var running = 0

    override func setUp() async throws {
        self.player = AudioPlayer(installRemoteCommands: false, startEngine: false)
        let playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.hosts = AmpXHostCoordinator(
            state: AmpXModuleState(), skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: self.player, playlistManager: playlist, entheaEnabled: false, terminate: {}
        )
        self.help = HelpWindowController(hosts: self.hosts, audioPlayer: self.player, playlistManager: playlist)
        self.running = 0
    }

    override func tearDown() async throws {
        self.help.close()
        self.hosts.hideAllWindowsForTesting()
        self.help = nil
        self.hosts = nil
        self.player = nil
    }

    private func openChapter(reducesMotion: Bool = false) throws -> HelpAutomixView {
        self.help.show(.automix)
        let view = try XCTUnwrap(self.help.content.chapterView as? HelpAutomixView)
        view.end()
        view.reducesMotion = { reducesMotion }
        view.ticker.displayLinkStarter = { [weak self] _ in self?.running += 1 }
        view.ticker.displayLinkStopper = { [weak self] _ in self?.running -= 1 }
        view.begin()
        return view
    }

    private func demo(at position: Double, bars: Int = 16, _ transition: TransitionStyle = .bassSwap) -> HelpAutomixDemo {
        var demo = HelpAutomixDemo()
        demo.bars = bars
        demo.transition = transition
        demo.move(to: (position + 4) / Double(bars + 8))
        return demo
    }

    // MARK: - The mix

    func testTheRealReadoutFollowsTheDemo() {
        var readout = AutomixReadout(clock: self.demo(at: -2).clock)
        XCTAssertEqual(readout.label, "MIX IN")
        XCTAssertEqual(readout.seconds, 4)
        XCTAssertEqual(readout.line, "16 BARS · BASS SWAP")
        XCTAssertEqual(readout.detail, "SAME KEY · NEXT TEMPO −0.8%")
        readout = AutomixReadout(clock: self.demo(at: 5.2).clock)
        XCTAssertEqual(readout.label, "BASS SWAP IN")
        XCTAssertEqual(readout.line, "MIXING · BAR 6 OF 16")
        XCTAssertEqual(readout.detail, "TEMPO MATCHED 128.0 → 127.0")
        XCTAssertEqual(AutomixReadout(clock: self.demo(at: 12).clock).label, "MIX ENDS IN")
        let after = self.demo(at: 17).clock
        XCTAssertEqual(AutomixReadout(clock: after).line, "BACK TO ITS OWN TEMPO")
        XCTAssertEqual(after.status.now?.title, "Nova Park - Skyline")
        XCTAssertEqual(after.status.next?.title, "Ferro - Static Bloom")
    }

    /// Skyline goes on where the mix left it.
    func testNoJumpWhereTheMixEnds() throws {
        let last = self.demo(at: 15.999).clock
        let first = self.demo(at: 16).clock
        XCTAssertEqual(try XCTUnwrap(last.fileTime(.next, mixTime: last.mixTime)), first.fileTime, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(last.tempo(.next)), try XCTUnwrap(first.tempo(.playing)), accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(self.demo(at: 20).clock.tempo(.playing)), 128, accuracy: 0.01)
    }

    func testCaptionsFollowTheMix() {
        let titles = [-2, 3, 8, 12, 17].map { self.demo(at: $0).caption.title }
        XCTAssertEqual(titles, [
            "Night Drive is playing", "The next track slips in without its bass", "The bass changes over", "The first track fades out",
            "The mix is done",
        ])
        XCTAssertEqual(self.demo(at: 3, .crossfade).caption.title, "Both tracks fade together")
        XCTAssertTrue(self.demo(at: 3, bars: 8).caption.text.hasSuffix(" 8 bars: a quick change, about 15 seconds."))
        XCTAssertTrue(self.demo(at: 3, bars: 32).caption.text.hasSuffix(" 32 bars: a long, slow blend, about a minute."))
    }

    func testBlendTakesElevenSecondsAndRepeats() {
        for bars in [8, 16, 32] {
            var demo = self.demo(at: 0, bars: bars)
            demo.advance(by: 11)
            XCTAssertEqual(demo.position, Double(bars), accuracy: 0.001)
            demo.move(to: 1)
            demo.advance(by: 0.1)
            XCTAssertEqual(demo.position, -4)
            XCTAssertEqual(demo.fraction, 0)
        }
    }

    // MARK: - The chapter

    func testTheKeysChangeTheMixHereOnly() throws {
        let view = try self.openChapter()
        let stored = AutomixSettingsStore(defaults: .standard).settings
        let content = view.automix
        XCTAssertTrue(content.blendKeys[2].accessibilityPerformPress())
        XCTAssertTrue(content.crossfadeKey.accessibilityPerformPress())
        XCTAssertEqual(view.demo.bars, 32)
        XCTAssertEqual(view.demo.transition, .crossfade)
        XCTAssertEqual(content.blendKeys.map(\.isActive), [false, false, true])
        XCTAssertTrue(content.crossfadeKey.isActive && !content.bassSwapKey.isActive)
        XCTAssertEqual(content.statusView.readout?.line, "32 BARS · CROSSFADE")
        XCTAssertEqual(AutomixSettingsStore(defaults: .standard).settings, stored)

        let window = try XCTUnwrap(self.help.window?.contentView)
        func hit(_ key: AmpXButton) -> NSView? {
            window.hitTest(key.convert(CGPoint(x: key.bounds.midX, y: key.bounds.midY), to: window.superview))
        }
        XCTAssertTrue(hit(content.bassSwapKey) === content.bassSwapKey)
        for key in [content.onKey, content.autoAddKey, content.mixNowKey] {
            XCTAssertFalse(hit(key) === key)
            XCTAssertFalse(view.focusViews.contains { $0 === key })
        }
    }

    func testItPlaysPausesAndCanBeDragged() throws {
        let view = try self.openChapter()
        XCTAssertEqual(view.playKey.label, "PAUSE")
        view.ticker.tick(at: 100)
        view.ticker.tick(at: 100.05)
        XCTAssertEqual(view.demo.position, -3 + 0.05 * 16 / 11, accuracy: 0.001)
        view.ticker.tick(at: 500)
        XCTAssertLessThan(view.demo.position, -2.7, "a long wait is no jump")

        view.slider.setValue((9 + 4) / 24, sendChange: true)
        XCTAssertEqual(view.playKey.label, "PLAY")
        XCTAssertEqual(view.demo.position, 9, accuracy: 0.001)
        XCTAssertEqual(view.title.stringValue, "The first track fades out")
        XCTAssertEqual(self.running, 0)
        view.playKey.action?()
        XCTAssertEqual(view.playKey.label, "PAUSE")
        XCTAssertEqual(self.running, 1)

        self.help.window?.makeFirstResponder(view.slider)
        let left = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 123
        ))
        XCTAssertTrue(self.help.content.performKeyEquivalent(with: left))
        XCTAssertLessThan(view.demo.position, 8.5)
    }

    func testReduceMotionStandsStill() throws {
        let view = try self.openChapter(reducesMotion: true)
        XCTAssertEqual(self.running, 0)
        XCTAssertEqual(view.demo.position, 16 * 0.3, accuracy: 0.001)
        XCTAssertEqual(view.playKey.label, "NEXT STEP")
        view.playKey.action?()
        XCTAssertEqual(view.demo.position, 16 * 0.55, accuracy: 0.001)
        view.playKey.action?()
        view.playKey.action?()
        XCTAssertEqual(view.title.stringValue, "The mix is done")
        view.playKey.action?()
        XCTAssertEqual(view.demo.position, -2, accuracy: 0.001)
        view.automix.blendKeys[0].action?()
        XCTAssertEqual(view.demo.position, 8 * 0.3, accuracy: 0.001)
        XCTAssertEqual(self.running, 0)
        XCTAssertEqual(view.playKey.label, "NEXT STEP")
    }

    func testNothingRunsOutOfSight() throws {
        let view = try self.openChapter()
        let window = try XCTUnwrap(self.help.window)
        XCTAssertEqual(self.running, 1)
        self.help.show(.problems)
        XCTAssertEqual(self.running, 0)
        self.help.show(.automix)
        XCTAssertEqual(self.running, 1)
        self.help.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: window))
        XCTAssertEqual(self.running, 0)
        self.help.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: window))
        XCTAssertEqual(self.running, 1)
        view.playKey.action?()
        XCTAssertEqual(self.running, 0)
        self.help.show(.problems)
        self.help.show(.automix)
        XCTAssertEqual(self.running, 0, "still paused")
        view.playKey.action?()
        self.help.close()
        XCTAssertEqual(self.running, 0)
    }

    func testTheTextsFit() throws {
        let view = try self.openChapter()
        XCTAssertLessThan(view.playKey.labelRect.width, view.playKey.bounds.width - 8)
        for bars in 0 ..< 3 {
            view.automix.blendKeys[bars].action?()
            for step in 0 ... 20 {
                view.slider.setValue(Double(step) / 20, sendChange: true)
                XCTAssertLessThanOrEqual(view.text.frame.maxY, HelpContentView.chapterFrame.height - 6, view.text.stringValue)
            }
        }
    }
}
