@testable import AmpX
import AppKit
import Combine
import XCTest

/// Automix window spec § Keys.
@MainActor
final class AutomixModuleContentTests: XCTestCase {
    private var settings: AutomixSettingsStore!
    private var content: AutomixModuleContent!
    private var deck: MockAutomixDeck!
    private var playlist: PlaylistManager!
    private var coordinator: AutomixCoordinator!

    override func setUp() async throws {
        try await super.setUp()
        self.settings = AutomixSettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        self.deck = MockAutomixDeck()
        self.playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.coordinator = AutomixCoordinator(
            settings: self.settings, playlist: self.playlist, deck: self.deck, library: { nil }, clock: .manual
        )
        self.content = AutomixModuleContent(skin: ClassicModernSkin(), audioPlayer: AudioPlayer())
        self.content.coordinator = self.coordinator
    }

    private var keys: [AmpXButton] {
        [self.content.onKey] + self.content.blendKeys
            + [self.content.bassSwapKey, self.content.crossfadeKey, self.content.autoAddKey, self.content.mixNowKey]
    }

    func testKeysChangeTheSettings() {
        self.content.onKey.performKeyboardPress()
        XCTAssertTrue(self.settings.settings.enabled)
        for (key, bars) in zip(self.content.blendKeys, [8, 16, 32]) {
            key.performKeyboardPress()
            XCTAssertEqual(self.settings.settings.blendBars, bars)
        }
        self.content.crossfadeKey.performKeyboardPress()
        XCTAssertEqual(self.settings.settings.transition, .crossfade)
        self.content.bassSwapKey.performKeyboardPress()
        XCTAssertEqual(self.settings.settings.transition, .bassSwap)
        self.content.autoAddKey.performKeyboardPress()
        XCTAssertFalse(self.settings.settings.continueWithMixesWell)
    }

    func testSettingsLightTheKeys() {
        XCTAssertEqual(self.keys.map(\.isActive), [false, false, true, false, true, false, true, false])
        self.settings.settings = AutomixSettings(enabled: true, blendBars: 32, transition: .crossfade, continueWithMixesWell: false)
        XCTAssertEqual(self.keys.map(\.isActive), [true, false, false, true, false, true, false, false])
    }

    func testMixNowFollowsTheCoordinator() async {
        XCTAssertFalse(self.content.mixNowKey.isEnabled, "nothing playing")
        let tracks = ["A", "B"].map { Track(title: $0, artist: "Artist", duration: 375, url: URL(fileURLWithPath: "/Music/\($0).mp3")) }
        self.playlist.addTracks(tracks)
        self.playlist.currentIndex = 0
        self.deck.currentTrack = tracks[0]
        self.settings.settings.enabled = true
        await self.coordinator.tick()
        XCTAssertTrue(self.content.mixNowKey.isEnabled)

        self.content.mixNowKey.performKeyboardPress()
        for _ in 0 ..< 100 where self.deck.prepared.isEmpty {
            await Task.yield()
        }
        XCTAssertEqual(self.deck.prepared.map(\.track.id), [tracks[1].id])
        XCTAssertFalse(self.content.mixNowKey.isEnabled)
    }

    // MARK: - Setup steps

    func testSetupShowsOnlyWithoutAnExportWhileIdle() async {
        let export = CurrentValueSubject<Bool?, Never>(nil)
        self.content.follow(rekordboxData: export.eraseToAnyPublisher())
        func assertSetup(_ shown: Bool, _ message: String) {
            XCTAssertEqual(self.content.setupView.isHidden, !shown, message)
            XCTAssertEqual(self.content.waveformView.isHidden, shown, message)
        }
        XCTAssertEqual(self.coordinator.status.phase, .stopped)
        assertSetup(false, "not known yet")
        export.send(true)
        assertSetup(false, "there is an export")
        export.send(false)
        assertSetup(true, "nothing playing")

        let tracks = ["A", "B"].map { Track(title: $0, artist: "Artist", duration: 375, url: URL(fileURLWithPath: "/Music/\($0).mp3")) }
        self.playlist.addTracks(tracks)
        self.playlist.currentIndex = 0
        self.deck.currentTrack = tracks[0]
        await self.coordinator.tick()
        XCTAssertEqual(self.coordinator.status.phase, .off)
        assertSetup(true, "Automix is off")

        self.settings.settings.enabled = true
        await self.coordinator.tick()
        XCTAssertEqual(self.coordinator.status.phase, .planned)
        assertSetup(false, "a mix is planned")
        export.send(true)
        self.settings.settings.enabled = false
        await self.coordinator.tick()
        assertSetup(false, "there is an export")
    }

    func testSetupKeyAddsALibraryFolder() {
        var presses = 0
        self.content.onAddLibraryFolder = { presses += 1 }
        let setup = self.content.setupView
        setup.addFolderKey.action?()
        XCTAssertEqual(presses, 1)
        XCTAssertEqual(setup.addFolderKey.accessibilityTitle, "Add Folder to Library")
        XCTAssertFalse(setup.addFolderKey.toolTip?.isEmpty ?? true)
        XCTAssertTrue(setup.accessibilityLabel()?.contains("Export Collection in xml format") ?? false)
        XCTAssertEqual(setup.frame, self.content.waveformView.frame)
        XCTAssertTrue(setup.bounds.contains(setup.addFolderKey.frame))
        XCTAssertTrue(setup.addFolderKey.bounds.insetBy(dx: 6, dy: 0).contains(setup.addFolderKey.labelRect))
    }

    func testEveryKeyIsNamedAndFitsTheWindow() {
        self.content.frame = CGRect(x: 0, y: 0, width: 490, height: AmpXMetrics.automixHeight - AmpXMetrics.headerHeight)
        self.content.layoutSubtreeIfNeeded()
        for key in self.keys {
            let label = key.label ?? "?"
            XCTAssertFalse(key.accessibilityTitle?.isEmpty ?? true, label)
            XCTAssertFalse(key.toolTip?.isEmpty ?? true, label)
            XCTAssertTrue(self.content.bounds.contains(key.frame), label)
            XCTAssertTrue(key.bounds.insetBy(dx: 3, dy: 0).contains(key.labelRect), "\(label) \(key.labelRect) in \(key.bounds)")
        }
        XCTAssertEqual(self.content.focusableControls().count, 7, "MIX NOW is disabled")
    }
}
