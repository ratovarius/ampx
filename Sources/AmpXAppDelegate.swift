import AppKit

@main
@MainActor
final class AmpXAppDelegate: NSObject, NSApplicationDelegate {
    private static var isRunningUnderTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static func main() {
        let app = NSApplication.shared
        let delegate = AmpXAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private var applicationController: AmpXApplicationController?
    private var keyboardEventMonitor: Any?
    /// Files from the Finder that arrived before launch finished.
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_: Notification) {
        guard !Self.isRunningUnderTest else { return }

        AmpXFonts.register()
        UserDefaults.standard.set(false, forKey: "NSFullScreenMenuItemEverywhere")

        let audioPlayer = AudioPlayer.shared
        let playlistManager = PlaylistManager.shared
        let layoutStore = AmpXLayoutStore(defaults: .standard)
        let saved = layoutStore.load()
        var libraryConfiguration = LibraryEngineConfiguration(
            startupFlag: UserDefaultsLibraryStartupFlag(defaults: .standard),
            bookmarkStore: .shared
        )
        libraryConfiguration.analysisSource = LibraryEngineConfiguration.liveAnalysisSource
        libraryConfiguration.tagWriteSettings = TagWriteSettings(defaults: .standard)
        libraryConfiguration.ratingSync = .live(access: RekordboxAnalysisAccess(defaults: .standard))
        let outsideRatings = OutsideRatingStore(fileURL: OutsideRatingStore.defaultURL, writer: TagFileWriter(files: .live))
        libraryConfiguration.initialRating = InitialRating.reader(outsideRatings)
        let libraryController = LibraryController(configuration: libraryConfiguration)
        let ratings = TrackRatings(controller: libraryController, outside: outsideRatings)
        let hosts = AmpXHostCoordinator(
            state: saved.state,
            skin: ClassicModernSkin(),
            layoutStore: layoutStore,
            audioPlayer: audioPlayer,
            playlistManager: playlistManager,
            libraryController: libraryController,
            ratings: ratings
        )
        let application = AmpXApplicationController(
            audioPlayer: audioPlayer,
            playlistManager: playlistManager,
            hosts: hosts,
            libraryController: libraryController,
            automixSettings: AutomixSettingsStore(defaults: .standard),
            lightsDefaults: .standard
        )
        self.applicationController = application

        NSApp.mainMenu = AmpXMenuBuilder.makeMainMenu(application: application)
        self.installKeyboardShortcuts()
        application.start(opening: self.pendingURLs)
        self.pendingURLs = []
    }

    func application(_: NSApplication, open urls: [URL]) {
        if let controller = self.applicationController {
            controller.playlistManager.openFiles(urls)
        } else {
            self.pendingURLs += urls
        }
    }

    func applicationDockMenu(_: NSApplication) -> NSMenu? {
        self.applicationController.map { AmpXMenuBuilder.makeDockMenu(application: $0) }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            self.applicationController?.hosts.showAll()
        }
        return true
    }

    /// macOS brings only one window forward. The docked modules belong with it, as in Winamp.
    func applicationDidBecomeActive(_: Notification) {
        guard self.applicationController != nil else { return }
        AmpXWindowChrome.raise(frontToBack: NSApp.orderedWindows)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        false
    }

    /// Releases the lights and rekordbox's sound, then stops the library before AppKit exits, so its scan and import tokens are revoked and
    /// saves drained.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller = self.applicationController else { return .terminateNow }
        Task { @MainActor in
            await controller.lights?.shutDown()
            await controller.rekordbox?.shutDown()
            await controller.shutDownLibrary()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_: Notification) {
        self.applicationController?.terminate()
        if let monitor = keyboardEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func installKeyboardShortcuts() {
        self.keyboardEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let application = self.applicationController else { return event }
            return AmpXKeyRouter.handle(
                event,
                window: NSApp.keyWindow,
                audioPlayer: application.audioPlayer,
                playlistManager: application.playlistManager,
                entheaTheater: application.hosts,
                moduleCommandHandler: { command in
                    application.hosts.performModuleCommand(command)
                },
                playerCommandHandler: { command in
                    application.hosts.performPlayerCommand(command)
                },
                rehearsal: application.rehearsal
            )
        }
    }
}
