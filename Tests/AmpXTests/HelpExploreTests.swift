@testable import AmpX
import AppKit
import XCTest

/// Help plan Task 3: the parts worth explaining, found in the live controls.
@MainActor
final class HelpExploreTests: XCTestCase {
    private var player: AudioPlayer!
    private var playlist: PlaylistManager!
    private var samples: HelpSamples!
    private var view: HelpExploreView!
    private var window: NSWindow!

    override func setUp() async throws {
        self.player = AudioPlayer(installRemoteCommands: false, startEngine: false)
        self.playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.samples = HelpSamples(skin: ClassicModernSkin(), audioPlayer: self.player, playlistManager: self.playlist)
        self.view = HelpExploreView(samples: self.samples)
        self.view.frame = HelpContentView.chapterFrame
        self.window = NSWindow(contentRect: HelpContentView.chapterFrame, styleMask: .borderless, backing: .buffered, defer: false)
        self.window.contentView?.addSubview(self.view)
    }

    override func tearDown() async throws {
        self.window = nil
        self.view = nil
        self.samples = nil
        self.playlist = nil
        self.player = nil
    }

    private func check(_ module: AmpXModuleView, _ id: AmpXModuleID, file: StaticString = #filePath, line: UInt = #line) {
        let parts = HelpPart.parts(of: id)
        XCTAssertEqual(Set(parts.map(\.name)).count, parts.count, file: file, line: line)
        for part in parts {
            guard let rect = part.locate(module) else {
                XCTFail("\(id) \(part.name) isn't found", file: file, line: line)
                continue
            }
            XCTAssertTrue(module.bounds.contains(rect), "\(id) \(part.name) \(rect)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(min(rect.width, rect.height), 14, "\(id) \(part.name)", file: file, line: line)
        }
    }

    func testEveryPartIsFoundInItsPicture() {
        XCTAssertEqual(HelpPart.windows, [.player, .equalizer, .playlist, .library, .automix])
        XCTAssertEqual(HelpPart.windows.map { HelpPart.parts(of: $0).count }, [9, 4, 4, 5, 8])
        for id in HelpPart.windows {
            self.check(self.samples.module(id), id)
        }
    }

    /// Parts whose own label says it all are left out.
    func testOnlyPartsWorthExplainingAreListed() {
        XCTAssertEqual(HelpPart.windows.map { HelpPart.parts(of: $0).map(\.name) }, [
            ["Play", "Add files", "Menu", "Balance", "EQ, PL and LIB", "automix", "Clock", "Mini visualizer", "Title bar"],
            ["Bands", "Preamp", "Auto", "Presets"],
            ["Tracks", "Remove", "Misc", "List options"],
            ["Folders", "Tracks", "Add to playlist", "BPM", "Mixes well"],
            ["On", "8, 16 or 32 bars", "Bass Swap or Crossfade", "Auto-add", "The two tracks", "Countdown", "Mix", "Mix now"],
        ])
    }

    func testEveryPartIsFoundInTheRealWindow() throws {
        let hosts = AmpXHostCoordinator(
            state: AmpXModuleState(), skin: ClassicModernSkin(), layoutStore: makeIsolatedLayoutStore(),
            audioPlayer: self.player, playlistManager: self.playlist, entheaEnabled: false, terminate: {}
        )
        defer { hosts.hideAllWindowsForTesting() }
        for id in HelpPart.windows {
            hosts.reopenModule(id)
            let module = try XCTUnwrap(hosts.moduleView(for: id))
            self.check(module, id)
            if id == .playlist {
                module.applyLayout(frame: CGRect(x: 0, y: 0, width: 700, height: 305))
            } else if id == .library {
                module.applyLayout(frame: CGRect(x: 0, y: 0, width: 1300, height: 700))
            }
            self.check(module, id)
        }
    }

    /// Spot checks against the approved picture.
    func testPartsCoverWhatTheyName() throws {
        func rect(_ id: AmpXModuleID, _ name: String) throws -> CGRect {
            let part = try XCTUnwrap(HelpPart.parts(of: id).first { $0.name == name }, name)
            return try XCTUnwrap(part.locate(self.samples.module(id)))
        }
        XCTAssertEqual(try rect(.player, "Play"), CGRect(x: 65, y: 171, width: 44, height: 36))
        XCTAssertEqual(try rect(.player, "EQ, PL and LIB"), CGRect(x: 327, y: 105.5, width: 146, height: 28))
        XCTAssertEqual(try rect(.automix, "8, 16 or 32 bars"), CGRect(x: 76, y: 36, width: 84, height: 25))
        XCTAssertEqual(try rect(.automix, "Mix"), CGRect(x: 132, y: 195, width: 236, height: 46))
        let bands = try rect(.equalizer, "Bands")
        XCTAssertFalse(try rect(.equalizer, "Preamp").intersects(bands))
        XCTAssertEqual(try rect(.library, "Folders").width, 102)
        XCTAssertLessThan(try rect(.player, "Title bar").maxX, 415, "without its keys")
    }

    func testClickingAPartShowsItsTextAndKeys() throws {
        XCTAssertEqual(self.view.selected.window, .player)
        XCTAssertEqual(self.view.selected.part, 0)
        let spot = try XCTUnwrap(self.view.spots.first { $0.accessibilityLabel() == "Add files" })
        let container = try XCTUnwrap(self.view.superview)
        let point = container.convert(CGPoint(x: spot.bounds.midX, y: spot.bounds.midY), from: spot)
        XCTAssertTrue(self.view.hitTest(point) === spot)
        XCTAssertTrue(spot.accessibilityPerformPress())
        XCTAssertEqual(self.view.selected.part, 1)
        XCTAssertEqual(self.view.title.stringValue, "Add files")
        XCTAssertEqual(
            self.view.text.stringValue, "Chooses music to add to the Playlist. Hold ⇧ with the key to add a whole folder."
        )
        XCTAssertEqual(self.view.caps.keys, ["L"])
        XCTAssertEqual(self.view.count.stringValue, "2 of 9")
    }

    /// The clock lies inside the mini visualizer's area.
    func testTheSmallerOfTwoPartsWins() throws {
        let clock = try XCTUnwrap(self.view.spots.first { $0.accessibilityLabel() == "Clock" })
        let point = try XCTUnwrap(self.view.superview?.convert(CGPoint(x: clock.bounds.midX, y: clock.bounds.midY), from: clock))
        XCTAssertTrue(self.view.hitTest(point) === clock)
    }

    private func press(_ code: UInt16) throws -> Bool {
        try self.view.handleKey(XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
        )))
    }

    func testArrowsAndNextWalkTheParts() throws {
        XCTAssertTrue(try self.press(123))
        XCTAssertEqual(self.view.selected.part, 8)
        XCTAssertTrue(try self.press(124))
        XCTAssertEqual(self.view.selected.part, 0)
        XCTAssertTrue(try self.press(125))
        XCTAssertEqual(self.view.selected.part, 1)
        XCTAssertTrue(try self.press(126))
        self.view.previousKey.action?()
        XCTAssertEqual(self.view.selected.part, 8)
        self.view.nextKey.action?()
        XCTAssertEqual(self.view.selected.part, 0)
        XCTAssertFalse(try self.press(11))
    }

    /// With the focus on a part, the arrows take it along.
    func testFocusFollowsTheArrows() throws {
        self.window.makeFirstResponder(self.view.spots[0])
        _ = try self.press(124)
        XCTAssertTrue(self.window.firstResponder === self.view.spots[1])
        XCTAssertTrue(self.view.focusViews.contains { $0 === self.view.spots[1] })
        XCTAssertFalse(self.view.focusViews.contains { $0 === self.view.spots[0] })
    }

    func testWindowKeysSwitchThePicture() {
        self.view.windowKeys[3].action?()
        XCTAssertEqual(self.view.selected.window, .library)
        XCTAssertEqual(self.view.title.stringValue, "Folders")
        XCTAssertEqual(self.view.spots.count, 5)
        XCTAssertEqual(self.view.windowKeys.map(\.isActive), [false, false, false, true, false])
        XCTAssertEqual(self.view.windowKeys.map { $0.isAccessibilitySelected() }, [false, false, false, true, false])
    }

    func testLongestTextFits() {
        for id in HelpPart.windows {
            for index in HelpPart.parts(of: id).indices {
                self.view.show(id, part: index)
                let name = "\(id) \(self.view.title.stringValue)"
                XCTAssertLessThanOrEqual(self.view.text.frame.maxY, HelpContentView.chapterFrame.height - 6, name)
                XCTAssertLessThan(self.view.text.frame.maxX, self.view.previousKey.frame.minX, name)
                XCTAssertLessThan(self.view.title.frame.maxX, self.view.caps.frame.minX, name)
            }
        }
    }

    func testVoiceOverReadsEachPart() {
        XCTAssertEqual(self.view.spots.count, 9)
        for (spot, part) in zip(self.view.spots, HelpPart.parts(of: .player)) {
            XCTAssertEqual(spot.accessibilityRole(), .button)
            XCTAssertEqual(spot.accessibilityLabel(), part.name)
            XCTAssertTrue(spot.accessibilityHelp()?.hasPrefix(part.text) ?? false)
        }
        XCTAssertEqual(self.view.spots.map { $0.isAccessibilitySelected() }.filter(\.self).count, 1)
    }
}
