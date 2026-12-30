@testable import AmpX
import Combine
import XCTest

@MainActor
final class AmpXMenuBuilderTests: XCTestCase {
    private func makeApplication(tracks: [Track] = [], entheaEnabled: Bool = false) -> AmpXApplicationController {
        let player = AudioPlayer(installRemoteCommands: false)
        let manager = PlaylistManager(
            audioPlayer: MockAudioPlayer(),
            restoreBookmarks: false,
            restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        manager.tracks = tracks
        let hosts = AmpXHostCoordinator(
            state: AmpXModuleState(),
            skin: ClassicModernSkin(),
            layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: player,
            playlistManager: manager,
            entheaEnabled: entheaEnabled
        )
        return AmpXApplicationController(
            audioPlayer: player,
            playlistManager: manager,
            hosts: hosts
        )
    }

    func testMainMenuHasSingleFileMenuWithCatalogItems() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        XCTAssertEqual(menu.items.first?.title, ProcessInfo.processInfo.processName)
        XCTAssertEqual(menu.items.filter { $0.title == "File" }.count, 1)

        let file = try XCTUnwrap(menu.item(withTitle: "File")?.submenu)
        file.update()
        XCTAssertEqual(
            file.items.filter { !$0.isSeparatorItem }.map(\.title),
            AmpXMenuCatalog.FileItem.allCases.map(\.rawValue)
        )

        let save = try XCTUnwrap(file.item(withTitle: "Save Playlist…"))
        XCTAssertFalse(save.isEnabled)
        XCTAssertNotNil(save.target)
        XCTAssertNotNil(save.action)
    }

    func testSavePlaylistEnabledWhenTracksPresent() throws {
        let application = self.makeApplication(tracks: [
            Track(title: "One", artist: "Artist", url: URL(fileURLWithPath: "/tmp/one.mp3")),
        ])
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let file = try XCTUnwrap(menu.item(withTitle: "File")?.submenu)
        file.update()
        let save = try XCTUnwrap(file.item(withTitle: "Save Playlist…"))
        XCTAssertTrue(save.isEnabled)
    }

    func testPlaybackMenuMatchesCatalog() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let playback = try XCTUnwrap(menu.item(withTitle: "Playback")?.submenu)
        playback.update()
        XCTAssertEqual(
            playback.items.filter { !$0.isSeparatorItem }.map(\.title),
            AmpXMenuCatalog.PlaybackItem.allCases.map(\.rawValue)
        )
    }

    private func addRehearsal(to application: AmpXApplicationController) -> RehearsalCoordinator {
        let rehearsal = RehearsalCoordinator(
            settings: application.automixSettings, playlist: application.playlistManager, deck: application.audioPlayer,
            blendSwitched: Empty().eraseToAnyPublisher(), library: { nil }, clock: .manual
        )
        application.rehearsal = rehearsal
        return rehearsal
    }

    private func enabled(_ menu: NSMenu, _ title: String) -> Bool? {
        menu.update()
        return menu.item(withTitle: title)?.isEnabled
    }

    func testRehearsalItemsFollowThePlaylistAndItsMarks() throws {
        let tracks = ["one", "two"].map { Track(title: $0, artist: "", url: URL(fileURLWithPath: "/tmp/\($0).mp3")) }
        let application = self.makeApplication(tracks: [tracks[0]])
        let playlist = application.playlistManager
        _ = self.addRehearsal(to: application)
        let menu = try self.automixMenu(application)
        let (rehearse, markedOnly) = ("Rehearse Transitions", "Only Pairs Marked to Practise")
        XCTAssertEqual(self.enabled(menu, rehearse), false, "one track has no transition")
        playlist.tracks = tracks
        XCTAssertEqual(self.enabled(menu, rehearse), true)
        XCTAssertEqual(self.enabled(menu, markedOnly), false, "nothing is marked")

        playlist.setPairMark(.practise, forIncoming: tracks[1])
        XCTAssertEqual(self.enabled(menu, markedOnly), true)
        application.toggleRehearseMarkedOnly(nil)
        XCTAssertEqual(self.enabled(menu, rehearse), true)
        XCTAssertEqual(menu.item(withTitle: markedOnly)?.state, .on)

        playlist.setPairMark(.good, forIncoming: tracks[1])
        XCTAssertEqual(self.enabled(menu, rehearse), false, "no marked pair is left to rehearse")
        XCTAssertEqual(self.enabled(menu, markedOnly), true, "it can still be turned off")
    }

    func testMarkItemsWorkOnlyDuringARehearsal() throws {
        let application = self.makeApplication()
        let rehearsal = self.addRehearsal(to: application)
        let menu = try self.automixMenu(application)
        for (title, key) in [("Mark as Good", "g"), ("Mark to Practise", "r")] {
            XCTAssertEqual(menu.item(withTitle: title)?.keyEquivalent, key)
            XCTAssertEqual(menu.item(withTitle: title)?.keyEquivalentModifierMask, [])
            XCTAssertEqual(self.enabled(menu, title), false)
        }
        rehearsal.start()
        XCTAssertEqual(self.enabled(menu, "Mark as Good"), true)
        XCTAssertEqual(self.enabled(menu, "Mark to Practise"), true)
        XCTAssertEqual(self.enabled(menu, "Rehearse Transitions"), true, "it can always be turned off")
    }

    func testViewMenuReflectsModuleVisibility() throws {
        let application = self.makeApplication(entheaEnabled: true)
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let view = try XCTUnwrap(menu.item(withTitle: "View")?.submenu)
        view.update()

        let eq = try XCTUnwrap(view.item(withTitle: AmpXMenuCatalog.ViewPanel.equalizer.rawValue))
        let pl = try XCTUnwrap(view.item(withTitle: AmpXMenuCatalog.ViewPanel.playlist.rawValue))
        let viz = try XCTUnwrap(view.item(withTitle: AmpXMenuCatalog.ViewPanel.visualizer.rawValue))
        XCTAssertEqual(eq.state, .on)
        XCTAssertEqual(pl.state, .on)
        XCTAssertEqual(viz.state, .off)

        application.hosts.closeModule(.equalizer)
        view.update()
        XCTAssertEqual(eq.state, .off)
    }

    func testDisabledEntheaHasNoMenuEntryAndRejectsItsAction() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let view = try XCTUnwrap(menu.item(withTitle: "View")?.submenu)
        XCTAssertNil(view.item(withTitle: AmpXMenuCatalog.ViewPanel.visualizer.rawValue))

        let staleItem = NSMenuItem(
            title: "Visualizer",
            action: #selector(AmpXApplicationController.toggleVisualizer(_:)),
            keyEquivalent: ""
        )
        XCTAssertFalse(application.validateMenuItem(staleItem))
        application.toggleVisualizer(nil)
        XCTAssertTrue(application.hosts.state.closed.contains(.enthea))
        XCTAssertNil(application.hosts.moduleView(for: .enthea))
    }

    func testWindowMenuItems() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let window = try XCTUnwrap(menu.item(withTitle: "Window")?.submenu)
        window.update()
        let titles = window.items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(titles, ["Minimize", "Collapse Player", "Close", "Show All Windows", "Bring All to Front"])
        XCTAssertEqual(window.item(withTitle: "Minimize")?.keyEquivalent, "m")
    }

    func testCollapseItemNamesTheFocusedWindowAndItsState() {
        let application = self.makeApplication()
        let item = NSMenuItem(title: "", action: #selector(AmpXApplicationController.toggleCollapseModule(_:)), keyEquivalent: "")
        application.hosts.noteFocusedModule(.equalizer)
        XCTAssertTrue(application.validateMenuItem(item))
        XCTAssertEqual(item.title, "Collapse Equalizer")
        application.toggleCollapseModule(nil)
        XCTAssertTrue(application.validateMenuItem(item))
        XCTAssertEqual(item.title, "Expand Equalizer")
    }

    func testPlayerMenuLeavesLibraryFoldersToTheFileMenu() {
        let menu = AmpXMenuBuilder.makePlayerMenu(application: self.makeApplication())
        XCTAssertNotNil(menu.item(withTitle: "Add Folder to Playlist…"))
        XCTAssertNil(menu.item(withTitle: "Add Folder to Library…"))
    }

    func testPlayerMenuListsEveryWindow() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makePlayerMenu(application: application)
        let titles = menu.items.map(\.title)
        let start = try XCTUnwrap(titles.firstIndex(of: "Equalizer"))
        let visualizer = application.hosts.isEntheaEnabled ? ["Visualizer"] : []
        let windows = ["Equalizer", "Playlist", "Library", "Automix", "Rekordbox"] + visualizer
        XCTAssertEqual(Array(titles[start...]), windows + ["", "AmpX Help", "Keyboard Shortcuts", "", "Quit AmpX"])
        let library = try XCTUnwrap(menu.item(withTitle: "Library"))
        XCTAssertTrue(application.validateMenuItem(library))
        XCTAssertEqual(library.state, .off)
        application.toggleLibrary(nil)
        XCTAssertTrue(application.validateMenuItem(library))
        XCTAssertEqual(library.state, .on, "checked while its window is open")
    }

    func testPlaybackShortcutsAndToggles() throws {
        let application = self.makeApplication()
        let wasNormalizing = application.audioPlayer.volumeNormalizationEnabled
        defer { application.audioPlayer.setVolumeNormalizationEnabled(wasNormalizing) }
        application.audioPlayer.setVolumeNormalizationEnabled(false)
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let playback = try XCTUnwrap(menu.item(withTitle: "Playback")?.submenu)
        for (title, key) in [("Play/Pause", " "), ("Shuffle", "s"), ("Repeat", "r")] {
            XCTAssertEqual(playback.item(withTitle: title)?.keyEquivalent, key, title)
        }
        let view = try XCTUnwrap(menu.item(withTitle: "View")?.submenu)
        XCTAssertEqual(view.item(withTitle: "Show Remaining Time")?.keyEquivalent, "t")
        for (menu, title) in [(view, "Show Remaining Time"), (playback, "Normalize Volume (ReplayGain)")] {
            menu.update()
            XCTAssertEqual(menu.item(withTitle: title)?.state, .off, title)
            menu.performActionForItem(at: menu.indexOfItem(withTitle: title))
            menu.update()
            XCTAssertEqual(menu.item(withTitle: title)?.state, .on, title)
        }
        XCTAssertTrue(application.audioPlayer.volumeNormalizationEnabled)
    }

    func testVolumeItemsStepTheVolume() {
        let application = self.makeApplication()
        application.audioPlayer.setVolume(0.5)
        application.volumeUp(nil)
        XCTAssertEqual(application.audioPlayer.volume, 0.55, accuracy: 0.001)
        application.volumeDown(nil)
        XCTAssertEqual(application.audioPlayer.volume, 0.5, accuracy: 0.001)
    }

    func testFindInLibraryOpensItWithSearchFocused() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let find = try XCTUnwrap(menu.item(withTitle: "Edit")?.submenu?.item(withTitle: "Find in Library"))
        XCTAssertEqual(find.keyEquivalent, "f")
        application.findInLibrary(nil)
        XCTAssertFalse(application.hosts.state.closed.contains(.library))
        XCTAssertTrue(application.hosts.window(for: .library)?.firstResponder is AmpXTextInput)

        application.hosts.setCollapsed(.library, true)
        application.findInLibrary(nil)
        XCTAssertFalse(application.hosts.state.collapsed.contains(.library))
        application.hosts.hideAllWindowsForTesting()
    }

    func testDockMenuAndHelpMenu() {
        let application = self.makeApplication()
        let dock = AmpXMenuBuilder.makeDockMenu(application: application)
        XCTAssertEqual(dock.items.map(\.title), ["Play", "Previous Track", "Next Track"])
        let main = AmpXMenuBuilder.makeMainMenu(application: application)
        XCTAssertEqual(main.items.last?.title, "Help")
        let help = main.items.last?.submenu
        XCTAssertEqual(help?.items.map(\.title), ["AmpX Help", "Keyboard Shortcuts"])
        XCTAssertEqual(help?.items.first?.keyEquivalent, "?")
        XCTAssertEqual(help?.items.first?.keyEquivalentModifierMask, .command)
    }

    func testViewMenuAutomixToggle() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let view = try XCTUnwrap(menu.item(withTitle: "View")?.submenu)
        let automix = try XCTUnwrap(view.item(withTitle: AmpXMenuCatalog.ViewPanel.automix.rawValue))
        view.update()
        XCTAssertEqual(automix.state, .off)

        application.toggleAutomixWindow(nil)
        view.update()
        XCTAssertEqual(automix.state, .on)
        XCTAssertFalse(application.hosts.state.closed.contains(.automix))
        XCTAssertFalse(application.automixSettings.settings.enabled, "showing the window leaves Automix off")
    }

    func testViewMenuRekordboxToggle() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let view = try XCTUnwrap(menu.item(withTitle: "View")?.submenu)
        let rekordbox = try XCTUnwrap(view.item(withTitle: "Rekordbox"))
        XCTAssertEqual(view.index(of: rekordbox), view.indexOfItem(withTitle: "Automix") + 1)
        view.update()
        XCTAssertEqual(rekordbox.state, .off)

        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let follower = RekordboxFollower(
            defaults: defaults, input: FakeRekordboxInput(time: { 0 }),
            lookup: RekordboxTrackLookup(folder: { nil }, database: { _ in nil })
        )
        application.rekordbox = follower
        for (state, isClosed) in [(NSControl.StateValue.on, false), (.off, true)] {
            application.toggleRekordboxWindow(nil)
            view.update()
            XCTAssertEqual(rekordbox.state, state)
            XCTAssertEqual(application.hosts.state.closed.contains(.rekordbox), isClosed)
            XCTAssertFalse(follower.isOn, "showing the window leaves Follow as it was")
        }
    }

    func testViewMenuLibraryToggleAndShortcut() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let view = try XCTUnwrap(menu.item(withTitle: "View")?.submenu)
        let library = try XCTUnwrap(view.item(withTitle: AmpXMenuCatalog.ViewPanel.library.rawValue))
        XCTAssertEqual(library.keyEquivalent, "l")
        XCTAssertEqual(library.keyEquivalentModifierMask, .command)
        view.update()
        XCTAssertEqual(library.state, .off)

        application.toggleLibrary(nil)
        view.update()
        XCTAssertEqual(library.state, .on)
        XCTAssertFalse(application.hosts.state.closed.contains(.library))
        XCTAssertNotNil(application.hosts.moduleView(for: .library))

        application.toggleLibrary(nil)
        XCTAssertTrue(application.hosts.state.closed.contains(.library))
        application.hosts.hideAllWindowsForTesting()
    }

    /// ⌘X ⌘C ⌘V ⌘A reach the focused text input (the Library search) through the responder chain.
    func testEditMenuHasStandardTextCommands() throws {
        let menu = AmpXMenuBuilder.makeMainMenu(application: self.makeApplication())
        let edit = try XCTUnwrap(menu.item(withTitle: "Edit")?.submenu)
        let expected: [(String, Selector, String)] = [
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSResponder.selectAll(_:)), "a"),
        ]
        for (title, action, key) in expected {
            let item = try XCTUnwrap(edit.item(withTitle: title), title)
            XCTAssertEqual(item.action, action)
            XCTAssertNil(item.target)
            XCTAssertEqual(item.keyEquivalent, key)
            XCTAssertEqual(item.keyEquivalentModifierMask, .command)
        }
    }

    func testFileMenuAddLibraryFolder() throws {
        let application = self.makeApplication()
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let file = try XCTUnwrap(menu.item(withTitle: "File")?.submenu)
        let item = try XCTUnwrap(file.item(withTitle: AmpXMenuCatalog.FileItem.addLibraryFolder.rawValue))
        XCTAssertEqual(item.action, #selector(AmpXApplicationController.addLibraryFolder(_:)))
        XCTAssertTrue(item.target === application)
    }

    func testShuffleAndRepeatReflectPlaylistState() throws {
        let application = self.makeApplication()
        application.playlistManager.shuffleEnabled = true
        application.playlistManager.repeatEnabled = true
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let playback = try XCTUnwrap(menu.item(withTitle: "Playback")?.submenu)
        playback.update()
        let shuffle = try XCTUnwrap(playback.item(withTitle: AmpXMenuCatalog.PlaybackItem.shuffle.rawValue))
        let repeatItem = try XCTUnwrap(playback.item(withTitle: AmpXMenuCatalog.PlaybackItem.repeat.rawValue))
        XCTAssertEqual(shuffle.state, .on)
        XCTAssertEqual(repeatItem.state, .on)
    }

    // MARK: - Automix (Automix sound spec § Settings)

    private func automixMenu(_ application: AmpXApplicationController) throws -> NSMenu {
        let main = AmpXMenuBuilder.makeMainMenu(application: application)
        let menu = try XCTUnwrap(main.item(withTitle: "Automix")?.submenu)
        menu.update()
        return menu
    }

    private func checked(_ menu: NSMenu, _ action: Selector) -> [String] {
        menu.items.filter { $0.action == action && $0.state == .on }.map(\.title)
    }

    func testAutomixMenuSitsAfterPlaybackWithEverythingAboutMixing() throws {
        let application = self.makeApplication()
        application.automixSettings.settings.enabled = true
        let main = AmpXMenuBuilder.makeMainMenu(application: application)
        XCTAssertEqual(main.items.dropFirst().map(\.title), ["File", "Edit", "Playback", "Automix", "View", "Window", "Help"])
        let menu = try self.automixMenu(application)
        XCTAssertEqual(menu.items.filter { !$0.isSeparatorItem }.map(\.title), [
            "Automix On", "Mix Now",
            "Blend", "8 Bars", "16 Bars", "32 Bars",
            "Transition", "Bass Swap", "Crossfade",
            "Auto-Add Tracks When the Playlist Ends",
            "Rehearse Transitions", "Only Pairs Marked to Practise", "Mark as Good", "Mark to Practise",
        ])
        XCTAssertEqual(menu.item(withTitle: "Automix On")?.state, .on)
    }

    func testMixNowIsDisabledWithoutAMix() throws {
        let item = try XCTUnwrap(self.automixMenu(self.makeApplication()).item(withTitle: "Mix Now"))
        XCTAssertEqual(item.action, #selector(AmpXApplicationController.mixNow(_:)))
        XCTAssertFalse(item.isEnabled)
    }

    func testLightsTogglesAndShowsItsState() throws {
        let application = self.makeApplication()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let automix = AutomixCoordinator(
            settings: application.automixSettings, playlist: application.playlistManager, deck: application.audioPlayer,
            library: { nil }, clock: .manual
        )
        let lights = LightsController(defaults: defaults, player: application.audioPlayer, automix: automix) { FakeLightsOutput() }
        application.lights = lights
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let playback = try XCTUnwrap(menu.item(withTitle: "Playback")?.submenu)
        let item = try XCTUnwrap(playback.item(withTitle: "Lights"))
        XCTAssertEqual(playback.index(of: item), playback.indexOfItem(withTitle: "Follow rekordbox") - 1)
        playback.update()
        XCTAssertEqual(item.state, .off)
        application.toggleLights(nil)
        playback.update()
        XCTAssertTrue(lights.isOn)
        XCTAssertEqual(item.state, .on)
    }

    func testFollowRekordboxTogglesAndShowsItsState() async throws {
        let application = self.makeApplication()
        let follower = try RekordboxFollower(
            defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)), input: FakeRekordboxInput(time: { 0 }),
            lookup: RekordboxTrackLookup(folder: { nil }, database: { _ in nil })
        )
        application.rekordbox = follower
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let playback = try XCTUnwrap(menu.item(withTitle: "Playback")?.submenu)
        let item = try XCTUnwrap(playback.item(withTitle: "Follow rekordbox"))
        XCTAssertEqual(playback.index(of: item), playback.indexOfItem(withTitle: "Normalize Volume (ReplayGain)") - 1)
        playback.update()
        XCTAssertEqual(item.state, .off)
        application.toggleFollowRekordbox(nil)
        playback.update()
        XCTAssertTrue(follower.isOn)
        XCTAssertEqual(item.state, .on)
        await follower.shutDown()
    }

    func testAutomixOptionsGroupsAndDefaultsChecked() throws {
        let options = try self.automixMenu(self.makeApplication())
        let headers = options.items.filter(\.isSectionHeader).map(\.title)
        XCTAssertEqual(headers, ["Blend", "Transition"])
        let app = AmpXApplicationController.self
        XCTAssertEqual(self.checked(options, #selector(app.chooseAutomixBlend(_:))), ["16 Bars"])
        XCTAssertEqual(self.checked(options, #selector(app.chooseAutomixTransition(_:))), ["Bass Swap"])
        XCTAssertEqual(self.checked(options, #selector(app.toggleAutomixContinuation(_:))), ["Auto-Add Tracks When the Playlist Ends"])
    }

    func testChoosingOptionPersists() throws {
        let application = self.makeApplication()
        let options = try self.automixMenu(application)
        for title in ["32 Bars", "Crossfade"] {
            let item = try XCTUnwrap(options.items.first { $0.title == title })
            application.perform(item.action, with: item)
        }
        let settings = application.automixSettings.settings
        XCTAssertEqual(settings.blendBars, 32)
        XCTAssertEqual(settings.transition, .crossfade)
        application.toggleAutomix(nil)
        XCTAssertTrue(application.automixSettings.settings.enabled)
    }

    /// Menu key equivalents run before the focused view sees a key, single keys included.
    func testSingleKeyShortcutsDoNotStealTyping() throws {
        let application = self.makeApplication()
        let previousMenu = NSApp.mainMenu
        NSApp.mainMenu = AmpXMenuBuilder.makeMainMenu(application: application)
        defer { NSApp.mainMenu = previousMenu }
        application.playlistManager.shuffleEnabled = false
        // Turns on the menu's G and R.
        self.addRehearsal(to: application).start()

        let window = KeyWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let input = KeyRecorder(frame: .zero)
        window.contentView?.addSubview(input)
        window.makeFirstResponder(input)
        for (character, keyCode) in [("x", 7), ("c", 8), (" ", 49), ("s", 1), ("r", 15), ("b", 11), ("g", 5)] as [(String, UInt16)] {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false,
                keyCode: keyCode
            ))
            let remaining = AmpXKeyRouter.handle(
                event, window: window, audioPlayer: application.audioPlayer, playlistManager: application.playlistManager,
                entheaTheater: nil, moduleCommandHandler: nil, rehearsal: application.rehearsal
            )
            if let remaining {
                NSApp.sendEvent(remaining)
            }
        }
        XCTAssertEqual(input.typed, "xc srbg")
        XCTAssertFalse(application.playlistManager.shuffleEnabled)
    }
}

private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool {
        true
    }
}

private final class KeyRecorder: NSTextView {
    private(set) var typed = ""

    override func keyDown(with event: NSEvent) {
        self.typed += event.characters ?? ""
    }
}
