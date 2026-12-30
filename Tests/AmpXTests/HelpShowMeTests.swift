@testable import AmpX
import AppKit
import XCTest

/// Help plan Task 4: outlining a part in the user's own window.
@MainActor
final class HelpShowMeTests: XCTestCase {
    private var player: AudioPlayer!
    private var playlist: HelpSpyPlaylist!
    private var hosts: AmpXHostCoordinator!
    private var help: HelpWindowController!

    override func setUp() async throws {
        self.player = AudioPlayer(installRemoteCommands: false, startEngine: false)
        self.playlist = HelpSpyPlaylist(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.hosts = AmpXHostCoordinator(
            state: AmpXModuleState(), skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: self.player, playlistManager: self.playlist, entheaEnabled: false, terminate: {}
        )
        self.hosts.showAll()
        self.help = HelpWindowController(hosts: self.hosts, audioPlayer: self.player, playlistManager: self.playlist)
        self.help.show()
    }

    override func tearDown() async throws {
        self.help.close()
        self.hosts.hideAllWindowsForTesting()
        self.help = nil
        self.hosts = nil
        self.playlist = nil
        self.player = nil
    }

    private func part(_ name: String, _ id: AmpXModuleID) throws -> HelpPart {
        try XCTUnwrap(HelpPart.parts(of: id).first { $0.name == name })
    }

    private func outlines() -> [HelpOutlineView] {
        AmpXModuleID.allCases.compactMap { self.hosts.moduleView(for: $0) }
            .flatMap { $0.subviews.compactMap { $0 as? HelpOutlineView } }
    }

    func testShowMeOpensAClosedOrCollapsedWindow() throws {
        self.hosts.closeModule(.library)
        try self.help.showMe(.library, self.part("Folders", .library))
        XCTAssertFalse(self.hosts.state.closed.contains(.library))
        XCTAssertEqual(self.hosts.window(for: .library)?.isVisible, true)
        XCTAssertEqual(self.outlines().count, 1)

        self.hosts.setCollapsed(.playlist, true)
        try self.help.showMe(.playlist, self.part("Remove", .playlist))
        XCTAssertFalse(self.hosts.state.collapsed.contains(.playlist))
        XCTAssertEqual(self.outlines().count, 1, "the Library's is gone")
        XCTAssertTrue(self.outlines().first?.superview === self.hosts.moduleView(for: .playlist))
    }

    func testShowMeBringsBackAMinimizedPlayer() throws {
        let window = try XCTUnwrap(self.hosts.window(for: .player))
        let minimized = self.expectation(forNotification: NSWindow.didMiniaturizeNotification, object: window)
        window.miniaturize(nil)
        self.wait(for: [minimized], timeout: 5)
        try self.help.showMe(.playlist, self.part("Remove", .playlist))
        waitForMainQueue(until: { !window.isMiniaturized })
        XCTAssertFalse(window.isMiniaturized)
        XCTAssertEqual(self.hosts.window(for: .playlist)?.isVisible, true)
    }

    func testOutlineFollowsAWiderPlaylist() throws {
        let module = try XCTUnwrap(self.hosts.moduleView(for: .playlist))
        let part = try self.part("List options", .playlist)
        self.help.showMe(.playlist, part)
        let outline = try XCTUnwrap(self.outlines().first)
        let narrow = outline.outline
        module.applyLayout(frame: CGRect(x: 0, y: 0, width: 700, height: 305))
        XCTAssertEqual(outline.frame, module.bounds)
        let real = try XCTUnwrap(part.locate(module))
        XCTAssertEqual(outline.outline, real.insetBy(dx: -3, dy: -3))
        XCTAssertGreaterThan(outline.outline.minX, narrow.minX + 100)
    }

    func testAPartThatIsNotShownOutlinesTheWindow() throws {
        let module = try XCTUnwrap(self.hosts.reveal(.automix))
        let content = try XCTUnwrap(module.content as? AutomixModuleContent)
        content.waveformView.isHidden = true // as while its setup steps show
        try self.help.showMe(.automix, self.part("The two tracks", .automix))
        let outline = try XCTUnwrap(self.outlines().first)
        XCTAssertGreaterThan(outline.outline.width, module.bounds.width - 6)
        XCTAssertGreaterThan(outline.outline.height, module.bounds.height - 6)
    }

    func testOutlineGoesByItselfAndNeverTakesClicks() throws {
        let part = try self.part("Play", .player)
        self.help.showMe(.player, part)
        XCTAssertNil(self.outlines().first?.hitTest(CGPoint(x: 80, y: 180)))
        self.help.outlineDuration = .milliseconds(50)
        self.help.showMe(.player, part)
        XCTAssertEqual(self.outlines().count, 1)
        waitForMainQueue(until: { self.outlines().isEmpty })
        XCTAssertTrue(self.outlines().isEmpty)

        self.help.outlineDuration = .seconds(4)
        self.help.showMe(.player, part)
        self.help.close()
        XCTAssertTrue(self.outlines().isEmpty)
    }

    func testTheKeyInExploreShowsTheChosenPart() throws {
        self.help.show(.explore)
        let explore = try XCTUnwrap(self.help.content.chapterView as? HelpExploreView)
        explore.show(.equalizer, part: 2)
        explore.showMeKey.action?()
        XCTAssertTrue(self.outlines().first?.superview === self.hosts.moduleView(for: .equalizer))
    }

    func testShowMePressesNothing() {
        let before = (self.playlist.shuffleEnabled, self.playlist.repeatEnabled, self.player.volume, self.player.balance)
        for id in HelpPart.windows {
            HelpPart.parts(of: id).forEach { self.help.showMe(id, $0) }
        }
        XCTAssertTrue(before == (self.playlist.shuffleEnabled, self.playlist.repeatEnabled, self.player.volume, self.player.balance))
        XCTAssertNil(self.player.testing_lastTransportAction)
        XCTAssertEqual(self.playlist.pickerCount, 0)
        XCTAssertEqual(self.outlines().count, 1)
    }

    func testReduceMotionStandsStill() {
        let outline = HelpOutlineView(part: HelpPart.parts(of: .player)[0], skin: ClassicModernSkin(), reducesMotion: true)
        XCTAssertNil(outline.layer?.animationKeys())
        let moving = HelpOutlineView(part: HelpPart.parts(of: .player)[0], skin: ClassicModernSkin(), reducesMotion: false)
        XCTAssertEqual(moving.layer?.animationKeys()?.count, 1)
    }
}
