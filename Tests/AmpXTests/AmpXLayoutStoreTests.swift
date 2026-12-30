@testable import AmpX
import XCTest

@MainActor
final class AmpXLayoutStoreTests: XCTestCase {
    private let screen = AmpXTestScreen.standard

    private func isolatedDefaults() -> (UserDefaults, String) {
        let name = "AmpXLayoutStoreTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func cleanup(_ name: String) {
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
    }

    private func store(_ defaults: UserDefaults) -> AmpXLayoutStore {
        AmpXLayoutStore(defaults: defaults, screen: self.screen)
    }

    func testOnlyLegacyAlignedStackClosesTwoPointGap() throws {
        let (defaults, name) = self.isolatedDefaults()
        defer { self.cleanup(name) }
        let store = self.store(defaults)
        let original = AmpXLayoutStore.defaultLayout(for: self.screen)
        for (dx, gap, oldEQ) in [(0, 2, false), (0, 2, true), (8, 2, false), (0, 6, false)] {
            var layout = original
            layout.frames[.playlist] = layout.frames[.playlist]?.offsetBy(dx: CGFloat(dx), dy: -CGFloat(gap))
            if oldEQ {
                layout.frames[.equalizer]?.origin.y -= 2
                layout.frames[.equalizer]?.size.height += 2
            }
            store.save(layout)
            XCTAssertEqual(store.load().frames[.playlist], layout.frames[.playlist])
            let key = AmpXLayoutStore.storageKey
            let data = try XCTUnwrap(defaults.data(forKey: key))
            var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            legacy.removeValue(forKey: "stackGeometryVersion")
            try defaults.set(JSONSerialization.data(withJSONObject: legacy), forKey: key)
            let expected = dx == 0 && gap == 2 ? original : layout
            let restored = store.load()
            XCTAssertEqual(restored.frames[.equalizer], expected.frames[.equalizer])
            XCTAssertEqual(restored.frames[.playlist], expected.frames[.playlist])
        }
    }

    func testRoundTripPersistsAllFrames() {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        var layout = AmpXLayoutStore.defaultLayout(for: self.screen)
        layout.frames[.equalizer] = CGRect(x: 900, y: 300, width: 490, height: 200)
        layout.state.setCollapsed(.playlist, true)
        layout.state.reopen(.enthea)
        layout.playlistWidth = 600
        self.store(defaults).save(layout)

        XCTAssertEqual(self.store(defaults).load(), layout)
    }

    func testDefaultLayoutUsesDefaultFramesAtDefaultAnchor() {
        let layout = AmpXLayoutStore.defaultLayout(for: self.screen)
        let expected = AmpXLayout.defaultFrames(
            state: layout.state,
            playlistViewportHeight: layout.playlistViewportHeight,
            playlistWidth: layout.playlistWidth,
            anchorTopLeft: AmpXLayout.defaultAnchor(visibleFrame: self.screen.visibleFrame),
            visibleFrame: self.screen.visibleFrame
        )
        XCTAssertEqual(layout.frames, expected)
        XCTAssertEqual(layout.state, AmpXModuleState())
    }

    func testMissingFramesFallBackToDefaults() {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        let json = """
        {"version": 2, "collapsed": [], "closed": ["enthea"],
         "frames": {"player": {"x": 300, "y": 800, "width": 490, "height": 223.5}},
         "playlistViewportHeight": 180, "playlistWidth": 490}
        """
        defaults.set(Data(json.utf8), forKey: AmpXLayoutStore.storageKey)

        let loaded = self.store(defaults).load()
        let expected = AmpXLayout.defaultFrames(
            state: loaded.state,
            playlistViewportHeight: 180,
            playlistWidth: 490,
            anchorTopLeft: CGPoint(x: 300, y: 1023.5)
        )
        XCTAssertEqual(loaded.frames[.player], CGRect(x: 300, y: 800, width: 490, height: 223.5))
        XCTAssertEqual(loaded.frames[.equalizer], expected[.equalizer])
        XCTAssertEqual(loaded.frames[.playlist], expected[.playlist])
        XCTAssertEqual(loaded.frames[.enthea], expected[.enthea])
    }

    func testOffscreenFramesAreClampedOnLoad() throws {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        var layout = AmpXLayoutStore.defaultLayout(for: self.screen)
        layout.frames[.equalizer] = CGRect(x: 5000, y: -900, width: 490, height: 200)
        self.store(defaults).save(layout)

        let frame = try XCTUnwrap(self.store(defaults).load().frames[.equalizer])
        XCTAssertTrue(self.screen.visibleFrame.contains(frame), "\(frame)")
    }

    func testDockedClusterIsClampedAsOneAndStaysDocked() throws {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        let visible = self.screen.visibleFrame
        var layout = AmpXLayoutStore.defaultLayout(for: self.screen)
        let player = try XCTUnwrap(layout.frames[.player])
        let enthea = try XCTUnwrap(layout.frames[.enthea])
        // Player near the right edge with ENTHEA flush to its right, hanging off screen.
        let shift = visible.maxX - player.maxX - 20
        for (id, frame) in layout.frames {
            layout.frames[id] = frame.offsetBy(dx: shift, dy: 0)
        }
        XCTAssertGreaterThan(enthea.offsetBy(dx: shift, dy: 0).maxX, visible.maxX)
        self.store(defaults).save(layout)

        let loaded = self.store(defaults).load()
        let loadedPlayer = try XCTUnwrap(loaded.frames[.player])
        let loadedEnthea = try XCTUnwrap(loaded.frames[.enthea])
        XCTAssertEqual(loadedEnthea.minX, loadedPlayer.maxX)
        XCTAssertEqual(loadedEnthea.maxY, loadedPlayer.maxY)
        XCTAssertLessThanOrEqual(loadedEnthea.maxX, visible.maxX)
        XCTAssertEqual(loaded.frames[.equalizer]?.minX, loadedPlayer.minX)
    }

    func testOversizedPlaylistPreferencesAreBoundedToScreen() {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        var layout = AmpXLayoutStore.defaultLayout(for: self.screen)
        layout.playlistWidth = 20000
        layout.playlistViewportHeight = 20000
        self.store(defaults).save(layout)

        let loaded = self.store(defaults).load()
        let size = AmpXLayout.moduleSize(
            .playlist,
            state: loaded.state,
            playlistViewportHeight: loaded.playlistViewportHeight,
            playlistWidth: loaded.playlistWidth
        )
        XCTAssertLessThanOrEqual(size.width, self.screen.visibleFrame.width)
        XCTAssertLessThanOrEqual(size.height, self.screen.visibleFrame.height)
    }

    func testV1MigrationKeepsStateAndAnchorsAtStackTopLeft() throws {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        let json = """
        {"version": 1, "order": ["player", "equalizer", "playlist", "enthea"],
         "collapsed": ["equalizer"], "detached": ["playlist"], "closed": [],
         "stackFrame": {"x": 200, "y": 400, "width": 490, "height": 500},
         "playlistViewportHeight": 240, "playlistWidth": 600}
        """
        defaults.set(Data(json.utf8), forKey: AmpXLayoutStore.legacyStorageKey)

        let loaded = self.store(defaults).load()
        let player = try XCTUnwrap(loaded.frames[.player])
        XCTAssertEqual(player.minX, 200)
        XCTAssertEqual(player.maxY, 900)
        XCTAssertEqual(loaded.state.collapsed, [.equalizer])
        XCTAssertEqual(loaded.state.closed, [.library, .automix, .rekordbox], "V1 predates these windows, which stay closed")
        XCTAssertEqual(loaded.playlistViewportHeight, 240)
        XCTAssertEqual(loaded.playlistWidth, 600)
        XCTAssertEqual(loaded.frames[.equalizer]?.maxY, player.minY)
    }

    func testLayoutBeforeAutomixAndRekordboxKeepsThemClosed() {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        let json = """
        {"version": 2, "collapsed": [], "closed": [], "libraryOpen": true,
         "frames": {}, "playlistViewportHeight": 180, "playlistWidth": 490}
        """
        defaults.set(Data(json.utf8), forKey: AmpXLayoutStore.storageKey)
        XCTAssertEqual(self.store(defaults).load().state.closed, [.automix, .rekordbox])
    }

    /// The stack was docked on a display that is gone, and Automix's first frame would dock below it.
    func testClosedWindowsDoNotBreakUpAnOffscreenStack() throws {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        let laptop = AmpXLayoutStore(defaults: defaults, screen: AmpXTestScreen.laptop)
        let visible = AmpXTestScreen.laptop.visibleFrame
        var layout = AmpXLayoutStore.defaultLayout(for: AmpXTestScreen.laptop)
        let player = try XCTUnwrap(layout.frames[.player])
        layout.frames = layout.frames.filter { [.player, .equalizer, .playlist].contains($0.key) }
            .mapValues { $0.offsetBy(dx: visible.maxX + 300 - player.minX, dy: visible.maxY + 400 - player.maxY) }
        layout.state.closed.insert(.equalizer)
        laptop.save(layout)

        let frames = laptop.load().frames
        let stack = try [AmpXModuleID.player, .equalizer, .playlist].map { try XCTUnwrap(frames[$0]) }
        XCTAssertEqual(stack[1].maxY, stack[0].minY, "a closed window stays docked where it was")
        XCTAssertEqual(stack[2].maxY, stack[1].minY)
        for frame in frames.values {
            XCTAssertTrue(visible.contains(frame), "\(frame)")
        }
    }

    func testAutomixAndRekordboxOpenRoundTrip() {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        for id in [AmpXModuleID.automix, .rekordbox] {
            for open in [true, false] {
                var layout = AmpXLayoutStore.defaultLayout(for: self.screen)
                if open {
                    layout.state.reopen(id)
                }
                self.store(defaults).save(layout)
                XCTAssertEqual(self.store(defaults).load().state, layout.state, "\(id)")
            }
        }
    }

    func testCorruptDataReturnsDefault() {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        defaults.set(Data("not-json".utf8), forKey: AmpXLayoutStore.storageKey)
        XCTAssertEqual(self.store(defaults).load(), AmpXLayoutStore.defaultLayout(for: self.screen))
    }

    func testPlayerIsNeverClosedAndUnknownIDsAreIgnored() {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        let json = """
        {"version": 2, "collapsed": ["nope"], "closed": ["player", "equalizer", "mystery"],
         "frames": {}, "playlistViewportHeight": 180, "playlistWidth": 490}
        """
        defaults.set(Data(json.utf8), forKey: AmpXLayoutStore.storageKey)

        let loaded = self.store(defaults).load()
        XCTAssertEqual(loaded.state.closed, [.equalizer, .library, .automix, .rekordbox])
        XCTAssertTrue(loaded.state.collapsed.isEmpty)
        XCTAssertEqual(Set(loaded.frames.keys), Set(AmpXModuleID.allCases))
    }

    func testNonFiniteGeometryFallsBackToDefaults() {
        let (defaults, name) = self.isolatedDefaults()
        defer { cleanup(name) }

        let json = """
        {"version": 2, "collapsed": [], "closed": [],
         "frames": {"equalizer": {"x": 10, "y": 10, "width": 0, "height": 100}},
         "playlistViewportHeight": -4, "playlistWidth": 1}
        """
        defaults.set(Data(json.utf8), forKey: AmpXLayoutStore.storageKey)

        let loaded = self.store(defaults).load()
        XCTAssertEqual(loaded.playlistViewportHeight, AmpXMetrics.defaultPlaylistViewportHeight)
        XCTAssertEqual(loaded.playlistWidth, AmpXMetrics.minimumPlaylistWidth)
        XCTAssertGreaterThan(loaded.frames[.equalizer]?.width ?? 0, 0)
    }
}
