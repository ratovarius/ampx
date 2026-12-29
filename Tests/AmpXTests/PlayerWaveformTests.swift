@testable import AmpX
import AppKit
import XCTest

/// Waveforms spec § The Player's waveform.
@MainActor
final class PlayerWaveformTests: XCTestCase {
    private var defaults: UserDefaults!
    private var store: WaveformStore!
    private var bar: PositionBarView!
    private var window: NSWindow!
    private var sought: [TimeInterval] = []

    private let a = URL(fileURLWithPath: "/a.mp3")

    override func setUp() async throws {
        let suite = "PlayerWaveformTests.\(UUID().uuidString)"
        self.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        self.addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        self.store = WaveformStore { _ in Self.peaks }
        self.bar = self.makeBar()
        let frame = CGRect(x: 0, y: 0, width: 500, height: 60)
        self.window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        self.window.contentView?.addSubview(self.bar)
        self.bar.frame = CGRect(origin: .zero, size: AmpXMetrics.playerPosition.size)
        self.bar.layoutSubtreeIfNeeded()
    }

    private func makeBar() -> PositionBarView {
        let bar = PositionBarView(skin: ClassicModernSkin(), palettes: PlayerWaveformPaletteStore(defaults: self.defaults))
        bar.waveforms = self.store
        bar.onChange = { [weak self] in self?.sought.append($0) }
        return bar
    }

    /// The same loudness everywhere: bass inside mids inside highs.
    private nonisolated static let peaks: WaveformPeaks = {
        let bins = { (value: Float) in [Float](repeating: value, count: 400 * WaveformPeaks.perSecond) }
        return WaveformPeaks(values: bins(1), bass: bins(0.6), mids: bins(0.9), highs: bins(1), duration: 400, level: 1)
    }()

    /// 120 BPM: a drop at 100 s, another 4 s later, and singing from 200 to 240 s.
    private let marks = TrackMarks(
        grid: MixGrid(segments: [RekordboxBeat(start: 0, bpm: 120, meter: "4/4", beat: 1)], duration: 400),
        phrases: RekordboxPhraseAnalysis(mood: 1, endBeat: 800, phrases: [
            .init(beat: 1, kind: .up), .init(beat: 201, kind: .chorus), .init(beat: 205, kind: .down), .init(beat: 209, kind: .chorus),
        ]),
        vocals: [VocalStretch(start: 200, end: 240)], duration: 400
    )

    private var slider: AmpXSlider {
        get throws { try XCTUnwrap(self.bar.subviews.compactMap { $0 as? AmpXSlider }.first) }
    }

    private func x(_ time: Double) -> CGFloat {
        2 + 452 * CGFloat(time / 400)
    }

    private func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: self.bar.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: self.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    private func showTrack(at time: TimeInterval = 40) async throws {
        self.bar.setEffectivelyVisible(true)
        self.bar.follow(self.a, marks: self.marks)
        for _ in 0 ..< 200 where self.store.peaks(for: self.a) == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        self.bar.follow(self.a, marks: self.marks)
        self.bar.updatePlayback(current: time, duration: 400)
    }

    // MARK: - Seeking

    func testClicksNearATriangleGoToItsDrop() {
        var waveform = PlayerWaveform()
        waveform.duration = 400
        waveform.marks = self.marks
        let bounds = CGRect(origin: .zero, size: AmpXMetrics.playerPosition.size)
        func drop(_ x: CGFloat, _ y: CGFloat = 4) -> Double? {
            waveform.drop(at: CGPoint(x: x, y: y), in: bounds)
        }
        XCTAssertEqual(drop(self.x(100) - 1), 100)
        XCTAssertEqual(drop(self.x(101.5)), 100, "the nearest one")
        XCTAssertEqual(drop(self.x(102.5)), 104)
        XCTAssertNil(drop(self.x(100) - 6))
        XCTAssertNil(drop(self.x(100), 16))
        waveform.duration = 0
        XCTAssertNil(drop(self.x(100)))
    }

    func testAClickOnATriangleSeeksExactlyThere() async throws {
        try await self.showTrack()
        try self.slider.mouseDown(with: self.mouse(.leftMouseDown, self.x(100) - 2, 4))
        XCTAssertEqual(try XCTUnwrap(self.sought.last), 100, accuracy: 1e-6)
        try self.slider.mouseDragged(with: self.mouse(.leftMouseDragged, self.x(100), 5))
        XCTAssertEqual(self.sought.count, 1, "a hand moves a little while clicking")
        try self.slider.mouseDragged(with: self.mouse(.leftMouseDragged, self.x(300), 5))
        XCTAssertEqual(try XCTUnwrap(self.sought.last), 300, accuracy: 0.01)
        try self.slider.mouseDragged(with: self.mouse(.leftMouseDragged, self.x(299), 5))
        XCTAssertEqual(self.sought.count, 3)
    }

    func testClicksElsewhereSeekToThePointer() async throws {
        try await self.showTrack()
        for (x, time) in [(self.x(250), 250.0), (0, 0), (456, 400), (self.x(100), 100)] {
            try self.slider.mouseDown(with: self.mouse(.leftMouseDown, x, 14))
            try self.slider.mouseUp(with: self.mouse(.leftMouseUp, x, 14))
            XCTAssertEqual(try XCTUnwrap(self.sought.last), time, accuracy: 0.01)
        }
    }

    // MARK: - What it shows

    func testNothingIsMeasuredWhileHidden() async throws {
        self.bar.follow(self.a, marks: .empty)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertNil(self.store.peaks(for: self.a))
        self.bar.setEffectivelyVisible(true)
        for _ in 0 ..< 200 where self.store.peaks(for: self.a) == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        self.bar.setEffectivelyVisible(false)
        XCTAssertNotNil(self.store.peaks(for: self.a))
    }

    func testANewTrackNeverShowsTheOldWave() async throws {
        try await self.showTrack()
        XCTAssertNotNil(self.bar.waveform.peaks)
        XCTAssertEqual(self.bar.waveform.marks, self.marks)
        self.bar.follow(URL(fileURLWithPath: "/b.mp3"), marks: nil)
        XCTAssertNil(self.bar.waveform.peaks)
        XCTAssertEqual(self.bar.waveform.marks, .empty)
        self.bar.follow(nil, marks: nil)
        XCTAssertNil(self.bar.waveform.peaks)
    }

    func testDrawsOnlyWhenSomethingChanged() async throws {
        try await self.showTrack()
        let slider = try self.slider
        guard case let .drawn(draw) = slider.artwork else { return XCTFail("the slider shows the waveform") }
        var count = 0
        slider.artwork = .drawn { context, fraction in
            count += 1
            draw(context, fraction)
        }
        // AppKit only draws, and only tells what needs drawing, in a window on screen.
        self.window.orderFrontRegardless()
        defer { self.window.orderOut(nil) }
        slider.displayIfNeeded()
        XCTAssertGreaterThan(count, 0)
        func draws(_ change: () -> Void) -> Bool {
            let before = count
            change()
            slider.displayIfNeeded()
            return count > before
        }
        // 400 s over 904 pixels: 0.44 s each.
        XCTAssertFalse(draws { (0 ..< 100).forEach { _ in self.bar.updatePlayback(current: 40, duration: 400) } })
        XCTAssertTrue(draws { self.bar.updatePlayback(current: 40.5, duration: 400) })
        XCTAssertFalse(draws { self.bar.follow(self.a, marks: self.marks) })
        XCTAssertTrue(draws { self.bar.follow(self.a, marks: .empty) })
        XCTAssertTrue(draws { self.bar.updatePlayback(current: 40.5, duration: 401) })
        XCTAssertTrue(draws { self.bar.choose(.bands) })

        let next = URL(fileURLWithPath: "/b.mp3")
        self.bar.follow(next, marks: self.marks)
        for _ in 0 ..< 200 where self.store.peaks(for: next) == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(draws { self.bar.follow(next, marks: self.marks) }, "its wave is ready")
        XCTAssertFalse(draws { self.bar.follow(next, marks: self.marks) })
    }

    /// The library's length and the file's can differ.
    func testMarksPastTheEndAreLeftOut() async throws {
        try await self.showTrack()
        self.bar.updatePlayback(current: 0, duration: 102)
        var waveform = self.bar.waveform
        let bounds = CGRect(origin: .zero, size: AmpXMetrics.playerPosition.size)
        let x = { (time: Double) in 2 + 452 * CGFloat(time / 102) }
        XCTAssertEqual(waveform.drop(at: CGPoint(x: x(100), y: 4), in: bounds), 100)
        XCTAssertNil(waveform.drop(at: CGPoint(x: x(103), y: 4), in: bounds), "the drop at 104 s isn't shown")

        waveform.duration = 210
        self.bar.updatePlayback(current: 0, duration: 210)
        let pixel = try self.pixels()
        self.assertColor(pixel(2 + 452 * 205 / 210, 22.5), [238, 243, 252], "vocals up to the end")
        XCTAssertLessThan(pixel(455, 22.5).max() ?? 255, 120, "and not over the well's edge")
    }

    /// Arrow keys, scrolling and VoiceOver start from the exact time, also where a pixel is many seconds long.
    func testTheValueIsExactOnLongSets() throws {
        let slider = try self.slider
        self.bar.updatePlayback(current: 1000, duration: 24000)
        self.bar.updatePlayback(current: 1009, duration: 24000)
        XCTAssertEqual(slider.value * 24000, 1009, accuracy: 0.001)
        XCTAssertEqual(slider.accessibilityValue() as? String, "16:49")
    }

    // MARK: - Colors

    func testThePaletteIsRemembered() {
        let store = PlayerWaveformPaletteStore(defaults: self.defaults)
        XCTAssertEqual(store.load(), .greens)
        self.bar.choose(.bands)
        XCTAssertEqual(store.load(), .bands)
        XCTAssertEqual(self.makeBar().waveform.palette, .bands)
        self.defaults.set("plaid", forKey: "playerWaveform.palette")
        XCTAssertEqual(store.load(), .greens)
    }

    func testTheMenuAndVoiceOverChooseColors() throws {
        let slider = try self.slider
        func items() throws -> [NSMenuItem] {
            try XCTUnwrap(slider.menu).items
        }
        XCTAssertEqual(try items().map(\.title), ["Shades of Green", "Colors"])
        XCTAssertEqual(try items().map(\.state), [.on, .off])
        let colors = try items()[1]
        XCTAssertTrue(try NSApp.sendAction(XCTUnwrap(colors.action), to: colors.target, from: colors))
        XCTAssertEqual(self.bar.waveform.palette, .bands)
        XCTAssertEqual(try items().map(\.state), [.off, .on])

        let actions = try XCTUnwrap(slider.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Waveform: Shades of Green", "Waveform: Colors"])
        XCTAssertEqual(actions[0].handler?(), true)
        XCTAssertEqual(self.bar.waveform.palette, .greens)
    }

    // MARK: - Pixels

    private func pixels() throws -> (CGFloat, CGFloat) -> [Int] {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(self.bar.bounds.width * 2), pixelsHigh: Int(self.bar.bounds.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = self.bar.bounds.size
        self.bar.cacheDisplay(in: self.bar.bounds, to: rep)
        let image = try XCTUnwrap(rep.converting(to: .sRGB, renderingIntent: .default))
        return { x, y in
            guard let color = image.colorAt(x: Int(x * 2), y: Int(y * 2)) else { return [] }
            return [color.redComponent, color.greenComponent, color.blueComponent].map { Int($0 * 255) }
        }
    }

    private func assertColor(_ color: [Int], _ expected: [Int], _ message: String, line: UInt = #line) {
        XCTAssertEqual(color.count, 3, line: line)
        for (value, wanted) in zip(color, expected) {
            XCTAssertEqual(Double(value), Double(wanted), accuracy: 14, "\(message): \(color)", line: line)
        }
    }

    func testPicture() async throws {
        try await self.showTrack(at: 160)
        // The well starts 1.5 pt down; the wave's middle is 10 pt below that.
        let middle: CGFloat = 11.5
        var pixel = try self.pixels()
        XCTAssertGreaterThan(pixel(self.x(300), middle)[0], 120, "the core is nearly white")
        XCTAssertLessThan(pixel(self.x(300), middle - 8)[0], 40, "the edge is dark green")
        XCTAssertGreaterThan(pixel(self.x(300), middle - 8)[1], 60)
        XCTAssertLessThan(pixel(self.x(60), middle)[1], pixel(self.x(300), middle)[1] / 2, "played is dimmer")
        self.assertColor(pixel(self.x(160), 1), [255, 255, 255], "the white line reaches past the well")
        self.assertColor(pixel(self.x(100), 2), [255, 210, 26], "a triangle")
        self.assertColor(pixel(self.x(220), 22.5), [238, 243, 252], "vocals")
        XCTAssertLessThan(pixel(self.x(250), 22.5)[0], 30)

        self.bar.choose(.bands)
        pixel = try self.pixels()
        self.assertColor(pixel(self.x(300), middle), [255, 176, 0], "bass is amber")
        self.assertColor(pixel(self.x(300), middle - 5.5), [0, 205, 60], "mids are green")
        self.assertColor(pixel(self.x(300), middle - 8), [28, 92, 150], "highs are blue")
    }

    func testNothingLoadedIsAnEmptyWell() throws {
        self.bar.updatePlayback(current: 0, duration: 0)
        let pixel = try self.pixels()
        for x in [2.5, 100, 300] as [CGFloat] {
            XCTAssertLessThan(pixel(x, 11.5).max() ?? 255, 30)
        }
    }

    func testBeforeTheWaveIsReadyTheLineAndMarksShow() throws {
        self.bar.follow(self.a, marks: self.marks)
        self.bar.updatePlayback(current: 160, duration: 400)
        let pixel = try self.pixels()
        self.assertColor(pixel(self.x(160), 11.5), [255, 255, 255], "now")
        self.assertColor(pixel(self.x(100), 2), [255, 210, 26], "a triangle")
        XCTAssertLessThan(pixel(self.x(300), 11.5).max() ?? 255, 30)
    }
}
