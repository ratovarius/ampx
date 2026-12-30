@testable import AmpX
import XCTest

@MainActor
final class AmpXApplicationControllerTests: XCTestCase {
    private struct Harness {
        let application: AmpXApplicationController
        let player: AudioPlayer
        let manager: PlaylistManager
        let hosts: AmpXHostCoordinator
    }

    private func makeController(
        audioPlayer: AudioPlayer? = nil,
        playlistManager: PlaylistManager? = nil,
        entheaEnabled: Bool = false
    ) -> Harness {
        let player = audioPlayer ?? AudioPlayer(installRemoteCommands: false)
        let manager = playlistManager ?? PlaylistManager(
            audioPlayer: MockAudioPlayer(),
            restoreBookmarks: false,
            restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        let hosts = AmpXHostCoordinator(
            state: AmpXModuleState(),
            skin: ClassicModernSkin(),
            layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: player,
            playlistManager: manager,
            entheaEnabled: entheaEnabled
        )
        let application = AmpXApplicationController(
            audioPlayer: player,
            playlistManager: manager,
            hosts: hosts
        )
        return Harness(application: application, player: player, manager: manager, hosts: hosts)
    }

    func testStartBindsPlaybackCoordinationOnce() {
        let harness = self.makeController()
        let (application, player, manager) = (harness.application, harness.player, harness.manager)
        application.start()
        XCTAssertTrue(application.isPlaybackCoordinationBound)
        XCTAssertNotNil(player.onTrackFinished)
        XCTAssertNotNil(player.onNextTrackRequested)
        XCTAssertNotNil(player.onPreviousTrackRequested)

        manager.tracks = [
            Track(title: "A", artist: "B", url: URL(fileURLWithPath: "/tmp/a.mp3")),
            Track(title: "C", artist: "D", url: URL(fileURLWithPath: "/tmp/c.mp3")),
        ]
        manager.currentIndex = 0
        player.onNextTrackRequested?()
        XCTAssertEqual(manager.currentIndex, 1)

        application.start()
        XCTAssertTrue(application.isPlaybackCoordinationBound)
    }

    func testStartSkipsStartupSoundUnderTest() {
        let mock = MockAudioPlayer()
        let manager = PlaylistManager(
            audioPlayer: mock,
            restoreBookmarks: false,
            restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        let player = AudioPlayer(installRemoteCommands: false)
        let hosts = AmpXHostCoordinator(
            state: AmpXModuleState(),
            skin: ClassicModernSkin(),
            layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: player,
            playlistManager: manager
        )
        let application = AmpXApplicationController(
            audioPlayer: player,
            playlistManager: manager,
            hosts: hosts,
            playsStartupSound: false
        )
        application.start()
        XCTAssertTrue(mock.loadTrackCalls.isEmpty)
    }

    func testClosingModuleWindowsDoesNotStopPlayback() {
        let mock = MockAudioPlayer()
        let manager = PlaylistManager(
            audioPlayer: mock,
            restoreBookmarks: false,
            restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        let player = AudioPlayer(installRemoteCommands: false)
        let hosts = AmpXHostCoordinator(
            state: AmpXModuleState(),
            skin: ClassicModernSkin(),
            layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: player,
            playlistManager: manager
        )
        let application = AmpXApplicationController(
            audioPlayer: player,
            playlistManager: manager,
            hosts: hosts,
            playsStartupSound: false
        )
        application.start()
        mock.playCallCount = 1

        hosts.closeModule(.playlist)
        hosts.closeModule(.equalizer)
        XCTAssertEqual(mock.stopCallCount, 0)
        XCTAssertEqual(hosts.window(for: .playlist)?.isVisible, false)
        hosts.hideAllWindowsForTesting()
    }

    func testTerminateHandlesTheaterShutdown() {
        let harness = self.makeController(entheaEnabled: true)
        let (application, hosts) = (harness.application, harness.hosts)
        application.start()
        hosts.reopenModule(.enthea)
        hosts.toggleTheater()
        XCTAssertTrue(hosts.isInTheater)
        application.terminate()
        XCTAssertFalse(hosts.isInTheater)
    }

    func testFilesFromTheFinderReachThePlaylist() {
        XCTAssertTrue(AmpXAppDelegate.instancesRespond(to: #selector(NSApplicationDelegate.application(_:open:))))
        XCTAssertTrue(AmpXAppDelegate.instancesRespond(to: #selector(NSApplicationDelegate.applicationDockMenu(_:))))
    }

    func testOpenWithCoversEveryPlayableFormat() throws {
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let extensions = types.flatMap { $0["CFBundleTypeExtensions"] as? [String] ?? [] }
        XCTAssertEqual(Set(extensions), M3UParser.supportedExtensions)
    }

    func testStartOpensLaunchFiles() async throws {
        let harness = try self.makeController(playlistManager: PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            bookmarkStore: self.isolatedBookmarkStore(), alertPresenter: SilentPlaylistAlertPresenter()
        ))
        let file = try LibraryTestSupport.temporaryDirectory(self).appendingPathComponent("launch.mp3")
        FileManager.default.createFile(atPath: file.path, contents: Data([0x00]))
        harness.application.start(opening: [file])
        for _ in 0 ..< 300 where harness.manager.tracks.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(harness.manager.tracks.map(\.url), [file])
        XCTAssertEqual(harness.manager.currentIndex, 0)
        harness.hosts.hideAllWindowsForTesting()
    }
}
