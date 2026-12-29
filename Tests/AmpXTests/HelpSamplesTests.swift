@testable import AmpX
import AppKit
import XCTest

/// Help plan Task 2: the app's own windows as harmless pictures.
@MainActor
final class HelpSamplesTests: XCTestCase {
    private var player: AudioPlayer!
    private var playlist: HelpSpyPlaylist!
    private var samples: HelpSamples!
    private var window: NSWindow!
    private let ids: [AmpXModuleID] = [.player, .equalizer, .playlist, .library, .automix]

    override func setUp() async throws {
        self.player = AudioPlayer(installRemoteCommands: false)
        self.playlist = HelpSpyPlaylist(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.playlist.addTracks(["One", "Two", "Three"].map { Track(title: $0, artist: "Real") })
        self.samples = HelpSamples(skin: ClassicModernSkin(), audioPlayer: self.player, playlistManager: self.playlist)
        self.window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    }

    override func tearDown() async throws {
        self.window = nil
        self.samples = nil
        self.playlist = nil
        self.player = nil
    }

    private func stage(_ id: AmpXModuleID, scale: CGFloat = 1, clickable: (AmpXModuleView) -> [NSView] = { _ in [] }) -> HelpStageView {
        let module = self.samples.module(id)
        let stage = HelpStageView(module: module, scale: scale, clickable: clickable(module))
        self.window.contentView?.addSubview(stage)
        return stage
    }

    private func button(_ label: String, in view: NSView) -> AmpXButton? {
        for child in view.subviews {
            if let button = child as? AmpXButton, button.accessibilityLabel() == label {
                return button
            }
            if let found = self.button(label, in: child) {
                return found
            }
        }
        return nil
    }

    func testSizes() {
        let sizes = self.ids.map { self.samples.module($0).frame.size }
        XCTAssertEqual(sizes, [
            CGSize(width: 490, height: 224), CGSize(width: 490, height: 224), CGSize(width: 490, height: 305),
            CGSize(width: 980, height: 458), CGSize(width: 490, height: 255),
        ])
        XCTAssertEqual(self.stage(.player, scale: 1.5).frame.size, CGSize(width: 735, height: 336))
    }

    func testThePlayersPictureHasAWaveformOfItsOwn() throws {
        let waveform = try XCTUnwrap(HelpSamples.playing.waveform)
        XCTAssertEqual(waveform.marks.drops.count, 2)
        XCTAssertEqual(waveform.marks.vocals.count, 1)
        XCTAssertEqual(waveform.palette, .greens)
        XCTAssertEqual(try XCTUnwrap(waveform.peaks).duration, waveform.duration)
        XCTAssertNil(HelpSamples.idle.waveform)
        let player = try XCTUnwrap(self.samples.module(.player).content as? PlayerModuleContent)
        XCTAssertEqual(player.positionBar.waveform, waveform)
    }

    /// The text of "The two tracks" explains both.
    func testTheAutomixPictureHasADropAndVocals() {
        for deck in [HelpSamples.nightDrive, HelpSamples.skyline] {
            XCTAssertEqual(deck.marks.drops.count, 1, deck.title)
            XCTAssertEqual(deck.marks.vocals.count, 1, deck.title)
        }
    }

    func testSamplesNeverTouchTheRealThings() async throws {
        let tracks = self.playlist.tracks.map(\.id)
        let before = (
            self.playlist.currentIndex,
            self.playlist.shuffleEnabled,
            self.playlist.repeatEnabled,
            self.player.volume,
            self.player.balance
        )
        let defaults = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") as NSDictionary?
        for id in self.ids {
            _ = self.stage(id)
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(self.playlist.tracks.map(\.id), tracks)
        let after = (
            self.playlist.currentIndex,
            self.playlist.shuffleEnabled,
            self.playlist.repeatEnabled,
            self.player.volume,
            self.player.balance
        )
        XCTAssertTrue(before == after)
        XCTAssertNil(self.player.testing_lastTransportAction)
        XCTAssertEqual(UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") as NSDictionary?, defaults)
    }

    func testTheRealPlaylistKeepsTheKeyboard() {
        let real = PlaylistModuleContent(skin: ClassicModernSkin(), manager: self.playlist, audioPlayer: self.player)
        real.setEffectivelyVisible(true)
        defer { real.setEffectivelyVisible(false) }
        real.selectAll(nil)
        autoreleasepool {
            let stage = self.stage(.playlist)
            stage.removeFromSuperview()
        }
        XCTAssertTrue(AmpXPlaylistKeyboard.isActive)
        AmpXPlaylistKeyboard.removeSelectedTracks()
        XCTAssertTrue(self.playlist.tracks.isEmpty, "the real selection was removed")
    }

    func testClicksDontReachThePicture() throws {
        for (id, label) in [(AmpXModuleID.player, "Play"), (.playlist, "ADD"), (.library, "FOLDERS"), (.automix, "Automix on")] {
            let stage = self.stage(id, scale: 0.8)
            let key = try XCTUnwrap(self.button(label, in: stage), label)
            XCTAssertNil(
                try stage.hitTest(XCTUnwrap(stage.superview?.convert(CGPoint(x: key.bounds.midX, y: key.bounds.midY), from: key))),
                label
            )
        }
        let stage = self.stage(.automix, scale: 1.55) { [($0.content as? AutomixModuleContent)?.bassSwapKey].compactMap(\.self) }
        let key = try XCTUnwrap(self.button("Bass Swap", in: stage))
        XCTAssertTrue(
            try stage
                .hitTest(XCTUnwrap(stage.superview?.convert(CGPoint(x: key.bounds.midX, y: key.bounds.midY), from: key))) === key
        )
        XCTAssertEqual(stage.accessibilityChildren()?.count, 1)
    }

    /// The real controls would animate on their own while the user's music plays.
    func testPicturesStandStill() {
        self.player.isPlaying = true
        for id in self.ids {
            let stage = self.stage(id)
            var views = stage.subviews
            while let view = views.popLast() {
                views += view.subviews
                if let moving = view as? AmpXContinuousView {
                    XCTAssertNil(moving.displayLinkFactory(moving, self, #selector(NSObject.isProxy)))
                }
            }
        }
    }

    func testEmptySamplePlaylistShowsHowToAddMusic() throws {
        let content = try XCTUnwrap(self.samples.module(.playlist).content as? PlaylistModuleContent)
        XCTAssertTrue(content.emptyView.isHidden)
        content.referencePresentation = HelpSamples.noTracks
        XCTAssertFalse(content.emptyView.isHidden, "although the real Playlist has tracks")
        waitForMainQueue()
        XCTAssertFalse(content.emptyView.isHidden)
        content.referencePresentation = HelpSamples.tracks
        XCTAssertTrue(content.emptyView.isHidden)
    }

    func testLibrarySampleFillsIn() async throws {
        let stage = self.stage(.library)
        let module = try XCTUnwrap(stage.subviews.first as? AmpXModuleView)
        let content = try XCTUnwrap(module.content as? LibraryModuleContent)
        for _ in 0 ..< 200 where content.sidebar.lines.count < 8 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(content.table.rows.count, 14)
        XCTAssertEqual(content.table.rows.first { $0.id == content.table.selection.focused }?.title, "Night Drive")
        XCTAssertTrue(content.sidebar.lines.contains { $0.contains("Skyline") }, "\(content.sidebar.lines)")
        XCTAssertFalse(content.isShowingEmptyState)
    }

    func testAutomixSampleShowsAMix() async throws {
        let stage = self.stage(.automix)
        let content = try XCTUnwrap((stage.subviews.first as? AmpXModuleView)?.content as? AutomixModuleContent)
        XCTAssertEqual(content.statusView.readout?.line, "MIXING · BAR 6 OF 16")
        XCTAssertTrue(content.onKey.isActive && content.blendKeys[1].isActive && content.bassSwapKey.isActive)
        let url = try XCTUnwrap(HelpSamples.skyline.url)
        for _ in 0 ..< 300 where content.waveformView.waveforms.peaks(for: url) == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(content.waveformView.waveforms.peaks(for: url))
    }
}
