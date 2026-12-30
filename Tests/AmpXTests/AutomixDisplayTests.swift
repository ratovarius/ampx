@testable import AmpX
import AppKit
import XCTest

private final class SeekingPlayer: AudioPlayer {
    private(set) var seeks: [TimeInterval] = []

    override func seek(to time: TimeInterval) {
        self.seeks.append(time)
    }
}

/// Automix window spec § Display: when the views draw, and what they look like.
@MainActor
final class AutomixDisplayTests: XCTestCase {
    private var player: SeekingPlayer!
    private var defaults: UserDefaults!
    private var settings: AutomixSettingsStore!
    private var content: AutomixModuleContent!
    private var compact: AutomixCompactContent!
    private var module: AmpXModuleView!
    private var window: NSWindow!
    private var coordinator: AutomixCoordinator!
    private var running: Set<ObjectIdentifier> = []

    private let a = URL(fileURLWithPath: "/Music/A.mp3")
    private let b = URL(fileURLWithPath: "/Music/B.mp3")

    override func setUp() async throws {
        try await super.setUp()
        self.player = SeekingPlayer()
        let suite = "AutomixDisplayTests.\(UUID().uuidString)"
        self.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        self.addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        self.settings = AutomixSettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        self.settings.settings.enabled = true
        self.coordinator = AutomixCoordinator(
            settings: self.settings,
            playlist: PlaylistManager(
                audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
                alertPresenter: SilentPlaylistAlertPresenter()
            ),
            deck: MockAutomixDeck(), library: { nil }, clock: .manual
        )
        let skin = ClassicModernSkin()
        self.content = AutomixModuleContent(
            skin: skin, audioPlayer: self.player, waveforms: WaveformStore { Self.peaks(isFirst: $0.lastPathComponent == "A.mp3") },
            palettes: AutomixWaveformPaletteStore(defaults: self.defaults)
        )
        self.compact = AutomixCompactContent(skin: skin, audioPlayer: self.player)
        self.content.coordinator = self.coordinator
        self.compact.coordinator = self.coordinator
        self.module = AmpXModuleView(moduleID: .automix, content: self.content, skin: skin, compactContent: self.compact)
        self.window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        self.window.contentView?.addSubview(self.module)
        self.module.applyLayout(frame: CGRect(x: 0, y: 0, width: 490, height: AmpXMetrics.automixHeight))
        for view in [self.content.waveformView, self.content.statusView, self.compact.statusView] {
            let id = ObjectIdentifier(view)
            view.displayLinkFactory = { view, target, selector in view.displayLink(target: target, selector: selector) }
            view.displayLinkStarter = { [weak self] _ in self?.running.insert(id) }
            view.displayLinkStopper = { [weak self] _ in self?.running.remove(id) }
        }
    }

    override func tearDown() async throws {
        self.window = nil
        self.module = nil
        self.compact = nil
        self.content = nil
        self.coordinator = nil
        self.player = nil
    }

    // MARK: - Synthetic mix

    /// Kicks at 128 or 127 BPM with a breakdown, hats between them.
    private nonisolated static func peaks(isFirst: Bool) -> WaveformPeaks {
        let perSecond = Double(WaveformPeaks.perSecond)
        let beat = 60 / (isFirst ? 127.0 : 128.0)
        var (values, bass, highs): ([Float], [Float], [Float]) = ([], [], [])
        for index in 0 ..< Int(400 * perSecond) {
            let time = Double(index) / perSecond
            let phase = (time / beat).truncatingRemainder(dividingBy: 1)
            let breakdown = (Int(time) / 30) % 4 == (isFirst ? 3 : 2)
            let kick = breakdown ? 0.12 : exp(-phase * 5)
            let hat = 0.45 * exp(-abs(phase - 0.5) * 12)
            bass.append(Float(kick * 0.75))
            highs.append(Float(hat))
            values.append(Float(max(kick, hat)))
        }
        return WaveformPeaks(values: values, bass: bass, mids: highs.map { $0 / 2 }, highs: highs, duration: 400, level: 1)
    }

    private func deck(_ title: String, url: URL, bpm: Double?, camelot: String? = "2A") -> AutomixStatus.Deck {
        let grid = bpm.flatMap { MixGrid(segments: [RekordboxBeat(start: 0, bpm: $0, meter: "4/4", beat: 1)], duration: 400) }
        return AutomixStatus.Deck(trackID: UUID(), url: url, title: title, bpm: bpm, camelot: camelot, grid: grid, duration: 400)
    }

    /// A at 127 BPM mixes out at bar 160 (302.4 s).
    private func status(
        _ phase: AutomixStatus.Phase = .planned, bars: Int = 16, transition: TransitionStyle = .bassSwap, crossfade: CrossfadeReason? = nil
    ) -> AutomixStatus {
        let bar = 240 / 127.0
        let start = 160 * bar
        var status = AutomixStatus()
        status.phase = phase
        status.now = self.deck("Korolova - Coming On Strong (Extended Mix)", url: self.a, bpm: 127)
        let isKnown = crossfade == nil
        status.next = self.deck(
            "Der Dritte Raum - Der Illusionist (Original Mix Remastered)", url: self.b,
            bpm: isKnown ? 128 : nil, camelot: isKnown ? "2A" : nil
        )
        if phase == .planned || phase == .mixing {
            status.plan = isKnown
                ? MixPlan(
                    kind: .beatmatched(rate: 127.0 / 128, transition: transition), outgoingStart: start, incomingStart: 0,
                    length: Double(bars) * bar, blendBars: bars, switchTime: start + Double(bars / 2) * bar
                )
                : MixPlan(
                    kind: .crossfade, outgoingStart: start, incomingStart: 0, length: 6, blendBars: 0, switchTime: start + 3,
                    reason: crossfade
                )
        }
        return status
    }

    private func clock(_ status: AutomixStatus, secondsToMix: Double, rate: Double = 1) -> MixClock {
        let start = status.plan?.outgoingStart ?? 302.4
        return MixClock(status: status, fileTime: start - secondsToMix, rate: rate)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(60))
    }

    // MARK: - When it draws

    func testDisplayPausesWhenHiddenOrCollapsed() {
        self.player.isPlaying = true
        let expanded: Set = [ObjectIdentifier(self.content.waveformView), ObjectIdentifier(self.content.statusView)]
        self.module.applyPresentationVisibility(.init(expanded: true, compact: false))
        XCTAssertEqual(self.running, expanded)
        self.module.applyPresentationVisibility(.init(expanded: false, compact: true))
        XCTAssertEqual(self.running, [ObjectIdentifier(self.compact.statusView)])
        self.module.applyPresentationVisibility(.init(expanded: false, compact: false))
        XCTAssertTrue(self.running.isEmpty)
    }

    func testWaveformsAreOnlyComputedWhileVisible() async throws {
        let view = self.content.waveformView
        view.show(self.clock(self.status(), secondsToMix: 60), at: 0)
        try await self.settle()
        XCTAssertNil(view.waveforms.peaks(for: self.a))

        view.setEffectivelyVisible(true)
        try await self.waitForWaveforms()
        view.setEffectivelyVisible(false)
        XCTAssertNotNil(view.waveforms.peaks(for: self.a), "covering the window keeps what is ready")
    }

    func testDisplayStopsWhilePlaybackIsPaused() async throws {
        self.module.applyPresentationVisibility(.init(expanded: true, compact: false))
        XCTAssertTrue(self.running.isEmpty, "nothing playing")
        self.player.isPlaying = true
        XCTAssertEqual(self.running.count, 2)
        self.player.isPlaying = false
        XCTAssertTrue(self.running.isEmpty)

        try await self.settle()
        XCTAssertEqual(self.content.statusView.readout?.line, "NOTHING PLAYING", "a parked view still follows the status")
    }

    // MARK: - Motion

    func testDrawsOnlyWhenSomethingMovedAPixel() {
        let view = self.content.waveformView
        view.reducesMotion = { false }
        let status = self.status()
        func redraws(at seconds: Double, _ status: AutomixStatus) -> Bool {
            let (clock, last) = (self.clock(status, secondsToMix: seconds), view.drawn)
            view.show(clock, at: 0)
            return view.drawn != last && view.drawn?.mixTime == clock.mixTime
        }
        XCTAssertTrue(redraws(at: 200, status))
        XCTAssertFalse(redraws(at: 199.98, status))
        XCTAssertFalse(redraws(at: 199.96, status))
        XCTAssertTrue(redraws(at: 199, status), "small steps add up")

        let mixing = self.status(.mixing)
        XCTAssertTrue(redraws(at: -1, mixing))
        XCTAssertTrue(redraws(at: -1 - 1.0 / 60, mixing), "a mix moves every frame")
        XCTAssertFalse(redraws(at: -1 - 1.0 / 60, mixing))
        var other = mixing
        other.next = self.deck("C", url: self.a, bpm: 128)
        XCTAssertTrue(redraws(at: -1 - 1.0 / 60, other))
    }

    func testViewGlidesOutAfterAMix() {
        let view = self.content.waveformView
        view.reducesMotion = { false }
        let mixing = self.status(.mixing)
        let mixLength = 16 * 240 / 127.0
        // Parked, it goes there at once, whatever it showed before.
        view.show(self.clock(mixing, secondsToMix: -mixLength + 0.01), at: 10)
        self.player.isPlaying = true
        XCTAssertEqual(view.ahead, 9)
        XCTAssertEqual(view.laneShift, 0)

        var after = AutomixStatus()
        after.phase = .planned
        after.now = mixing.next
        after.next = self.deck("C", url: self.a, bpm: 128)
        after.plan = self.status().plan
        let clock = MixClock(status: after, fileTime: mixLength, rate: 1)
        let target = AutomixPicture.ahead(clock)
        view.show(clock, at: 10.02)
        XCTAssertEqual(view.ahead, 9, accuracy: 0.1)
        XCTAssertEqual(view.laneShift, 1, accuracy: 0.05, "the next track starts from its own lane")
        view.show(clock, at: 11)
        XCTAssertEqual(view.laneShift, 0)
        XCTAssertGreaterThan(view.ahead, 9)
        XCTAssertLessThan(view.ahead, target)
        view.show(clock, at: 12.5)
        XCTAssertEqual(view.ahead, target)
    }

    func testATrackMixedIntoItselfStaysInItsLane() {
        let view = self.content.waveformView
        view.reducesMotion = { false }
        self.player.isPlaying = true
        var status = self.status(.mixing)
        status.next = status.now
        for second in 0 ..< 3 {
            view.show(self.clock(status, secondsToMix: -Double(second)), at: 10 + Double(second))
            XCTAssertEqual(view.laneShift, 0)
        }
    }

    /// Next completes a mix at once: from there on the new track plays at full level.
    func testFadeInEndsWhereTheMixWasCutShort() {
        let view = self.content.waveformView
        view.reducesMotion = { false }
        self.player.isPlaying = true
        let mixing = self.status(.mixing)
        view.show(self.clock(mixing, secondsToMix: -3), at: 10)
        var after = self.status()
        after.now = mixing.next
        after.next = self.deck("C", url: self.a, bpm: 128)
        view.show(MixClock(status: after, fileTime: 3.05, rate: 127.0 / 128), at: 10.05)
        XCTAssertEqual(view.fadeIn(of: after.now, at: 1.5), sin(1.5 / (16 * 240 / 128) * .pi / 2), accuracy: 0.001)
        XCTAssertEqual(view.fadeIn(of: after.now, at: 3.1), 1)
        XCTAssertEqual(view.fadeIn(of: after.next, at: 1.5), 1)
    }

    func testReduceMotionStepsZoom() {
        let view = self.content.waveformView
        view.reducesMotion = { true }
        self.player.isPlaying = true
        for (secondsToMix, ahead) in [(-3.0, 9.0), (5, 18), (20, 36), (50, 72), (100, 144), (200, 288), (300, 576)] {
            view.show(self.clock(self.status(secondsToMix < 0 ? .mixing : .planned), secondsToMix: secondsToMix), at: 0)
            XCTAssertEqual(view.ahead, ahead, "\(secondsToMix) s before the mix")
        }
    }

    // MARK: - Reading it

    func testStatusIsReadByVoiceOver() {
        for view in [self.content.statusView, self.compact.statusView] {
            view.show(self.clock(self.status(), secondsToMix: 62), at: 0)
            XCTAssertTrue(view.isAccessibilityElement())
            XCTAssertEqual(
                view.accessibilityValue() as? String, "MIX IN, 1:02, 16 BARS · BASS SWAP, SAME KEY · NEXT TEMPO \u{2212}0.8%"
            )
        }
    }

    // MARK: - Pictures

    private func waitForWaveforms() async throws {
        let store = self.content.waveformView.waveforms
        for _ in 0 ..< 200 where store.peaks(for: self.a) == nil || store.peaks(for: self.b) == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNotNil(store.peaks(for: self.a))
        XCTAssertNotNil(store.peaks(for: self.b))
    }

    private func pixels(_ view: NSView) throws -> (CGFloat, CGFloat) -> NSColor {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = try XCTUnwrap(rep.converting(to: .sRGB, renderingIntent: .default))
        return { image.colorAt(x: Int($0 * 2), y: Int($1 * 2)) ?? .clear }
    }

    private func assertColor(_ color: NSColor, _ red: Int, _ green: Int, _ blue: Int, _ message: String, line: UInt = #line) {
        for (value, expected) in [(color.redComponent, red), (color.greenComponent, green), (color.blueComponent, blue)] {
            XCTAssertEqual(Double(value) * 255, Double(expected), accuracy: 12, message, line: line)
        }
    }

    /// Waveforms spec § The Automix window: drops and vocals on both lanes, and no bass core where the bass is cut.
    func testMarksAndBandsAreDrawn() async throws {
        let view = self.content.waveformView
        view.reducesMotion = { false }
        view.setEffectivelyVisible(true)
        var status = self.status()
        status.now?.phrases = RekordboxPhraseAnalysis(
            mood: 1, endBeat: 800, phrases: [.init(beat: 1, kind: .up), .init(beat: 633, kind: .chorus)]
        )
        status.now?.vocals = [.init(start: 293, end: 297)]
        status.next?.vocals = [.init(start: 0, end: 60)]
        let clock = self.clock(status, secondsToMix: 10)
        view.show(clock, at: 0)
        try await self.waitForWaveforms()
        view.show(clock, at: 0)
        let picture = AutomixPicture(clock: clock, width: 451, playheadX: 95, ahead: view.ahead)
        let pixel = try self.pixels(view)

        let drop = try XCTUnwrap(picture.marks(.playing).drops.first)
        self.assertColor(pixel(drop, 19), 255, 210, 26, "a triangle at the lane's top")
        let sung = try XCTUnwrap(picture.marks(.playing).vocals.first)
        self.assertColor(pixel((sung.lowerBound + sung.upperBound) / 2, 58), 238, 243, 252, "a line under the upper lane")
        XCTAssertLessThan(pixel(sung.upperBound + 4, 58).redComponent, 0.3)
        let next = try XCTUnwrap(picture.marks(.next).vocals.first)
        self.assertColor(pixel(next.lowerBound + 12, 104), 238, 243, 252, "a line under the lower lane")

        // On a kick: the bass is bright, unless it is cut.
        let kick = { (beat: Double) in picture.x(mixTime: beat * 60 / 127 + 0.02) }
        XCTAssertGreaterThan(pixel(kick(-3), 38.5).redComponent, 0.4, "the core is nearly white")
        XCTAssertLessThan(pixel(kick(2), 84.5).redComponent, 0.35, "the next track's bass is still cut")
    }

    /// Mixes are often placed so that the next track's drop falls on the bass swap.
    func testADropOnTheBassSwapShowsBelowItsLabel() throws {
        let view = self.content.waveformView
        view.setEffectivelyVisible(true)
        var status = self.status(.mixing)
        status.next?.phrases = RekordboxPhraseAnalysis(
            mood: 1, endBeat: 800, phrases: [.init(beat: 1, kind: .up), .init(beat: 33, kind: .chorus)]
        )
        let clock = self.clock(status, secondsToMix: -8 * 240 / 127.0 + 4)
        view.show(clock, at: 0)
        let picture = AutomixPicture(clock: clock, width: 451, playheadX: 95, ahead: view.ahead)
        let drop = try XCTUnwrap(picture.marks(.next).drops.first)
        XCTAssertEqual(drop, picture.x(mixTime: clock.switchTime), accuracy: 2)
        let pixel = try self.pixels(view)
        self.assertColor(pixel(drop + 1.75, 67.5), 255, 210, 26, "a whole triangle under the label")
    }

    // MARK: - Clicks and colors

    private func click(_ point: CGPoint) throws {
        let view = self.content.waveformView
        try view.mouseDown(with: XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: self.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )))
    }

    func testClicksSeekThePlayingTrack() throws {
        let view = self.content.waveformView
        var seeks: [Double] = []
        view.onSeek = { seeks.append($0) }
        try self.click(CGPoint(x: 200, y: 40))
        XCTAssertEqual(seeks, [], "nothing is shown yet")
        let status = self.status()
        let start = try XCTUnwrap(status.plan?.outgoingStart)
        let clock = self.clock(status, secondsToMix: 40)
        view.show(clock, at: 0)
        let picture = AutomixPicture(clock: clock, width: 451, playheadX: 95, ahead: view.ahead)

        try self.click(CGPoint(x: picture.x(mixTime: -20), y: 40))
        try self.click(CGPoint(x: picture.x(mixTime: -20), y: 85))
        try self.click(CGPoint(x: picture.x(mixTime: 4), y: 40))
        try self.click(CGPoint(x: picture.x(mixTime: 4), y: 85))
        try self.click(CGPoint(x: picture.x(mixTime: -20), y: 8))
        XCTAssertEqual(seeks.count, 3, "not below the track, nor on its title")
        for (seek, wanted) in zip(seeks, [start - 20, start - 15, start - 15]) {
            XCTAssertEqual(seek, wanted, accuracy: 0.01)
        }

        view.show(self.clock(self.status(.mixing), secondsToMix: -5), at: 0)
        try self.click(CGPoint(x: 300, y: 40))
        XCTAssertEqual(seeks.count, 3, "a mix isn't cancelled by a click")
    }

    func testATriangleSeeksExactlyToItsDrop() throws {
        let view = self.content.waveformView
        var seeks: [Double] = []
        view.onSeek = { seeks.append($0) }
        var status = self.status()
        status.now?.phrases = RekordboxPhraseAnalysis(
            mood: 1, endBeat: 800, phrases: [.init(beat: 1, kind: .up), .init(beat: 601, kind: .chorus)]
        )
        let drop = try XCTUnwrap(status.now?.marks.drops.first)
        let start = try XCTUnwrap(status.plan?.outgoingStart)
        let clock = MixClock(status: status, fileTime: drop - 20, rate: 1)
        view.show(clock, at: 0)
        let picture = AutomixPicture(clock: clock, width: 451, playheadX: 95, ahead: view.ahead)
        let x = picture.x(mixTime: drop - start)
        try self.click(CGPoint(x: x + 3, y: 20))
        try self.click(CGPoint(x: x + 3, y: 45))
        XCTAssertEqual(seeks.count, 2)
        XCTAssertEqual(try XCTUnwrap(seeks.first), drop, accuracy: 0.000_1)
        XCTAssertGreaterThan(try XCTUnwrap(seeks.last), drop + 0.1, "below the triangle, the pointer counts")
    }

    func testTheWindowMovesThePlayer() throws {
        let status = self.status()
        self.content.waveformView.show(self.clock(status, secondsToMix: 40), at: 0)
        try self.click(CGPoint(x: 95, y: 40))
        XCTAssertEqual(self.player.seeks.count, 1)
        XCTAssertEqual(try XCTUnwrap(self.player.seeks.first), try XCTUnwrap(status.plan?.outgoingStart) - 40, accuracy: 0.01)
    }

    func testThePaletteIsRemembered() {
        let store = AutomixWaveformPaletteStore(defaults: self.defaults)
        XCTAssertEqual(self.content.waveformView.palette, .shades)
        self.content.waveformView.choose(.bands)
        XCTAssertEqual(store.load(), .bands)
        self.defaults.set("plaid", forKey: "automixWaveform.palette")
        XCTAssertEqual(store.load(), .shades)
        let forHelp = AutomixWaveformPaletteStore(defaults: nil)
        forHelp.save(.bands)
        XCTAssertEqual(forHelp.load(), .shades)
    }

    func testTheMenuAndVoiceOverChooseColors() throws {
        let view = self.content.waveformView
        func items() throws -> [NSMenuItem] {
            try XCTUnwrap(view.menu).items
        }
        XCTAssertEqual(try items().map(\.title), ["Shades of Green and Blue", "Colors"])
        XCTAssertEqual(try items().map(\.state), [.on, .off])
        let colors = try items()[1]
        XCTAssertTrue(try NSApp.sendAction(XCTUnwrap(colors.action), to: colors.target, from: colors))
        XCTAssertEqual(view.palette, .bands)
        XCTAssertEqual(try items().map(\.state), [.off, .on])

        XCTAssertTrue(view.isAccessibilityElement())
        let actions = try XCTUnwrap(view.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Waveforms: Shades of Green and Blue", "Waveforms: Colors"])
        XCTAssertEqual(actions[0].handler?(), true)
        XCTAssertEqual(view.palette, .shades)
    }

    func testColorsShowTheBandsOnBothTracks() async throws {
        let view = self.content.waveformView
        view.setEffectivelyVisible(true)
        view.reducesMotion = { true }
        // After the bass swap both tracks have a kick somewhere in view.
        view.show(self.clock(self.status(.mixing), secondsToMix: -8 * 240 / 127.0 + 4), at: 0)
        try await self.waitForWaveforms()
        func amber(in rows: ClosedRange<Int>) throws -> Int {
            let pixel = try self.pixels(view)
            var count = 0
            for x in stride(from: 100, to: 448, by: 1) {
                for y in rows {
                    let color = pixel(CGFloat(x) + 0.25, CGFloat(y) + 0.25)
                    if color.redComponent > 0.9, (0.6 ... 0.76).contains(color.greenComponent), color.blueComponent < 0.2 {
                        count += 1
                    }
                }
            }
            return count
        }
        let (before, belowBefore) = try (amber(in: 32 ... 44), amber(in: 78 ... 90))
        view.choose(.bands)
        XCTAssertGreaterThan(try amber(in: 32 ... 44), before + 100)
        XCTAssertGreaterThan(try amber(in: 78 ... 90), belowBefore + 100)
    }

    /// Writes each state to `$TMPDIR/automix-render/`, to compare with the design's pictures.
    func testRendersEveryState() async throws {
        var off = self.status(.off)
        off.plan = nil
        var easing = self.status()
        easing.easing = 0.07
        let states: [(name: String, clock: MixClock)] = [
            ("1-before", self.clock(self.status(), secondsToMix: 62)),
            ("2-swap", self.clock(self.status(.mixing), secondsToMix: -8 * 240 / 127.0 + 4)),
            ("3-easing", self.clock(easing, secondsToMix: 240, rate: 0.9928)),
            ("4-crossfade", self.clock(self.status(crossfade: .notInLibrary(.next)), secondsToMix: 9)),
            ("5-off", MixClock(status: off, fileTime: 290, rate: 1)),
            ("6-long", self.clock(self.status(bars: 32, transition: .crossfade), secondsToMix: 32)),
        ]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("automix-render")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let waveform = self.content.waveformView
        waveform.reducesMotion = { false }
        waveform.setEffectivelyVisible(true)
        waveform.show(states[0].clock, at: 0)
        try await self.waitForWaveforms()

        var images: [Data] = []
        for collapsed in [false, true] {
            self.module.setContentCollapsed(collapsed)
            let height = collapsed ? AmpXCompactMetrics.equalizerHeight.rounded() : AmpXMetrics.automixHeight
            self.module.applyLayout(frame: CGRect(x: 0, y: 0, width: 490, height: height))
            for state in states where !collapsed || !["3-easing", "6-long"].contains(state.name) {
                self.settings.settings.enabled = state.name != "5-off"
                self.settings.settings.blendBars = state.name == "6-long" ? 32 : 16
                self.settings.settings.transition = state.name == "6-long" ? .crossfade : .bassSwap
                self.content.mixNowKey.isEnabled = state.clock.status.phase == .planned
                waveform.show(state.clock, at: 0)
                self.content.statusView.show(state.clock, at: 0)
                self.compact.statusView.show(state.clock, at: 0)
                let png = try AmpXCompactCaptureSupport.capture(self.module, scale: 2)
                try png.write(to: folder.appendingPathComponent("\(collapsed ? "collapsed-" : "")\(state.name).png"))
                images.append(png)
            }
        }
        XCTAssertEqual(Set(images).count, 10, "every state looks different")

        // Half a second after a mix: the next track on its way up.
        self.module.setContentCollapsed(false)
        self.module.applyLayout(frame: CGRect(x: 0, y: 0, width: 490, height: AmpXMetrics.automixHeight))
        self.player.isPlaying = true
        let mixing = self.status(.mixing)
        let mixLength = 16 * 240 / 127.0
        waveform.show(self.clock(mixing, secondsToMix: 0.01 - mixLength), at: 10)
        var after = self.status()
        after.now = mixing.next
        after.next = self.deck("Korolova, JOA - My Mind (Extended Mix)", url: self.a, bpm: 129)
        let clock = MixClock(status: after, fileTime: mixLength * 127 / 128, rate: 127.0 / 128)
        waveform.show(clock, at: 10.02)
        waveform.show(clock, at: 10.42)
        self.content.statusView.show(clock, at: 0)
        try AmpXCompactCaptureSupport.capture(self.module, scale: 2).write(to: folder.appendingPathComponent("7-moving.png"))
        waveform.show(clock, at: 13)
        try AmpXCompactCaptureSupport.capture(self.module, scale: 2).write(to: folder.appendingPathComponent("8-moved.png"))
        waveform.choose(.bands)
        for state in states.prefix(2) {
            waveform.show(state.clock, at: 20)
            waveform.show(state.clock, at: 30)
            self.content.statusView.show(state.clock, at: 0)
            try AmpXCompactCaptureSupport.capture(self.module, scale: 2)
                .write(to: folder.appendingPathComponent("colors-\(state.name).png"))
        }
        XCTAssertTrue(images.allSatisfy { $0.count > 2000 }, "\(images.map(\.count))")
    }
}
