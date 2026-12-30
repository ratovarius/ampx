import AppKit

enum AmpXMenuBuilder {
    @MainActor
    static func makeMainMenu(application: AmpXApplicationController) -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(self.makeAppMenu(application: application))
        mainMenu.addItem(self.makeFileMenu(application: application))
        mainMenu.addItem(self.makeEditMenu(application: application))
        mainMenu.addItem(self.makePlaybackMenu(application: application))
        mainMenu.addItem(self.makeAutomixMenu(application: application))
        mainMenu.addItem(self.makeViewMenu(application: application))
        mainMenu.addItem(self.makeWindowMenu(application: application))
        mainMenu.addItem(self.makeHelpMenu(application: application))
        return mainMenu
    }

    @MainActor
    static func makePlayerMenu(application: AmpXApplicationController) -> NSMenu {
        let menu = NSMenu()
        self.appendFileItems(to: menu, application: application, includesLibrary: false)
        menu.addItem(.separator())
        self.appendTransportItems(to: menu, application: application)
        menu.addItem(.separator())
        self.appendWindowItems(to: menu, application: application)
        menu.addItem(.separator())
        self.appendHelpItems(to: menu, application: application)
        menu.addItem(.separator())
        menu.addItem(
            titled: "Quit AmpX",
            action: #selector(NSApplication.terminate(_:)),
            target: NSApp,
            keyEquivalent: "q",
            modifiers: .command
        )
        return menu
    }

    @MainActor
    static func makeDockMenu(application: AmpXApplicationController) -> NSMenu {
        let menu = NSMenu()
        let playPause = application.audioPlayer.isPlaying ? AmpXMenuCatalog.PlaybackItem.pause : .play
        for (title, action) in [
            (playPause, #selector(AmpXApplicationController.togglePlayPause(_:))),
            (.previous, #selector(AmpXApplicationController.previousTrack(_:))),
            (.next, #selector(AmpXApplicationController.nextTrack(_:))),
        ] {
            menu.addItem(titled: title.rawValue, action: action, target: application)
        }
        return menu
    }

    @MainActor
    private static func makeAppMenu(application _: AmpXApplicationController) -> NSMenuItem {
        let appMenu = NSMenu()
        appMenu.addItem(
            titled: "About AmpX",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            target: NSApp
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            titled: "Hide AmpX",
            action: #selector(NSApplication.hide(_:)),
            target: NSApp,
            keyEquivalent: "h",
            modifiers: .command
        )
        appMenu.addItem(
            titled: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            target: NSApp,
            keyEquivalent: "h",
            modifiers: [.command, .option]
        )
        appMenu.addItem(
            titled: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            target: NSApp
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            titled: "Quit AmpX",
            action: #selector(NSApplication.terminate(_:)),
            target: NSApp,
            keyEquivalent: "q",
            modifiers: .command
        )

        let item = NSMenuItem(title: ProcessInfo.processInfo.processName, action: nil, keyEquivalent: "")
        item.submenu = appMenu
        return item
    }

    @MainActor
    private static func makeFileMenu(application: AmpXApplicationController) -> NSMenuItem {
        let menu = NSMenu(title: "File")
        self.appendFileItems(to: menu, application: application, includesLibrary: true)
        return self.titled("File", submenu: menu)
    }

    @MainActor
    private static func appendFileItems(to menu: NSMenu, application: AmpXApplicationController, includesLibrary: Bool) {
        menu.addItem(
            titled: AmpXMenuCatalog.FileItem.addFiles.rawValue,
            action: #selector(AmpXApplicationController.addFiles(_:)),
            target: application,
            keyEquivalent: AmpXMenuCatalog.FileShortcut.addFilesKey,
            modifiers: self.fileModifiers(
                command: AmpXMenuCatalog.FileShortcut.addFilesUsesCommand,
                shift: AmpXMenuCatalog.FileShortcut.addFilesUsesShift
            )
        )
        menu.addItem(
            titled: AmpXMenuCatalog.FileItem.addFolder.rawValue,
            action: #selector(AmpXApplicationController.addFolder(_:)),
            target: application,
            keyEquivalent: AmpXMenuCatalog.FileShortcut.addFilesKey,
            modifiers: self.fileModifiers(
                command: AmpXMenuCatalog.FileShortcut.addFolderUsesCommand,
                shift: AmpXMenuCatalog.FileShortcut.addFolderUsesShift
            )
        )
        if includesLibrary {
            menu.addItem(
                titled: AmpXMenuCatalog.FileItem.addLibraryFolder.rawValue,
                action: #selector(AmpXApplicationController.addLibraryFolder(_:)),
                target: application
            )
        }
        menu.addItem(.separator())
        menu.addItem(
            titled: AmpXMenuCatalog.FileItem.loadPlaylist.rawValue,
            action: #selector(AmpXApplicationController.loadPlaylist(_:)),
            target: application,
            keyEquivalent: "o",
            modifiers: .command
        )
        menu.addItem(
            titled: AmpXMenuCatalog.FileItem.savePlaylist.rawValue,
            action: #selector(AmpXApplicationController.savePlaylist(_:)),
            target: application,
            keyEquivalent: "s",
            modifiers: .command
        )
        menu.addItem(
            titled: AmpXMenuCatalog.FileItem.exportForRekordbox.rawValue,
            action: #selector(AmpXApplicationController.exportPlaylistForRekordbox(_:)),
            target: application
        )
    }

    @MainActor
    private static func makeEditMenu(application: AmpXApplicationController) -> NSMenuItem {
        let menu = NSMenu(title: "Edit")
        // Nil targets: the focused text box or, for Select All, the focused list handles them.
        for (title, action, key) in [
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSResponder.selectAll(_:)), "a"),
        ] {
            menu.addItem(NSMenuItem(title: title, action: action, keyEquivalent: key))
        }
        menu.addItem(.separator())
        menu.addItem(
            titled: "Find in Library",
            action: #selector(AmpXApplicationController.findInLibrary(_:)),
            target: application,
            keyEquivalent: "f",
            modifiers: .command
        )
        return self.titled("Edit", submenu: menu)
    }

    @MainActor
    private static func makePlaybackMenu(application: AmpXApplicationController) -> NSMenuItem {
        let menu = NSMenu(title: "Playback")
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.playPause.rawValue,
            action: #selector(AmpXApplicationController.togglePlayPause(_:)),
            target: application,
            keyEquivalent: " "
        )
        self.appendTransportItems(to: menu, application: application)
        menu.addItem(.separator())
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.volumeUp.rawValue,
            action: #selector(AmpXApplicationController.volumeUp(_:)),
            target: application,
            keyEquivalent: AmpXMenuCatalog.Key.up
        )
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.volumeDown.rawValue,
            action: #selector(AmpXApplicationController.volumeDown(_:)),
            target: application,
            keyEquivalent: AmpXMenuCatalog.Key.down
        )
        menu.addItem(.separator())
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.shuffle.rawValue,
            action: #selector(AmpXApplicationController.toggleShuffle(_:)),
            target: application,
            keyEquivalent: "s"
        )
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.repeat.rawValue,
            action: #selector(AmpXApplicationController.toggleRepeat(_:)),
            target: application,
            keyEquivalent: "r"
        )
        menu.addItem(.separator())
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.lights.rawValue,
            action: #selector(AmpXApplicationController.toggleLights(_:)),
            target: application
        )
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.followRekordbox.rawValue,
            action: #selector(AmpXApplicationController.toggleFollowRekordbox(_:)),
            target: application
        )
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.normalizeVolume.rawValue,
            action: #selector(AmpXApplicationController.toggleVolumeNormalization(_:)),
            target: application
        )
        return self.titled("Playback", submenu: menu)
    }

    @MainActor
    private static func appendTransportItems(to menu: NSMenu, application: AmpXApplicationController) {
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.play.rawValue,
            action: #selector(AmpXApplicationController.play(_:)),
            target: application,
            keyEquivalent: "x"
        )
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.pause.rawValue,
            action: #selector(AmpXApplicationController.pause(_:)),
            target: application,
            keyEquivalent: "c"
        )
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.stop.rawValue,
            action: #selector(AmpXApplicationController.stopPlayback(_:)),
            target: application,
            keyEquivalent: "v"
        )
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.previous.rawValue,
            action: #selector(AmpXApplicationController.previousTrack(_:)),
            target: application,
            keyEquivalent: "z"
        )
        menu.addItem(
            titled: AmpXMenuCatalog.PlaybackItem.next.rawValue,
            action: #selector(AmpXApplicationController.nextTrack(_:)),
            target: application,
            keyEquivalent: "b"
        )
    }

    /// Mixing: the settings as radio groups under section headers, then the rehearsal and its marks.
    @MainActor
    private static func makeAutomixMenu(application: AmpXApplicationController) -> NSMenuItem {
        typealias Item = AmpXMenuCatalog.AutomixItem
        typealias Option = AmpXMenuCatalog.AutomixOption
        typealias App = AmpXApplicationController
        let menu = NSMenu(title: "Automix")
        func add(_ item: Item, _ action: Selector, key: String = "") {
            menu.addItem(titled: item.rawValue, action: action, target: application, keyEquivalent: key)
        }
        func group(_ group: Option.Group, _ choices: [(String, Any)], _ action: Selector) {
            menu.addItem(.sectionHeader(title: group.rawValue))
            for (title, value) in choices {
                menu.addItem(titled: title, action: action, target: application)
                menu.items.last?.representedObject = value
            }
        }
        add(.enabled, #selector(App.toggleAutomix(_:)))
        add(.mixNow, #selector(App.mixNow(_:)))
        menu.addItem(.separator())
        group(.blend, AutomixSettings.blendChoices.map { (Option.bars($0), $0) }, #selector(App.chooseAutomixBlend(_:)))
        group(.transition, TransitionStyle.allCases.map { (Option.title($0), $0.rawValue) }, #selector(App.chooseAutomixTransition(_:)))
        menu.addItem(.separator())
        add(.continuation, #selector(App.toggleAutomixContinuation(_:)))
        menu.addItem(.separator())
        add(.rehearseTransitions, #selector(App.toggleRehearseTransitions(_:)))
        add(.rehearseMarkedOnly, #selector(App.toggleRehearseMarkedOnly(_:)))
        // `AmpXKeyRouter` handles G and R; outside a rehearsal R is Repeat.
        add(.markGood, #selector(App.markPairGood(_:)), key: "g")
        add(.markPractise, #selector(App.markPairToPractise(_:)), key: "r")
        return self.titled("Automix", submenu: menu)
    }

    @MainActor
    private static func makeViewMenu(application: AmpXApplicationController) -> NSMenuItem {
        let menu = NSMenu(title: "View")
        self.appendWindowItems(to: menu, application: application)
        menu.addItem(.separator())
        menu.addItem(
            titled: AmpXMenuCatalog.ViewItem.remainingTime.rawValue,
            action: #selector(AmpXApplicationController.toggleRemainingTime(_:)),
            target: application,
            keyEquivalent: "t",
            modifiers: .command
        )
        return self.titled("View", submenu: menu)
    }

    @MainActor
    private static func appendWindowItems(to menu: NSMenu, application: AmpXApplicationController) {
        menu.addItem(
            titled: AmpXMenuCatalog.ViewPanel.equalizer.rawValue,
            action: #selector(AmpXApplicationController.toggleEqualizer(_:)),
            target: application
        )
        menu.addItem(
            titled: AmpXMenuCatalog.ViewPanel.playlist.rawValue,
            action: #selector(AmpXApplicationController.togglePlaylist(_:)),
            target: application
        )
        menu.addItem(
            titled: AmpXMenuCatalog.ViewPanel.library.rawValue,
            action: #selector(AmpXApplicationController.toggleLibrary(_:)),
            target: application,
            keyEquivalent: "l",
            modifiers: .command
        )
        menu.addItem(
            titled: AmpXMenuCatalog.ViewPanel.automix.rawValue,
            action: #selector(AmpXApplicationController.toggleAutomixWindow(_:)),
            target: application
        )
        menu.addItem(
            titled: AmpXMenuCatalog.ViewPanel.rekordbox.rawValue,
            action: #selector(AmpXApplicationController.toggleRekordboxWindow(_:)),
            target: application
        )
        if application.hosts.isEntheaEnabled {
            menu.addItem(
                titled: AmpXMenuCatalog.ViewPanel.visualizer.rawValue,
                action: #selector(AmpXApplicationController.toggleVisualizer(_:)),
                target: application
            )
        }
    }

    @MainActor
    private static func makeWindowMenu(application: AmpXApplicationController) -> NSMenuItem {
        let menu = NSMenu(title: "Window")
        menu.addItem(
            titled: "Minimize",
            action: #selector(AmpXApplicationController.minimize(_:)),
            target: application,
            keyEquivalent: "m",
            modifiers: .command
        )
        menu.addItem(
            titled: "Collapse",
            action: #selector(AmpXApplicationController.toggleCollapseModule(_:)),
            target: application,
            keyEquivalent: "c",
            modifiers: [.command, .option]
        )
        menu.addItem(
            titled: "Close",
            action: #selector(AmpXApplicationController.closeModuleWindow(_:)),
            target: application,
            keyEquivalent: "w",
            modifiers: .command
        )
        menu.addItem(.separator())
        menu.addItem(
            titled: "Show All Windows",
            action: #selector(AmpXApplicationController.showAllWindows(_:)),
            target: application
        )
        menu.addItem(
            titled: "Bring All to Front",
            action: #selector(NSApplication.arrangeInFront(_:)),
            target: NSApp
        )
        NSApp.windowsMenu = menu
        return self.titled("Window", submenu: menu)
    }

    @MainActor
    private static func makeHelpMenu(application: AmpXApplicationController) -> NSMenuItem {
        let menu = NSMenu(title: "Help")
        self.appendHelpItems(to: menu, application: application)
        NSApp.helpMenu = menu
        return self.titled("Help", submenu: menu)
    }

    @MainActor
    private static func appendHelpItems(to menu: NSMenu, application: AmpXApplicationController) {
        menu.addItem(
            titled: "AmpX Help",
            action: #selector(AmpXApplicationController.showHelp(_:)),
            target: application,
            keyEquivalent: "?",
            modifiers: .command
        )
        menu.addItem(
            titled: "Keyboard Shortcuts",
            action: #selector(AmpXApplicationController.showKeyboardShortcuts(_:)),
            target: application
        )
    }

    private static func fileModifiers(command: Bool, shift: Bool) -> NSEvent.ModifierFlags {
        var modifiers: NSEvent.ModifierFlags = []
        if command {
            modifiers.insert(.command)
        }
        if shift {
            modifiers.insert(.shift)
        }
        return modifiers
    }

    private static func titled(_ title: String, submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }
}

@MainActor
extension NSMenu {
    func addItem(
        titled title: String,
        action: Selector?,
        target: AnyObject?,
        keyEquivalent: String = "",
        modifiers: NSEvent.ModifierFlags = []
    ) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = target
        item.keyEquivalentModifierMask = modifiers
        self.addItem(item)
    }
}
