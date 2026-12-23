@testable import AmpX
import AVFoundation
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

    func testRehearseMarkedOnlyToggles() throws {
        let application = self.makeApplication()
        let playback = try XCTUnwrap(AmpXMenuBuilder.makeMainMenu(application: application).item(withTitle: "Playback")?.submenu)
        let markedOnly = try XCTUnwrap(playback.item(withTitle: "Rehearse Marked Only"))
        XCTAssertEqual(markedOnly.action, #selector(AmpXApplicationController.toggleRehearseMarkedOnly(_:)))
        XCTAssertEqual(
            try XCTUnwrap(playback.item(withTitle: "Rehearse Transitions")).action,
            #selector(AmpXApplicationController.toggleRehearseTransitions(_:))
        )
        playback.update()
        XCTAssertEqual(markedOnly.state, .off)
        application.toggleRehearseMarkedOnly(nil)
        playback.update()
        XCTAssertTrue(application.playlistManager.rehearseMarkedOnly)
        XCTAssertEqual(markedOnly.state, .on)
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

    func testViewMenuHasDecksWithCommandD() throws {
        let menu = AmpXMenuBuilder.makeMainMenu(application: self.makeApplication())
        let view = try XCTUnwrap(menu.item(withTitle: "View")?.submenu)
        let decks = try XCTUnwrap(view.item(withTitle: "Decks"))
        XCTAssertEqual(decks.keyEquivalent, "d")
        XCTAssertEqual(decks.keyEquivalentModifierMask, .command)
        XCTAssertEqual(decks.action, #selector(AmpXApplicationController.showDecks(_:)))
    }

    func testMenusFollowTheOpenDecks() throws {
        let application = self.makeApplication()
        let engine = AVAudioEngine()
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        let decks = DecksWindowController(
            controller: DecksController(
                playlist: application.playlistManager, source: TagDecksTrackSource(), engine: DecksAudioEngine(engine: engine)
            ),
            mainPlayer: application.audioPlayer
        )
        defer { decks.close() }
        let decksItem = NSMenuItem(title: "Decks", action: #selector(AmpXApplicationController.showDecks(_:)), keyEquivalent: "")
        XCTAssertTrue(application.validateMenuItem(decksItem))
        XCTAssertEqual(decksItem.state, .off)
        application.decksWindow = decks
        XCTAssertTrue(application.validateMenuItem(decksItem))
        XCTAssertEqual(decksItem.state, .on, "checked while the decks are open")
        let window = KeyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        decks.window = window
        window.orderFront(nil)
        let item = NSMenuItem(title: "", action: #selector(AmpXApplicationController.minimize(_:)), keyEquivalent: "")
        XCTAssertTrue(application.validateMenuItem(item))
        application.minimize(nil)
        waitForMainQueue(until: { window.isMiniaturized })
        XCTAssertTrue(window.isMiniaturized)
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
        XCTAssertNotNil(menu.item(withTitle: "Add Folder…"))
        XCTAssertNil(menu.item(withTitle: "Add Library Folder…"))
    }

    func testPlaybackShortcutsAndToggles() throws {
        let application = self.makeApplication()
        let wasNormalizing = application.audioPlayer.volumeNormalizationEnabled
        defer { application.audioPlayer.setVolumeNormalizationEnabled(wasNormalizing) }
        application.audioPlayer.setVolumeNormalizationEnabled(false)
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let playback = try XCTUnwrap(menu.item(withTitle: "Playback")?.submenu)
        for (title, key) in [("Play/Pause", " "), ("Shuffle", "s"), ("Repeat", "r"), ("Show Remaining Time", "t")] {
            XCTAssertEqual(playback.item(withTitle: title)?.keyEquivalent, key, title)
        }
        for title in ["Show Remaining Time", "Normalize Volume (ReplayGain)"] {
            playback.update()
            XCTAssertEqual(playback.item(withTitle: title)?.state, .off, title)
            playback.performActionForItem(at: playback.indexOfItem(withTitle: title))
            playback.update()
            XCTAssertEqual(playback.item(withTitle: title)?.state, .on, title)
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
        XCTAssertNotNil(main.items.last?.submenu?.item(withTitle: "Keyboard Shortcuts"))
        XCTAssertGreaterThan(AmpXShortcutsWindow.makeContent().fittingSize.height, 300)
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
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let playback = try XCTUnwrap(menu.item(withTitle: "Playback")?.submenu)
        playback.update()
        let options = try XCTUnwrap(playback.item(withTitle: AmpXMenuCatalog.PlaybackItem.automixOptions.rawValue)?.submenu)
        options.update()
        return options
    }

    private func checked(_ menu: NSMenu, _ action: Selector) -> [String] {
        menu.items.filter { $0.action == action && $0.state == .on }.map(\.title)
    }

    func testPlaybackMenuHasAutomixToggleAndOptions() throws {
        let application = self.makeApplication()
        application.automixSettings.settings.enabled = true
        let menu = AmpXMenuBuilder.makeMainMenu(application: application)
        let playback = try XCTUnwrap(menu.item(withTitle: "Playback")?.submenu)
        playback.update()
        let toggle = try XCTUnwrap(playback.item(withTitle: "Automix"))
        XCTAssertEqual(toggle.state, .on)
        XCTAssertNotNil(playback.item(withTitle: "Automix Options")?.submenu)
    }

    func testMixNowIsDisabledWithoutAMix() throws {
        let menu = AmpXMenuBuilder.makeMainMenu(application: self.makeApplication())
        let playback = try XCTUnwrap(menu.item(withTitle: "Playback")?.submenu)
        playback.update()
        let item = try XCTUnwrap(playback.item(withTitle: "Mix Now"))
        XCTAssertEqual(item.action, #selector(AmpXApplicationController.mixNow(_:)))
        XCTAssertFalse(item.isEnabled)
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

        let window = KeyWindow(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let input = KeyRecorder(frame: .zero)
        window.contentView?.addSubview(input)
        window.makeFirstResponder(input)
        for (character, keyCode) in [("x", 7), ("c", 8), (" ", 49), ("s", 1), ("r", 15), ("b", 11)] as [(String, UInt16)] {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false,
                keyCode: keyCode
            ))
            let remaining = AmpXKeyRouter.handle(
                event, window: window, audioPlayer: application.audioPlayer, playlistManager: application.playlistManager,
                entheaTheater: nil, moduleCommandHandler: nil
            )
            if let remaining {
                NSApp.sendEvent(remaining)
            }
        }
        XCTAssertEqual(input.typed, "xc srb")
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
