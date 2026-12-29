@testable import AmpX
import AppKit
import XCTest

/// Tooltips on the keys, and the on/off state that toggles report to assistive tools.
@MainActor
final class AmpXToolTipTests: XCTestCase {
    private var playlist: PlaylistManager!
    private var audio: AudioPlayer!

    override func setUp() async throws {
        try await super.setUp()
        self.audio = AudioPlayer(installRemoteCommands: false, startEngine: false)
        self.playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
    }

    override func tearDown() async throws {
        self.playlist = nil
        self.audio = nil
        try await super.tearDown()
    }

    func testEveryKeyOfTheMainWindowsHasATooltip() throws {
        let coordinator = AmpXHostCoordinator(
            state: AmpXModuleState(), skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore()
        )
        coordinator.showAll()
        self.addTeardownBlock { @MainActor in coordinator.hideAllWindowsForTesting() }
        for id in [AmpXModuleID.player, .equalizer, .playlist] {
            let module = try XCTUnwrap(coordinator.moduleView(for: id))
            let roots = [module.content] + [module.compactContent].compactMap { $0 as NSView? }
            let keys = roots.flatMap(Self.buttons)
            XCTAssertFalse(keys.isEmpty)
            for key in keys {
                XCTAssertFalse(key.toolTip?.isEmpty ?? true, "\(id) \(key.accessibilityLabel() ?? "unnamed")")
            }
        }
    }

    func testTransportTooltipsNameTheirShortcuts() {
        let tips = Self.buttons(in: self.makePlayer()).compactMap(\.toolTip)
        for tip in [
            "Previous (Z)", "Play (X)", "Pause (C)", "Stop (V)", "Next (B)", "Add files (L)", "Shuffle (S)", "Repeat (R)",
        ] {
            XCTAssertTrue(tips.contains(tip), "\(tip) in \(tips)")
        }
    }

    func testLibraryKeysExplainWhatTheirLabelsDoNot() {
        let library = LibraryModuleContent(skin: ClassicModernSkin(), controller: nil, playlist: self.playlist, audioPlayer: nil)
        for key in [
            library.toolbar.clearBpmButton, library.toolbar.clearButton,
            library.sidebar.playingButton, library.sidebar.selectedButton, library.sidebar.queueButton,
            library.footer.missingButton, library.footer.rekordboxButton, library.footer.rootsButton, library.footer.enqueueButton,
        ] {
            XCTAssertFalse(key.toolTip?.isEmpty ?? true, key.label ?? "unnamed")
        }
    }

    func testVolumeAndBalanceHaveTooltips() {
        let tips = self.makePlayer().subviews.compactMap { ($0 as? AmpXSlider)?.toolTip }
        XCTAssertEqual(Set(tips), ["Volume", "Balance"])
    }

    func testHeaderKeysHaveTooltips() throws {
        let header = AmpXModuleHeaderView(moduleID: .player, skin: ClassicModernSkin())
        header.frame = CGRect(x: 0, y: 0, width: AmpXMetrics.compositionWidth, height: AmpXMetrics.headerHeight)
        let owner = try XCTUnwrap(header as NSView as? NSViewToolTipOwner)
        let tips = header.headerButtonLayout().map { item in
            owner.view(header, stringForToolTip: 0, point: CGPoint(x: item.frame.midX, y: item.frame.midY), userData: nil)
        }
        XCTAssertEqual(tips, ["Minimize", "Collapse", "Close"])
        XCTAssertEqual(owner.view(header, stringForToolTip: 0, point: CGPoint(x: 100, y: 14), userData: nil), "")
    }

    func testCollapsedLibraryOffersToExpand() throws {
        let module = AmpXModuleView(
            moduleID: .library,
            content: LibraryModuleContent(skin: ClassicModernSkin(), controller: nil, playlist: self.playlist, audioPlayer: nil),
            skin: ClassicModernSkin()
        )
        func key() throws -> String? {
            try XCTUnwrap(module.header.accessibilityChildren()?.first as? NSAccessibilityElement).accessibilityLabel()
        }
        XCTAssertEqual(try key(), "Collapse")
        module.setContentCollapsed(true)
        XCTAssertEqual(try key(), "Expand")
        module.setContentCollapsed(false)
        XCTAssertEqual(try key(), "Collapse")
    }

    func testTogglesReportTheirState() throws {
        let player = self.makePlayer()
        for (name, toggle) in [
            ("Shuffle", { self.playlist.shuffleEnabled.toggle() }), ("Repeat", { self.playlist.repeatEnabled.toggle() }),
        ] {
            let key = try XCTUnwrap(Self.buttons(in: player).first { $0.accessibilityTitle == name })
            XCTAssertEqual(key.accessibilityRole(), .checkBox, name)
            XCTAssertEqual(key.accessibilityValue() as? Bool, false, name)
            toggle()
            self.waitForMainQueue(until: { key.isActive }, timeout: 2)
            XCTAssertEqual(key.accessibilityValue() as? Bool, true, name)
        }
        let play = try XCTUnwrap(Self.buttons(in: player).first { $0.accessibilityTitle == "Play" })
        XCTAssertEqual(play.accessibilityRole(), .button)
    }

    private func makePlayer() -> PlayerModuleContent {
        PlayerModuleContent(skin: ClassicModernSkin(), audioPlayer: self.audio, playlistManager: self.playlist, onToggleModule: { _ in })
    }

    private static func buttons(in view: NSView) -> [AmpXButton] {
        view.subviews.flatMap { ($0 as? AmpXButton).map { [$0] } ?? self.buttons(in: $0) }
    }
}
