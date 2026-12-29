import AppKit
import Combine
import Foundation

@MainActor
final class AmpXApplicationController: NSObject, NSMenuItemValidation {
    let audioPlayer: AudioPlayer
    let playlistManager: PlaylistManager
    let hosts: AmpXHostCoordinator
    let libraryController: LibraryController?
    /// Automix settings (the Automix menu).
    let automixSettings: AutomixSettingsStore
    /// Plays the Playlist as a continuous set while Automix is on; created with the playback bindings.
    private(set) var automix: AutomixCoordinator?
    /// Playback ▸ Lights; created with the playback bindings.
    var lights: LightsController?
    /// Playback ▸ Follow rekordbox; created with the playback bindings, but not under test.
    var rekordbox: RekordboxFollower?
    /// Plays only the Playlist's transitions while on (Automix ▸ Rehearse Transitions).
    var rehearsal: RehearsalCoordinator?
    private var rehearsalCaptionCancellable: AnyCancellable?
    private var levelObservations: Set<AnyCancellable> = []
    private var mixDataTask: Task<Void, Never>?
    private var playingMarks: PlayingTrackMarks?
    /// Launch-time `startIfConfigured()`; opens the engine only when the library has roots.
    private(set) var libraryStartTask: Task<Void, Never>?

    private let lightsDefaults: UserDefaults
    private let playsStartupSound: Bool
    private var playbackCoordinationBound = false
    /// The open Help window; released when it closes.
    var helpWindow: HelpWindowController?

    init(
        audioPlayer: AudioPlayer,
        playlistManager: PlaylistManager,
        hosts: AmpXHostCoordinator,
        libraryController: LibraryController? = nil,
        automixSettings: AutomixSettingsStore? = nil,
        lightsDefaults: UserDefaults? = nil,
        playsStartupSound: Bool? = nil
    ) {
        self.audioPlayer = audioPlayer
        self.playlistManager = playlistManager
        self.hosts = hosts
        self.libraryController = libraryController
        // Tests get a throwaway suite, so they never read or write the app's Automix settings.
        self.automixSettings = automixSettings
            ?? AutomixSettingsStore(defaults: UserDefaults(suiteName: "AmpX.automix.\(UUID().uuidString)") ?? .standard)
        self.lightsDefaults = lightsDefaults ?? UserDefaults(suiteName: "AmpX.lights.\(UUID().uuidString)") ?? .standard
        self.playsStartupSound = playsStartupSound ?? !Self.isRunningUnderTest
        super.init()
    }

    /// `opening`: files that launched AmpX from the Finder; they play instead of the startup sound.
    func start(opening urls: [URL] = []) {
        self.bindPlaybackCoordinationIfNeeded()
        if urls.isEmpty {
            self.loadStartupSoundIfNeeded()
        } else {
            self.playlistManager.openFiles(urls)
        }
        self.wirePlayerMenuButton()
        self.hosts.showAll()
        if let libraryController = self.libraryController {
            self.libraryStartTask = Task(priority: .utility) {
                await libraryController.startIfConfigured()
            }
        }
    }

    func terminate() {
        self.helpWindow?.close()
        self.hosts.flushLayoutPersistence()
        self.hosts.theaterController.handleApplicationTermination()
    }

    /// Runs before `terminate()`, from `applicationShouldTerminate`: AppKit exits right after
    /// `applicationWillTerminate`, so the library's tokens and saves must be settled first. Returns after
    /// `timeout` even if the engine is still stopping, so a stuck scan never blocks Quit.
    func shutDownLibrary(timeout: Duration = .seconds(3)) async {
        let gate = ShutdownGate()
        await withCheckedContinuation { continuation in
            gate.continuation = continuation
            Task { @MainActor in
                await self.hosts.ratings?.finish()
                await self.libraryController?.stop()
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
        case #selector(self.toggleAutomix(_:)), #selector(self.chooseAutomixBlend(_:)), #selector(self.chooseAutomixTransition(_:)),
             #selector(self.toggleAutomixContinuation(_:)), #selector(self.toggleLights(_:)),
             #selector(self.toggleFollowRekordbox(_:)):
            menuItem.state = self.automixMenuState(menuItem) ? .on : .off
            return true
        case #selector(self.toggleRehearseTransitions(_:)):
            menuItem.state = self.rehearsal?.isOn == true ? .on : .off
            return self.rehearsal.map { $0.isOn || $0.canStart } ?? false
        case #selector(self.toggleRehearseMarkedOnly(_:)):
            menuItem.state = self.playlistManager.rehearseMarkedOnly ? .on : .off
            return self.playlistManager.rehearseMarkedOnly || self.playlistManager.hasPairsToPractise
        case #selector(self.markPairGood(_:)), #selector(self.markPairToPractise(_:)):
            return self.rehearsal?.isOn ?? false
        case #selector(self.mixNow(_:)):
            return self.automix?.canMixNow ?? false
        case #selector(self.toggleEqualizer(_:)):
            menuItem.state = self.hosts.state.closed.contains(.equalizer) ? .off : .on
            return true
        case #selector(self.togglePlaylist(_:)):
            menuItem.state = self.hosts.state.closed.contains(.playlist) ? .off : .on
            return true
        case #selector(self.toggleLibrary(_:)):
            menuItem.state = self.hosts.state.closed.contains(.library) ? .off : .on
            return true
        case #selector(self.toggleAutomixWindow(_:)):
            menuItem.state = self.hosts.state.closed.contains(.automix) ? .off : .on
            return true
        case #selector(self.toggleRekordboxWindow(_:)):
            menuItem.state = self.hosts.state.closed.contains(.rekordbox) ? .off : .on
            return true
        case #selector(self.toggleVisualizer(_:)):
            menuItem.state = self.hosts.state.closed.contains(.enthea) ? .off : .on
            return self.hosts.isEntheaEnabled
        case #selector(self.toggleRemainingTime(_:)):
            menuItem.state = self.hosts.showsRemainingTime ? .on : .off
            return true
        case #selector(self.toggleVolumeNormalization(_:)):
            menuItem.state = self.audioPlayer.volumeNormalizationEnabled ? .on : .off
            return true
        case #selector(self.minimize(_:)):
            return self.keyHelpWindow != nil || self.hosts.window(for: .player)?.isVisible == true
        case #selector(self.toggleCollapseModule(_:)):
            let module = self.hosts.focusedModuleID
            let verb = self.hosts.state.collapsed.contains(module) ? "Expand" : "Collapse"
            menuItem.title = "\(verb) \(module.title)"
            return self.keyHelpWindow == nil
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

    // MARK: - Edit

    /// ⌘F from any window; with the Library focused, `AmpXKeyRouter` handles the key itself.
    @objc func findInLibrary(_: Any?) {
        (self.hosts.reveal(.library)?.content as? LibraryModuleContent)?.focusSearch()
    }

    // MARK: - Playback

    @objc func togglePlayPause(_: Any?) {
        guard !AmpXTransportActions.startsPlaylist(audioPlayer: self.audioPlayer, playlistManager: self.playlistManager) else { return }
        self.audioPlayer.togglePlayPause()
    }

    @objc func play(_: Any?) {
        guard !AmpXTransportActions.startsPlaylist(audioPlayer: self.audioPlayer, playlistManager: self.playlistManager) else { return }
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

    @objc func volumeUp(_: Any?) {
        self.audioPlayer.stepVolume(up: true)
    }

    @objc func volumeDown(_: Any?) {
        self.audioPlayer.stepVolume(up: false)
    }

    @objc func toggleRemainingTime(_: Any?) {
        self.hosts.performPlayerCommand(.toggleTimeMode)
    }

    @objc func toggleVolumeNormalization(_: Any?) {
        self.audioPlayer.setVolumeNormalizationEnabled(!self.audioPlayer.volumeNormalizationEnabled)
    }

    @objc func toggleShuffle(_: Any?) {
        self.playlistManager.shuffleEnabled.toggle()
    }

    @objc func toggleRepeat(_: Any?) {
        self.playlistManager.repeatEnabled.toggle()
    }

    // MARK: - Automix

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

    @objc func markPairGood(_: Any?) {
        self.rehearsal?.mark(.good)
    }

    @objc func markPairToPractise(_: Any?) {
        self.rehearsal?.mark(.practise)
    }

    @objc func toggleAutomix(_: Any?) {
        self.automixSettings.settings.enabled.toggle()
    }

    @objc func mixNow(_: Any?) {
        Task { await self.automix?.mixNow() }
    }

    @objc func toggleLights(_: Any?) {
        self.lights?.toggle()
    }

    @objc func toggleFollowRekordbox(_: Any?) {
        self.rekordbox?.toggle()
    }

    @objc func chooseAutomixTransition(_ sender: Any?) {
        guard let value = Self.chosen(sender, as: String.self).flatMap(TransitionStyle.init(rawValue:)) else { return }
        self.automixSettings.settings.transition = value
    }

    @objc func chooseAutomixBlend(_ sender: Any?) {
        guard let value = Self.chosen(sender, as: Int.self) else { return }
        self.automixSettings.settings.blendBars = value
    }

    @objc func toggleAutomixContinuation(_: Any?) {
        self.automixSettings.settings.continueWithMixesWell.toggle()
    }

    private static func chosen<T>(_ sender: Any?, as _: T.Type) -> T? {
        (sender as? NSMenuItem)?.representedObject as? T
    }

    /// Whether an Automix menu item, Lights or Follow rekordbox is checked for the current settings.
    private func automixMenuState(_ item: NSMenuItem) -> Bool {
        let settings = self.automixSettings.settings
        let value = item.representedObject
        switch item.action {
        case #selector(self.toggleAutomix(_:)): return settings.enabled
        case #selector(self.toggleLights(_:)): return self.lights?.isOn == true
        case #selector(self.toggleFollowRekordbox(_:)): return self.rekordbox?.isOn == true
        case #selector(self.chooseAutomixTransition(_:)): return value as? String == settings.transition.rawValue
        case #selector(self.chooseAutomixBlend(_:)): return value as? Int == settings.blendBars
        case #selector(self.toggleAutomixContinuation(_:)): return settings.continueWithMixesWell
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

    @objc func toggleLibrary(_: Any?) {
        self.toggleModule(.library)
    }

    /// The window only: Automix ▸ Automix On turns Automix itself on.
    @objc func toggleAutomixWindow(_: Any?) {
        self.toggleModule(.automix)
    }

    /// The window only: Playback ▸ Follow rekordbox starts and stops the listening.
    @objc func toggleRekordboxWindow(_: Any?) {
        self.toggleModule(.rekordbox)
    }

    // MARK: - Window

    /// Same as the Player's own button: the other windows hide with it. Help minimizes on its own.
    @objc func minimize(_: Any?) {
        if let window = self.keyHelpWindow {
            window.miniaturize(nil)
            return
        }
        self.hosts.handlePlayerHeaderMinimize()
    }

    /// Help, when it is the key window; the other windows are docked modules.
    private var keyHelpWindow: NSWindow? {
        self.helpWindow?.window.flatMap { $0.isKeyWindow ? $0 : nil }
    }

    @objc func showAllWindows(_: Any?) {
        self.hosts.showAll()
    }

    @objc func toggleCollapseModule(_: Any?) {
        self.hosts.performModuleCommand(.toggleCollapse)
    }

    /// ⌘W closes the key module window; on the Player that quits, as in Winamp.
    @objc func closeModuleWindow(_: Any?) {
        self.hosts.closeKeyModule()
    }

    // MARK: - Help

    /// Opens Help, or brings it forward at its open chapter.
    @objc func showHelp(_: Any?) {
        self.openHelp(at: nil)
    }

    private func openHelp(at chapter: HelpChapter?) {
        let helpWindow = self.helpWindow ?? HelpWindowController(
            hosts: self.hosts, audioPlayer: self.audioPlayer, playlistManager: self.playlistManager
        )
        helpWindow.onClose = { [weak self] in
            self?.helpWindow = nil
        }
        self.helpWindow = helpWindow
        helpWindow.show(chapter)
    }

    @objc func showKeyboardShortcuts(_: Any?) {
        self.openHelp(at: .keyboard)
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
        self.followLevels()
        self.automix = AutomixCoordinator(
            settings: self.automixSettings,
            playlist: self.playlistManager,
            deck: self.audioPlayer,
            library: { libraryController?.engine.map { LibraryEngineAutomixLibrary(engine: $0) } },
            clock: Self.isRunningUnderTest ? .manual : .live
        )
        self.hosts.automix = self.automix
        self.playingMarks = PlayingTrackMarks(tracks: self.audioPlayer.$currentTrack.eraseToAnyPublisher()) {
            libraryController?.engine.map { LibraryEngineAutomixLibrary(engine: $0) }
        }
        self.hosts.playingMarks = self.playingMarks
        self.hosts.onAddLibraryFolder = { [weak self] in self?.addLibraryFolder(nil) }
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
            self.rekordbox = Self.isRunningUnderTest ? nil : .live(defaults: self.lightsDefaults)
            let lights = LightsController(
                defaults: self.lightsDefaults, player: self.audioPlayer, automix: automix, rekordbox: self.rekordbox
            )
            self.lights = lights
            self.hosts.rekordbox = self.rekordbox.map { ($0, lights) }
            self.hosts.automixLink = LibraryAutomixLink(
                settings: self.automixSettings,
                effectiveTempo: { [weak automix] in automix?.effectiveTempo },
                tempoChanges: automix.$effectiveTempo.eraseToAnyPublisher()
            )
        }
    }

    /// Automix's levels: on with Automix, and read from the library, also for a track loaded before it opened.
    private func followLevels() {
        let libraryController = self.libraryController, audioPlayer = self.audioPlayer
        audioPlayer.rekordboxLevel = { url in
            guard let engine = libraryController?.engine else { return nil }
            return await LibraryEngineAutomixLibrary(engine: engine).level(url: url)
        }
        self.automixSettings.$settings.map(\.enabled).removeDuplicates()
            .sink { [weak audioPlayer] in audioPlayer?.setAutomixLevels($0) }
            .store(in: &self.levelObservations)
        libraryController?.$state.filter { $0 == .ready }
            .sink { [weak self] _ in self?.followMixData() }
            .store(in: &self.levelObservations)
    }

    /// What plays follows an import's levels and vocals without a restart.
    private func followMixData() {
        self.audioPlayer.reloadRekordboxLevel()
        self.playingMarks?.reload()
        guard let engine = self.libraryController?.engine else { return }
        self.mixDataTask?.cancel()
        self.mixDataTask = Task { [weak self] in
            for await _ in await engine.mixFeatures.updates() {
                self?.audioPlayer.reloadRekordboxLevel()
                self?.automix?.libraryDataChanged()
                self?.playingMarks?.reload()
            }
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
