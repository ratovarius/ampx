@testable import AmpX
import AppKit
import XCTest

/// Help plan Task 5: the keyboard to try, and a table of keys that can't drift from the app.
@MainActor
final class HelpKeyboardTests: XCTestCase {
    private typealias Shortcut = HelpShortcut

    private var application: AmpXApplicationController!
    private var playlist: HelpSpyPlaylist!

    override func setUp() async throws {
        let player = AudioPlayer(installRemoteCommands: false)
        self.playlist = HelpSpyPlaylist(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        let hosts = AmpXHostCoordinator(
            state: AmpXModuleState(), skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: player, playlistManager: self.playlist, entheaEnabled: false, terminate: {}
        )
        self.application = AmpXApplicationController(audioPlayer: player, playlistManager: self.playlist, hosts: hosts)
    }

    override func tearDown() async throws {
        self.application.helpWindow?.close()
        self.application.hosts.hideAllWindowsForTesting()
    }

    private func openKeyboard() throws -> (content: HelpContentView, view: HelpKeyboardView) {
        self.application.showKeyboardShortcuts(nil)
        let content = try XCTUnwrap(self.application.helpWindow?.content)
        return try (content, XCTUnwrap(content.chapterView as? HelpKeyboardView))
    }

    private func event(_ code: UInt16, _ characters: String = "", _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
    }

    private func rows(_ view: HelpKeyboardView) -> [String] {
        view.uses.map { "\($0.shortcut.scope.title) \($0.shortcut.action)\($0.isLit ? " *" : "")" }
    }

    // MARK: - The table

    func testTableMatchesTheApp() throws {
        let menuKeys = self.menuKeys()
        for shortcut in Shortcut.all where shortcut.scope != .decks {
            let event = try self.event(shortcut.keyCode, "", shortcut.modifiers)
            var context = AmpXFocusContext()
            switch shortcut.scope {
            case .playlist:
                context.module = .playlist
                XCTAssertEqual(AmpXKeyRouter.route(event: event, context: context), .playlist, shortcut.action)
            case .library:
                context.module = .library
                XCTAssertEqual(AmpXKeyRouter.route(event: event, context: context), .library, shortcut.action)
            case .rehearsal where [5, 15].contains(shortcut.keyCode):
                let mark: PairMark = shortcut.keyCode == 5 ? .good : .practise
                XCTAssertEqual(AmpXKeyRouter.rehearsalMark(for: event, context: context), mark)
            default:
                let works = AmpXKeyRouter.route(event: event, context: context) == .global
                    || AmpXKeyRouter.moduleCommand(for: event) != nil || AmpXKeyRouter.playerCommand(for: event) != nil
                    || menuKeys.contains(self.name(shortcut.keyCode, shortcut.modifiers))
                XCTAssertTrue(works, shortcut.action)
            }
        }
        let decks = Shortcut.all.filter { $0.scope == .decks }.map(\.keyCode)
        XCTAssertEqual(decks.count, Set(decks).count)
        XCTAssertEqual(Set(decks), Set(DecksKeyMap.bindings.map(\.keyCode) + [56, 58]))

        let table = Set(Shortcut.all.map { self.name($0.keyCode, $0.modifiers) })
        XCTAssertGreaterThan(menuKeys.count, 20)
        XCTAssertEqual(menuKeys.subtracting(table), [])
        XCTAssertEqual(Shortcut.Scope.allCases.map { scope in Shortcut.all.count { $0.scope == scope } }, [25, 15, 5, 4, 42])
    }

    /// A key's name with its modifiers, such as `⇧⌘L`.
    private func name(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags) -> String {
        let label = HelpKeyboardKey.rows.joined().first { $0.keyCode == keyCode }?.label ?? "?"
        return Shortcut.symbols(modifiers).joined() + label
    }

    /// Every AmpX item with a key in the main menu; not the text commands, Hide and Quit.
    private func menuKeys() -> Set<String> {
        func items(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
        }
        let system = [
            #selector(NSText.cut(_:)), #selector(NSText.copy(_:)), #selector(NSText.paste(_:)), #selector(NSResponder.selectAll(_:)),
            #selector(NSApplication.hide(_:)), #selector(NSApplication.hideOtherApplications(_:)), #selector(NSApplication.terminate(_:)),
        ]
        let labels = [" ": "Space", AmpXMenuCatalog.Key.up: "↑", AmpXMenuCatalog.Key.down: "↓"]
        let own = items(AmpXMenuBuilder.makeMainMenu(application: self.application)).filter { item in
            !item.keyEquivalent.isEmpty && !system.contains { $0 == item.action }
        }
        return Set(own.map { item in
            if item.keyEquivalent == "?" {
                return "⇧⌘/"
            }
            let modifiers = Shortcut.symbols(item.keyEquivalentModifierMask).joined()
            return modifiers + (labels[item.keyEquivalent] ?? item.keyEquivalent.uppercased())
        })
    }

    func testEveryShortcutIsOnTheDrawnKeyboard() throws {
        let view = try self.openKeyboard().view
        XCTAssertEqual(HelpKeyboardKey.rows.map(\.count), [14, 14, 13, 12, 11])
        let codes = HelpKeyboardKey.rows.joined().map(\.keyCode)
        XCTAssertEqual(Set(codes).count, codes.count)
        for shortcut in Shortcut.all {
            let key = try XCTUnwrap(view.keyViews.first { $0.key.keyCode == shortcut.keyCode }, shortcut.action)
            key.shortcut = shortcut
            XCTAssertLessThan(key.shortLabelMaxX, key.bounds.maxX, shortcut.action)
        }
        XCTAssertEqual(view.keyViews.last?.frame.maxX ?? 0, 758, accuracy: 0.5)
    }

    // MARK: - Trying keys

    func testPressingLightsTheKeyAndListsEveryUse() throws {
        let (content, view) = try self.openKeyboard()
        XCTAssertEqual(view.keyCode, 7)
        XCTAssertEqual(self.rows(view), ["ANYWHERE Play, or start the track again *", "DECKS Deck 1: play or pause"])

        XCTAssertTrue(try content.performKeyEquivalent(with: self.event(11, "b")))
        XCTAssertEqual(view.keyCode, 11)
        XCTAssertEqual(self.rows(view), ["ANYWHERE Next track *", "REHEARSAL Next pair"])
        XCTAssertEqual(view.keyViews.filter(\.isChosen).map(\.key.label), ["B"])
        XCTAssertEqual(view.keyViews.first { $0.key.label == "B" }?.accessibilityLabel(), "B, Next track")

        view.press(55)
        XCTAssertEqual(view.modifiers, .command)
        XCTAssertTrue(try content.performKeyEquivalent(with: self.event(37, "l")))
        XCTAssertEqual(self.rows(view).filter { $0.hasSuffix("*") }, ["ANYWHERE Show or hide the Library *"])
        XCTAssertEqual(self.rows(view).count, 4)
        view.press(54)
        XCTAssertEqual(view.modifiers, [])

        view.scopeKeys[1].action?()
        XCTAssertEqual(view.scope, .playlist)
        XCTAssertTrue(view.scopeKeys[1].isActive)
        XCTAssertEqual(view.scopeKeys.map { $0.isAccessibilitySelected() }, [false, true, false, false, false])
        view.press(3)
        XCTAssertEqual(self.rows(view), ["DECKS Deck 1: volume up", "ANYWHERE Find in the Library"])
        view.press(5)
        view.press(45)
        view.press(63)
        XCTAssertEqual(view.uses.count, 0)
        XCTAssertEqual(view.nothing.isHidden, false)
        XCTAssertNil(self.application.audioPlayer.testing_lastTransportAction)
    }

    func testHeldModifiersShowAndGo() throws {
        let (content, view) = try self.openKeyboard()
        func hold(_ flags: NSEvent.ModifierFlags) throws {
            try content.flagsChanged(with: XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55
            )))
        }
        try hold([.command, .shift])
        XCTAssertEqual(view.modifiers, [.command, .shift])
        XCTAssertEqual(view.keyViews.filter(\.isHeld).map(\.key.label), ["⇧", "⇧", "⌘", "⌘"])
        try hold([])
        XCTAssertEqual(view.modifiers, [])

        try hold(.command)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: self.application.helpWindow?.window)
        XCTAssertEqual(view.modifiers, [], "⌘ was let go in another app")

        view.scopeKeys[4].action?()
        try hold(.shift)
        XCTAssertEqual(self.rows(view), ["DECKS The console’s SHIFT *"])
        XCTAssertNotNil(view.keyViews.first { $0.key.label == "Z" }?.shortcut, "SHIFT changes no key")
    }

    /// After a click nothing in Help has the focus.
    func testHeldModifiersArriveWithoutAFocus() throws {
        let (_, view) = try self.openKeyboard()
        let window = try XCTUnwrap(self.application.helpWindow?.window)
        window.makeFirstResponder(nil)
        try window.firstResponder?.flagsChanged(with: XCTUnwrap(NSEvent.keyEvent(
            with: .flagsChanged, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55
        )))
        XCTAssertEqual(view.modifiers, .command)
    }

    func testCommandKeysOnlyLightUp() throws {
        let (content, view) = try self.openKeyboard()
        for (code, characters) in [(UInt16(37), "l"), (1, "s"), (2, "d")] {
            XCTAssertTrue(try content.performKeyEquivalent(with: self.event(code, characters, .command)), characters)
            XCTAssertEqual(view.keyCode, code)
        }
        XCTAssertTrue(try content.performKeyEquivalent(with: self.event(8, "c", [.command, .option])))
        for (code, characters) in [(UInt16(13), "w"), (46, "m"), (12, "q"), (4, "h"), (44, "?"), (50, "`")] {
            XCTAssertFalse(try content.performKeyEquivalent(with: self.event(code, characters, .command)), characters)
        }
        XCTAssertFalse(try content.performKeyEquivalent(with: self.event(27, "?", [.command, .shift])), "⌘? on a Spanish keyboard")
        XCTAssertTrue(self.application.hosts.state.closed.contains(.library))
        XCTAssertNil(self.application.decksWindow)
    }

    func testTheKeyboardIsNoTrap() throws {
        let (content, view) = try self.openKeyboard()
        let window = try XCTUnwrap(self.application.helpWindow?.window)
        XCTAssertTrue(window.firstResponder === view.board)
        XCTAssertTrue(try content.performKeyEquivalent(with: self.event(49, " ")))
        XCTAssertEqual(view.keyCode, 49)
        XCTAssertTrue(try content.performKeyEquivalent(with: self.event(48, "\t")))
        XCTAssertEqual(view.keyCode, 48)
        XCTAssertTrue(window.firstResponder === view.scopeKeys[0])

        XCTAssertTrue(try content.performKeyEquivalent(with: self.event(48, "\t")))
        XCTAssertTrue(try content.performKeyEquivalent(with: self.event(36, "\r")))
        XCTAssertEqual(view.scope, .playlist)
        XCTAssertEqual(view.keyCode, 48, "there Return is for the key in focus")
        XCTAssertTrue(try content.performKeyEquivalent(with: self.event(53)))
        XCTAssertNil(self.application.helpWindow)
    }

    func testKeysOffThePictureDoNothing() throws {
        let (content, view) = try self.openKeyboard()
        for code in [UInt16(96), 10, 76] {
            XCTAssertTrue(try content.performKeyEquivalent(with: self.event(code)))
            XCTAssertEqual(view.keyCode, 7)
        }
    }

    func testKeyboardShortcutsOpensThisChapter() throws {
        let content = try self.openKeyboard().content
        XCTAssertEqual(content.chapter, .keyboard)
        content.show(.problems)
        self.application.showKeyboardShortcuts(nil)
        XCTAssertEqual(content.chapter, .keyboard)
    }

    func testTheLongestListFits() throws {
        let view = try self.openKeyboard().view
        for key in HelpKeyboardKey.rows.joined() where Shortcut.modifier(key.keyCode) == nil {
            view.press(key.keyCode)
            for text in view.subviews where text is HelpText || text is HelpKeyCaps {
                XCTAssertLessThanOrEqual(text.frame.maxY, view.bounds.maxY - 6, key.label)
                XCTAssertLessThanOrEqual(text.frame.maxX, view.bounds.maxX - 8, key.label)
            }
        }
    }
}
