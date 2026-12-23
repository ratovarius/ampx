@testable import AmpX
import AppKit
import Combine
import XCTest

/// First-use spec § Step 2 "The window" and "Keys while Help is in front".
@MainActor
final class HelpWindowTests: XCTestCase {
    private var application: AmpXApplicationController!
    private var player: AudioPlayer!
    private var playlistPlayer: MockAudioPlayer!
    private var playlist: HelpSpyPlaylist!
    private var terminations = 0

    override func setUp() async throws {
        self.player = AudioPlayer(installRemoteCommands: false)
        self.playlistPlayer = MockAudioPlayer()
        self.playlist = HelpSpyPlaylist(
            audioPlayer: self.playlistPlayer, restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.terminations = 0
        let hosts = AmpXHostCoordinator(
            state: AmpXModuleState(), skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: self.player, playlistManager: self.playlist, entheaEnabled: false,
            terminate: { [weak self] in self?.terminations += 1 }
        )
        self.application = AmpXApplicationController(audioPlayer: self.player, playlistManager: self.playlist, hosts: hosts)
    }

    override func tearDown() async throws {
        self.application.helpWindow?.close()
        self.application.hosts.hideAllWindowsForTesting()
    }

    private func openHelp() throws -> HelpWindowController {
        self.application.showHelp(nil)
        return try XCTUnwrap(self.application.helpWindow)
    }

    private func key(_ code: UInt16, _ characters: String = "", flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
    }

    // MARK: - Opening and closing

    func testOpensAtStartHereAndReopensAtTheOpenChapter() throws {
        let help = try self.openHelp()
        XCTAssertEqual(help.window?.isVisible, true)
        XCTAssertEqual(help.content.chapter, .start)
        help.show(.problems)
        self.application.showHelp(nil)
        XCTAssertTrue(self.application.helpWindow === help)
        XCTAssertEqual(help.content.chapter, .problems)

        help.close()
        XCTAssertNil(self.application.helpWindow)
        XCTAssertEqual(try self.openHelp().content.chapter, .start)
    }

    func testEscapeAndCommandWCloseHelpOnly() throws {
        var help = try self.openHelp()
        XCTAssertTrue(try help.content.performKeyEquivalent(with: self.key(53)))
        XCTAssertNil(self.application.helpWindow)
        XCTAssertEqual(help.window?.isVisible, false)

        help = try self.openHelp()
        try self.application.hosts.close(XCTUnwrap(help.window))
        XCTAssertNil(self.application.helpWindow)
        XCTAssertEqual(self.terminations, 0)
    }

    func testASavedPlaceOffEveryScreenIsCentred() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 870)
        let away = CGRect(x: 90000, y: 90000, width: 1000, height: 652)
        XCTAssertEqual(HelpWindowController.placed(away, on: [screen]), CGRect(x: 220, y: 109, width: 1000, height: 652))
        let titleBarAbove = CGRect(x: 100, y: 860, width: 1000, height: 652)
        XCTAssertTrue(screen.contains(HelpWindowController.placed(titleBarAbove, on: [screen])))
        let fine = CGRect(x: -200, y: 100, width: 1000, height: 652)
        XCTAssertEqual(HelpWindowController.placed(fine, on: [screen]), fine)
        let second = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
        let onSecond = CGRect(x: 2000, y: 100, width: 1000, height: 652)
        XCTAssertEqual(HelpWindowController.placed(onSecond, on: [screen, second]), onSecond)
    }

    func testMinimizeActsOnHelpAndCollapseIsOff() throws {
        let help = try self.openHelp()
        let window = HelpKeyWindow()
        help.window = window
        let collapse = NSMenuItem(title: "", action: #selector(AmpXApplicationController.toggleCollapseModule(_:)), keyEquivalent: "")
        XCTAssertFalse(self.application.validateMenuItem(collapse))
        let minimize = NSMenuItem(title: "", action: #selector(AmpXApplicationController.minimize(_:)), keyEquivalent: "")
        XCTAssertTrue(self.application.validateMenuItem(minimize))
        self.application.minimize(nil)
        XCTAssertEqual(window.miniaturizeCount, 1)
        XCTAssertEqual(self.application.hosts.window(for: .player)?.isMiniaturized ?? false, false)
    }

    // MARK: - Keys

    /// Space, X, C, V, Z, B, S, R, L, G, the arrows and ⇧L, also while a rehearsal is on.
    func testPlainKeysNeverReachThePlayer() throws {
        let help = try self.openHelp()
        help.show(.problems)
        XCTAssertTrue(AmpXKeyRouter.yieldsKeys(to: help.window))
        let codes: [UInt16] = [7, 8, 9, 6, 11, 1, 15, 37, 5, 123, 124, 125, 126, 49]
        for code in codes {
            let event = try self.key(code)
            XCTAssertNotNil(AmpXKeyRouter.handle(
                event, window: help.window, audioPlayer: self.player, playlistManager: self.playlist, entheaTheater: nil,
                moduleCommandHandler: { _ in XCTFail("module command") }
            ))
            XCTAssertTrue(help.content.performKeyEquivalent(with: event), "\(code) is left for the menu")
        }
        XCTAssertTrue(try help.content.performKeyEquivalent(with: self.key(37, "L", flags: .shift)))
        XCTAssertTrue(try help.content.performKeyEquivalent(with: self.key(20, "3", flags: .option)))

        XCTAssertNil(self.player.testing_lastTransportAction)
        XCTAssertEqual(self.playlist.pickerCount, 0)
        XCTAssertFalse(self.playlist.shuffleEnabled || self.playlist.repeatEnabled)
        XCTAssertEqual(self.playlistPlayer.playCallCount, 0)
        XCTAssertEqual(help.content.chapter, .problems)
    }

    func testCommandKeysStillReachTheMenu() throws {
        let help = try self.openHelp()
        XCTAssertFalse(try help.content.performKeyEquivalent(with: self.key(37, "l", flags: .command)))
        XCTAssertFalse(try help.content.performKeyEquivalent(with: self.key(13, "w", flags: .command)))
    }

    func testReturnAndSpacePressTheFocusedKey() throws {
        let help = try self.openHelp()
        for (chapter, code) in [(HelpChapter.problems, UInt16(36)), (.djs, 49)] {
            help.window?.makeFirstResponder(help.content.chapterKeys[chapter.rawValue])
            XCTAssertTrue(try help.content.performKeyEquivalent(with: self.key(code)))
            XCTAssertEqual(help.content.chapter, chapter)
        }
    }

    func testTabWalksEveryKeyAndComesBack() throws {
        let help = try self.openHelp()
        let order = help.content.focusOrder
        XCTAssertGreaterThanOrEqual(order.count, HelpChapter.allCases.count + 1)
        XCTAssertTrue(order.contains(help.content.closeKey))
        help.window?.makeFirstResponder(order[0])
        for index in 1 ... order.count {
            XCTAssertTrue(try help.content.performKeyEquivalent(with: self.key(48, "\t")))
            XCTAssertTrue(help.window?.firstResponder === order[index % order.count])
        }
        XCTAssertTrue(try help.content.performKeyEquivalent(with: self.key(48, "\t", flags: .shift)))
        XCTAssertTrue(help.window?.firstResponder === order.last)
    }

    // MARK: - Chapters

    func testOneChapterIsActiveAtATime() throws {
        let help = try self.openHelp()
        for chapter in HelpChapter.allCases {
            help.content.chapterKeys[chapter.rawValue].action?()
            XCTAssertEqual(help.content.chapter, chapter)
            XCTAssertEqual(help.content.chapterKeys.map(\.isActive), HelpChapter.allCases.map { $0 == chapter })
            XCTAssertEqual(help.content.subviews.count { $0 is HelpChapterView }, 1)
            XCTAssertTrue(help.content.chapterView.isRunning)
        }
        let last = help.content.chapterView
        help.close()
        XCTAssertFalse(last.isRunning)
    }

    /// Help holds five sample windows and their made-up music: nothing of it may stay once it has closed.
    func testClosingFreesEverything() throws {
        var parts: [(name: String, object: () -> AnyObject?)] = []
        func watch(_ name: String, _ object: AnyObject?) {
            XCTAssertNotNil(object, name)
            parts.append((name, { [weak object] in object }))
        }
        try autoreleasepool {
            let help = try self.openHelp()
            watch("window controller", help)
            watch("window", help.window)
            watch("content", help.content)
            for chapter in HelpChapter.allCases {
                help.show(chapter)
                watch("\(chapter)", help.content.chapterView)
            }
            help.show(.start)
            let start = try XCTUnwrap(help.content.chapterView as? HelpStartView)
            for step in 0 ... 2 {
                start.show(step: step)
                watch("step \(step)", start.picture)
            }
            help.show(.explore)
            let explore = try XCTUnwrap(help.content.chapterView as? HelpExploreView)
            for id in HelpPart.windows {
                explore.show(id, part: 0)
                watch("\(id) picture", explore.subviews.compactMap { $0 as? HelpStageView }.first?.module)
            }
            explore.showMeKey.action?()
            help.show(.automix)
            watch("ticker", (help.content.chapterView as? HelpAutomixView)?.ticker)
            help.close()
        }
        waitForMainQueue(until: { parts.allSatisfy { $0.object() == nil } })
        for part in parts {
            XCTAssertNil(part.object(), part.name)
        }
    }

    func testTheLabelsFitTheirKeys() throws {
        for key in try self.openHelp().content.chapterKeys {
            XCTAssertLessThan(key.labelRect.maxX, key.bounds.maxX - 8, key.label ?? "")
        }
    }
}

/// The test app never becomes active, so no window of its is key.
private final class HelpKeyWindow: NSWindow {
    private(set) var miniaturizeCount = 0

    override var isKeyWindow: Bool {
        true
    }

    override func miniaturize(_: Any?) {
        self.miniaturizeCount += 1
    }
}

/// A playlist that counts the file panels it would have opened.
@MainActor
final class HelpSpyPlaylist: PlaylistManager {
    private(set) var pickerCount = 0

    override func showFilePicker() {
        self.pickerCount += 1
    }

    override func showFolderPicker() {
        self.pickerCount += 1
    }
}
