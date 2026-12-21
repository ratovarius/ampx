import AppKit
import Combine
import Foundation

@MainActor
final class AmpXApplicationController: NSObject, NSMenuItemValidation {
    let audioPlayer: AudioPlayer
    let playlistManager: PlaylistManager
    let hosts: AmpXHostCoordinator
    let libraryController: LibraryController?
    /// Automix settings (Playback ▸ Automix and Automix Options) and the persisted pick filter.
    let automixSettings: AutomixSettingsStore
    /// Plays the Playlist as a continuous set while Automix is on; created with the playback bindings.
    private(set) var automix: AutomixCoordinator?
    /// Plays only the Playlist's transitions while on (Playback ▸ Rehearse Transitions).
    private(set) var rehearsal: RehearsalCoordinator?
    private var rehearsalCaptionCancellable: AnyCancellable?
    /// Launch-time `startIfConfigured()`; opens the engine only when the library has roots.
    private(set) var libraryStartTask: Task<Void, Never>?

    private let playsStartupSound: Bool
    private var playbackCoordinationBound = false
    /// The open DECKS window; released when it closes, so each opening starts a fresh console.
    private var decksWindow: DecksWindowController?

    init(
        audioPlayer: AudioPlayer,
        playlistManager: PlaylistManager,
        hosts: AmpXHostCoordinator,
        libraryController: LibraryController? = nil,
        automixSettings: AutomixSettingsStore? = nil,
        playsStartupSound: Bool? = nil
    ) {
        self.audioPlayer = audioPlayer
        self.playlistManager = playlistManager
        self.hosts = hosts
        self.libraryController = libraryController
        // Tests get a throwaway suite, so they never read or write the app's Automix settings.
        self.automixSettings = automixSettings ?? AutomixSettingsStore(defaults: UserDefaults(suiteName: "AmpX.automix.\(UUID().uuidString)")!)
        self.playsStartupSound = playsStartupSound ?? !Self.isRunningUnderTest
        super.init()
    }

    func start() {
        self.bindPlaybackCoordinationIfNeeded()
        self.loadStartupSoundIfNeeded()
        self.wirePlayerMenuButton()
        self.hosts.showAll()
        #if DEBUG
            // `./scripts/shoot.sh -- -AmpXOpenDecksAtLaunch YES` screenshots the DECKS window.
            if UserDefaults.standard.bool(forKey: "AmpXOpenDecksAtLaunch") {
                self.showDecks(nil)
            }
        #endif
        if let libraryController = self.libraryController {
            self.libraryStartTask = Task(priority: .utility) {
                await libraryController.startIfConfigured()
            }
        }
    }

    func terminate() {
        self.decksWindow?.close()
        self.hosts.flushLayoutPersistence()
        self.hosts.theaterController.handleApplicationTermination()
    }

    /// Runs before `terminate()`, from `applicationShouldTerminate`: AppKit exits right after
    /// `applicationWillTerminate`, so the library's tokens and saves must be settled first. Returns after
    /// `timeout` even if the engine is still stopping, so a stuck scan never blocks Quit.
    func shutDownLibrary(timeout: Duration = .seconds(3)) async {
        guard let libraryController = self.libraryController else { return }
        let gate = ShutdownGate()
        await withCheckedContinuation { continuation in
            gate.continuation = continuation
            Task { @MainActor in
                await libraryController.stop()
                gate.open()
            }
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                gate.open()
            }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(self.savePlaylist(_:)), #selector(self.exportPlaylistForRekordbox(_:)):
            return !self.playlistManager.tracks.isEmpty
        case #selector(self.toggleShuffle(_:)):
            menuItem.state = self.playlistManager.shuffleEnabled ? .on : .off
            return true
        case #selector(self.toggleRepeat(_:)):
            menuItem.state = self.playlistManager.repeatEnabled ? .on : .off
            return true
        case #selector(self.toggleAutomix(_:)), #selector(self.chooseAutomixMixPoints(_:)), #selector(self.chooseAutomixTransition(_:)),
             #selector(self.chooseAutomixLastPhraseBlend(_:)), #selector(self.chooseAutomixLongestBlend(_:)),
             #selector(self.toggleAutomixGlideBack(_:)), #selector(self.chooseAutomixGlideSpeed(_:)),
             #selector(self.toggleAutomixContinuation(_:)), #selector(self.chooseAutomixPickFrom(_:)):
            menuItem.state = self.automixMenuState(menuItem) ? .on : .off
            return true
        case #selector(self.toggleRehearseTransitions(_:)):
            menuItem.state = self.rehearsal?.isOn == true ? .on : .off
            return self.rehearsal != nil
        case #selector(self.toggleRehearseMarkedOnly(_:)):
            menuItem.state = self.playlistManager.rehearseMarkedOnly ? .on : .off
            return true
        case #selector(self.toggleEqualizer(_:)):
            menuItem.state = self.hosts.state.closed.contains(.equalizer) ? .off : .on
            return true
        case #selector(self.togglePlaylist(_:)):
            menuItem.state = self.hosts.state.closed.contains(.playlist) ? .off : .on
            return true
        case #selector(self.toggleLibrary(_:)):
            menuItem.state = self.hosts.state.closed.contains(.library) ? .off : .on
            return true
        case #selector(self.toggleVisualizer(_:)):
            menuItem.state = self.hosts.state.closed.contains(.enthea) ? .off : .on
            return self.hosts.isEntheaEnabled
        case #selector(self.toggleCollapseModule(_:)):
            return true
        default:
            return true
        }
    }

    // MARK: - File

    @objc func addFiles(_: Any?) {
        self.playlistManager.showFilePicker()
    }

    @objc func addFolder(_: Any?) {
        self.playlistManager.showFolderPicker()
    }

    /// Opens the Library window, then its Add Folder flow (which opens the engine on first use).
    @objc func addLibraryFolder(_: Any?) {
        if self.hosts.state.closed.contains(.library) {
            self.hosts.reopenModule(.library)
        }
        guard let content = self.hosts.moduleView(for: .library)?.content as? LibraryModuleContent else { return }
        Task { await content.addFolder() }
    }

    @objc func loadPlaylist(_: Any?) {
        self.playlistManager.showLoadM3UPicker()
    }

    @objc func savePlaylist(_: Any?) {
        self.playlistManager.saveM3UPlaylist()
    }

    @objc func exportPlaylistForRekordbox(_: Any?) {
        self.playlistManager.exportForRekordbox()
    }

    // MARK: - Playback

    @objc func togglePlayPause(_: Any?) {
        self.audioPlayer.togglePlayPause()
    }

    @objc func play(_: Any?) {
        self.audioPlayer.playOrRestart()
    }

    @objc func pause(_: Any?) {
        self.audioPlayer.pause()
    }

    @objc func stopPlayback(_: Any?) {
        self.audioPlayer.stop()
    }

    @objc func previousTrack(_: Any?) {
        self.playlistManager.previous()
    }

    @objc func nextTrack(_: Any?) {
        self.playlistManager.next()
    }

    @objc func toggleShuffle(_: Any?) {
        self.playlistManager.shuffleEnabled.toggle()
    }

    @objc func toggleRepeat(_: Any?) {
        self.playlistManager.repeatEnabled.toggle()
    }

    // MARK: - Automix (Playback ▸ Automix, Automix Options)

    // MARK: - Rehearse Transitions

    @objc func toggleRehearseTransitions(_: Any?) {
        guard let rehearsal = self.rehearsal else { return }
        if rehearsal.isOn {
            rehearsal.stop()
        } else {
            rehearsal.start()
        }
    }

    @objc func toggleRehearseMarkedOnly(_: Any?) {
        self.playlistManager.rehearseMarkedOnly.toggle()
    }

    @objc func toggleAutomix(_: Any?) {
        self.automixSettings.settings.enabled.toggle()
    }

    @objc func chooseAutomixMixPoints(_ sender: Any?) {
        guard let value = Self.chosen(sender, as: String.self).flatMap(MixPointMethod.init(rawValue:)) else { return }
        self.automixSettings.settings.mixPoints = value
    }

    @objc func chooseAutomixTransition(_ sender: Any?) {
        guard let value = Self.chosen(sender, as: String.self).flatMap(TransitionStyle.init(rawValue:)) else { return }
        self.automixSettings.settings.transition = value
    }

    @objc func chooseAutomixLastPhraseBlend(_ sender: Any?) {
        guard let value = Self.chosen(sender, as: Int.self) else { return }
        self.automixSettings.settings.lastPhraseBlendBars = value
    }

    @objc func chooseAutomixLongestBlend(_ sender: Any?) {
        guard let value = Self.chosen(sender, as: Int.self) else { return }
        self.automixSettings.settings.longestBlendBars = value
    }

    @objc func toggleAutomixGlideBack(_: Any?) {
        self.automixSettings.settings.glideBack.toggle()
    }

    @objc func chooseAutomixGlideSpeed(_ sender: Any?) {
        guard let value = Self.chosen(sender, as: Double.self) else { return }
        self.automixSettings.settings.glideSpeed = value
    }

    @objc func toggleAutomixContinuation(_: Any?) {
        self.automixSettings.settings.continueWithMixesWell.toggle()
    }

    @objc func chooseAutomixPickFrom(_ sender: Any?) {
        guard let value = Self.chosen(sender, as: String.self).flatMap(PickPool.init(rawValue:)) else { return }
        self.automixSettings.settings.pickFrom = value
    }

    private static func chosen<T>(_ sender: Any?, as _: T.Type) -> T? {
        (sender as? NSMenuItem)?.representedObject as? T
    }

    /// Whether an Automix menu item is checked for the current settings.
    private func automixMenuState(_ item: NSMenuItem) -> Bool {
        let settings = self.automixSettings.settings
        let value = item.representedObject
        switch item.action {
        case #selector(self.toggleAutomix(_:)): return settings.enabled
        case #selector(self.chooseAutomixMixPoints(_:)): return value as? String == settings.mixPoints.rawValue
        case #selector(self.chooseAutomixTransition(_:)): return value as? String == settings.transition.rawValue
        case #selector(self.chooseAutomixLastPhraseBlend(_:)): return value as? Int == settings.lastPhraseBlendBars
        case #selector(self.chooseAutomixLongestBlend(_:)): return value as? Int == settings.longestBlendBars
        case #selector(self.toggleAutomixGlideBack(_:)): return settings.glideBack
        case #selector(self.chooseAutomixGlideSpeed(_:)): return value as? Double == settings.glideSpeed
        case #selector(self.toggleAutomixContinuation(_:)): return settings.continueWithMixesWell
        case #selector(self.chooseAutomixPickFrom(_:)): return value as? String == settings.pickFrom.rawValue
        default: return false
        }
    }

    // MARK: - View

    @objc func toggleEqualizer(_: Any?) {
        self.toggleModule(.equalizer)
    }

    @objc func togglePlaylist(_: Any?) {
        self.toggleModule(.playlist)
    }

    @objc func toggleVisualizer(_: Any?) {
        self.toggleModule(.enthea)
    }

    // MARK: - Window

    @objc func toggleLibrary(_: Any?) {
        self.toggleModule(.library)
    }

    /// Window ▸ Decks: opens the Practice Decks, or brings them forward.
    @objc func showDecks(_: Any?) {
        if let decksWindow = self.decksWindow {
            decksWindow.showWindow(nil)
            return
        }
        let source: DecksTrackSource = self.libraryController?.engine.map { LibraryDecksTrackSource(engine: $0) } ?? TagDecksTrackSource()
        let controller = DecksController(playlist: self.playlistManager, source: source, engine: DecksAudioEngine())
        let outputs = DecksOutputSession(hardware: DecksOutputDevices()) { [engine = controller.engine] device, routing in
            if routing == .twoDevices {
                try await engine.prepareTwoDevices()
            }
            try engine.setOutput(device: device, routing: routing)
        }
        let decksWindow = DecksWindowController(controller: controller, mainPlayer: self.audioPlayer, outputs: outputs)
        decksWindow.onClose = { [weak self] in
            self?.decksWindow = nil
        }
        self.decksWindow = decksWindow
        decksWindow.showWindow(nil)
    }

    @objc func showAmpX(_: Any?) {
        self.hosts.showAll()
    }

    @objc func toggleCollapseModule(_: Any?) {
        self.hosts.performModuleCommand(.toggleCollapse)
    }

    /// ⌘W closes the key module window; on the Player that quits, as in Winamp.
    @objc func closeModuleWindow(_: Any?) {
        self.hosts.closeKeyModule()
    }

    @objc func popUpPlayerMenu(from sender: Any?) {
        guard let button = sender as? NSView else { return }
        let menu = AmpXMenuBuilder.makePlayerMenu(application: self)
        let point = NSPoint(x: 0, y: button.bounds.height)
        menu.popUp(positioning: nil, at: point, in: button)
    }

    private func bindPlaybackCoordinationIfNeeded() {
        guard !self.playbackCoordinationBound else { return }
        self.playbackCoordinationBound = true

        self.audioPlayer.onTrackFinished = { [weak playlistManager] in
            playlistManager?.advanceAfterTrackFinished()
        }
        self.audioPlayer.onNextTrackRequested = { [weak playlistManager] in
            playlistManager?.next()
        }
        self.audioPlayer.onPreviousTrackRequested = { [weak playlistManager] in
            playlistManager?.previous()
        }
        let libraryController = self.libraryController
        self.automix = AutomixCoordinator(
            settings: self.automixSettings,
            playlist: self.playlistManager,
            deck: self.audioPlayer,
            library: { libraryController?.engine.map { LibraryEngineAutomixLibrary(engine: $0) } },
            clock: Self.isRunningUnderTest ? .manual : .live
        )
        if let automix = self.automix {
            let rehearsal = RehearsalCoordinator(
                settings: self.automixSettings,
                playlist: self.playlistManager,
                deck: self.audioPlayer,
                blendSwitched: automix.blendSwitched.eraseToAnyPublisher(),
                library: { libraryController?.engine.map { LibraryEngineAutomixLibrary(engine: $0) } },
                clock: Self.isRunningUnderTest ? .manual : .live
            )
            self.rehearsal = rehearsal
            self.rehearsalCaptionCancellable = rehearsal.$caption.sink { [weak self] caption in
                (self?.hosts.moduleView(for: .player)?.content as? PlayerModuleContent)?.rehearsalCaption = caption
            }
        }
        if let automix = self.automix {
            self.hosts.automixLink = LibraryAutomixLink(
                settings: self.automixSettings,
                effectiveTempo: { [weak automix] in automix?.effectiveTempo },
                tempoChanges: automix.$effectiveTempo.eraseToAnyPublisher()
            )
        }
    }

    private func loadStartupSoundIfNeeded() {
        guard self.playsStartupSound, self.playlistManager.shouldPlayStartupSoundOnLaunch, let startupURL = Bundle.main.url(
            forResource: "startup",
            withExtension: "mp3"
        ) else {
            return
        }

        Task { @MainActor in
            let startupTrack = await Track.load(from: startupURL)
            try? await Task.sleep(nanoseconds: 200_000_000)
            self.audioPlayer.loadTrack(startupTrack) { success in
                if success {
                    self.audioPlayer.play()
                }
            }
        }
    }

    private func wirePlayerMenuButton() {
        guard let playerContent = hosts.moduleView(for: .player)?.content as? PlayerModuleContent else {
            return
        }
        playerContent.menuAction = { [weak self] button in
            self?.popUpPlayerMenu(from: button)
        }
    }

    private func toggleModule(_ id: AmpXModuleID) {
        if self.hosts.state.closed.contains(id) {
            self.hosts.reopenModule(id)
        } else {
            self.hosts.closeModule(id)
        }
    }

    private static var isRunningUnderTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }
}

/// Resumes `shutDownLibrary` once, whichever of the engine stop and the timeout comes first.
@MainActor
private final class ShutdownGate {
    var continuation: CheckedContinuation<Void, Never>?

    func open() {
        self.continuation?.resume()
        self.continuation = nil
    }
}

#if DEBUG
extension AmpXApplicationController {
    var isPlaybackCoordinationBound: Bool {
        self.playbackCoordinationBound
    }
}
#endif
