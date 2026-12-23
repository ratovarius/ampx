@testable import AmpX
import AppKit
import XCTest

/// Alignment and state details of the main windows, read from geometry or from rendered pixels.
@MainActor
final class AmpXPlayerPolishTests: XCTestCase {
    private let skin = ClassicModernSkin()

    // MARK: - Alignment

    func testTitleAndReadoutsAreCentredInTheirWells() {
        let titleCap = self.skin.font(size: TrackTitleMarqueeView.fontSize, weight: .regular).capHeight
        XCTAssertEqual(PlayerModuleContent.trackTitleOrigin.y - titleCap / 2, AmpXMetrics.playerTrackWell.midY, accuracy: 0.6)

        let bitrate = PlayerModuleContent.metadataLayout(bitrate: "320", sampleRate: "44").items[0]
        let bitrateCap = self.skin.font(size: bitrate.fontSize, weight: bitrate.weight).capHeight
        XCTAssertEqual(bitrate.baseline - bitrateCap / 2, AmpXMetrics.playerBitrateWell.midY, accuracy: 0.6)
    }

    func testDisplayWellEndsWithTheToggleKeys() {
        XCTAssertEqual(AmpXMetrics.playerDisplayWell.maxY, AmpXMetrics.playerEQToggle.maxY)
    }

    func testTransportLeavesTheSameMarginBelowAsBeside() throws {
        let row = try XCTUnwrap(AmpXMetrics.playerTransport.first)
        let content = CGSize(width: AmpXMetrics.compositionWidth, height: AmpXMetrics.playerHeight - AmpXMetrics.headerHeight)
        let beside = row.minX - AmpXMetrics.contentFrameInsets.left
        let below = content.height - AmpXMetrics.contentFrameInsets.bottom - row.maxY
        XCTAssertEqual(below, beside, accuracy: 0.5)
    }

    func testPlayerWordmarkMatchesTheEqualizerHeader() throws {
        func inkRows(_ module: AmpXModuleID, x: ClosedRange<Int>) throws -> ClosedRange<Int> {
            let header = AmpXModuleHeaderView(moduleID: module, skin: self.skin)
            header.frame = CGRect(x: 0, y: 0, width: AmpXMetrics.compositionWidth, height: AmpXMetrics.headerHeight)
            let bitmap = try self.bitmap(of: header)
            let rows = (0 ..< bitmap.pixelsHigh).filter { y in
                x.contains { (bitmap.colorAt(x: $0, y: y)?.redComponent ?? 0) > 0.6 }
            }
            return try XCTUnwrap(rows.first) ... XCTUnwrap(rows.last)
        }
        XCTAssertEqual(try inkRows(.player, x: 450 ... 530), try inkRows(.equalizer, x: 345 ... 430))
    }

    func testCompactPlaylistIsAsTallAsTheOtherBars() {
        XCTAssertEqual(AmpXCompactMetrics.playlistHeight, AmpXCompactMetrics.playerHeight)
    }

    func testPlaylistMarkerKeepsClearOfNumberAndTitle() {
        let row = PlaylistRowLayout.rowRect(index: 0, width: 400)
        for number in [1, 88, 1234] {
            let text = PlaylistRowLayout.textLayout(number: number, title: "Title", duration: "3:20", in: row)
            let marker = PlaylistRowLayout.markerRect(for: text)
            XCTAssertGreaterThanOrEqual(marker.minX - text.numberRect.maxX, 3.5)
            XCTAssertGreaterThanOrEqual(text.titleRect.minX - marker.maxX, 3.5)
        }
    }

    // MARK: - Rendered states

    func testEqualizerMarksSixDecibelsBetweenBands() throws {
        let content = EqualizerModuleContent(skin: self.skin, audioPlayer: self.makePlayer())
        content.frame = CGRect(
            x: 0, y: 0, width: AmpXMetrics.compositionWidth, height: AmpXMetrics.equalizerHeight - AmpXMetrics.headerHeight
        )
        let bitmap = try self.bitmap(of: content)
        let preamp = try XCTUnwrap(content.subviews.compactMap { $0 as? AmpXSlider }.first)
        let x = (AmpXMetrics.eqBandCenterX[0] + AmpXMetrics.eqBandCenterX[1]) / 2
        for decibels in [6.0, -6] {
            let y = preamp.convert(preamp.thumbRect(forValue: decibels), to: content).midY
            let tick = self.brightness(bitmap, x: x, y: y)
            let panel = self.brightness(bitmap, x: x, y: y + 6)
            XCTAssertGreaterThan(tick, panel + 0.1, "\(decibels) dB")
        }
    }

    func testHoverLiftsTheKeyFace() throws {
        func faceBrightness(_ style: AmpXFaceStyle) throws -> CGFloat {
            let face = DrawingView(skin: self.skin, size: CGSize(width: 44, height: 36)) { skin, bounds, context in
                skin.raisedFace(bounds, style: style, in: context, backingScale: 2)
            }
            return try self.brightness(self.bitmap(of: face), x: 22, y: 18)
        }
        XCTAssertGreaterThan(try faceBrightness(.hovered), try faceBrightness(.normal) + 0.08)
    }

    func testClockShowsUnlitSegments() throws {
        let clock = TimeDisplayView(skin: self.skin)
        clock.frame = CGRect(origin: .zero, size: PlayerModuleContent.timerViewFrame.size)
        clock.referenceText = "0:34"
        let bitmap = try self.bitmap(of: clock)
        let tens = AmpXSegmentDigits.cells(for: "88:88", in: clock.bounds)[0].rect
        let segment = bitmap.colorAt(x: Int(tens.midX * 2), y: Int(tens.midY * 2))
        let alpha = segment?.alphaComponent ?? 0
        XCTAssertGreaterThan(alpha, 0.04)
        XCTAssertLessThan(alpha, 0.2)
    }

    func testChannelLabelsAppearOnlyWithStereoBars() throws {
        func labelBrightness(_ style: AmpXMiniVisualizerStyle) throws -> CGFloat {
            let well = SpectrumWellView(skin: self.skin)
            well.frame = AmpXMetrics.playerDisplayWell
            well.settings.style = style
            let bitmap = try self.bitmap(of: well)
            return (8 ..< 32).flatMap { x in (90 ..< 176).map { y in
                bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
            } }.max() ?? 0
        }
        XCTAssertGreaterThan(try labelBrightness(.stereoBars), 0.4)
        XCTAssertEqual(try labelBrightness(.classicSpectrum), 0)
    }

    func testFrameHighlightMeetsAtEveryCorner() throws {
        let size = CGSize(width: 120, height: 80)
        let content = CGRect(origin: .zero, size: size).insetBy(dx: 7, dy: 7)
        let bitmap = try self.bitmap(of: DrawingView(skin: self.skin, size: size) { skin, bounds, context in
            skin.panelFrame(bounds, contentFrame: content, in: context, backingScale: 2)
        })
        // Brightest depth, in half points, walking inward from an edge of the content frame.
        func highlight(_ point: (CGFloat) -> CGPoint) -> (depth: Int, value: CGFloat) {
            let values = (0 ..< 8).map { step -> CGFloat in
                let p = point(CGFloat(step) / 2 + 0.25)
                return self.brightness(bitmap, x: p.x, y: p.y)
            }
            let brightest = values.max() ?? 0
            return (values.firstIndex(of: brightest) ?? -1, brightest)
        }
        let sides = [
            highlight { CGPoint(x: content.midX, y: content.maxY - $0) },
            highlight { CGPoint(x: content.minX + $0, y: content.midY) },
            highlight { CGPoint(x: content.maxX - $0, y: content.midY) },
            highlight { CGPoint(x: content.midX, y: content.minY + $0) },
        ]
        XCTAssertTrue(sides.allSatisfy { abs($0.depth - sides[0].depth) <= 1 }, "\(sides)")
        let corners = [
            highlight { CGPoint(x: content.minX + $0, y: content.minY + $0) },
            highlight { CGPoint(x: content.maxX - $0, y: content.minY + $0) },
            highlight { CGPoint(x: content.minX + $0, y: content.maxY - $0) },
            highlight { CGPoint(x: content.maxX - $0, y: content.maxY - $0) },
        ]
        let panel = self.brightness(bitmap, x: content.midX, y: content.midY)
        for corner in corners {
            XCTAssertGreaterThan(corner.value, panel + 0.12)
            XCTAssertLessThanOrEqual(corner.depth, 3)
        }
    }

    func testFrameRimIsEquallyDeepOnEverySide() throws {
        let size = CGSize(width: 120, height: 80)
        let bitmap = try self.bitmap(of: DrawingView(skin: self.skin, size: size) { skin, bounds, context in
            skin.panelFrame(bounds, contentFrame: nil, in: context, backingScale: 2)
        })
        let panel = self.brightness(bitmap, x: 60, y: 40)
        for point in [CGPoint(x: 60, y: 3.25), CGPoint(x: 60, y: 76.75), CGPoint(x: 3.25, y: 40), CGPoint(x: 116.75, y: 40)] {
            XCTAssertEqual(self.brightness(bitmap, x: point.x, y: point.y), panel, accuracy: 0.02, "\(point)")
        }
    }

    func testOnlyValueSlidersCarryTheSlottedCap() throws {
        /// Dark cuts met along the handle's travel: one slot, or three grip grooves.
        func cuts(_ artwork: AmpXSlider.Artwork, vertical: Bool = false) throws -> Int {
            let slider = AmpXSlider(skin: self.skin)
            slider.artwork = artwork
            slider.isVertical = vertical
            slider.frame = CGRect(x: 0, y: 0, width: vertical ? 24 : 100, height: vertical ? 100 : 24)
            slider.trackSize = vertical ? CGSize(width: 10, height: 90) : CGSize(width: 90, height: 10)
            slider.thumbSize = CGSize(width: 19, height: 19)
            slider.value = 0.5
            let bitmap = try self.bitmap(of: slider)
            let thumb = slider.thumbRect
            let dark = stride(from: CGFloat(3), to: 16, by: 0.5).map { step in
                self.brightness(
                    bitmap,
                    x: vertical ? thumb.midX : thumb.minX + step,
                    y: vertical ? thumb.minY + step : thumb.midY
                ) < 0.16
            }
            return zip([false] + dark, dark).count { !$0 && $1 }
        }
        XCTAssertEqual(try cuts(.pill(.volume)), 1)
        XCTAssertEqual(try cuts(.pill(.balance)), 1)
        XCTAssertEqual(try cuts(.compact(.volume)), 1)
        XCTAssertEqual(try cuts(.level, vertical: true), 1)
        XCTAssertEqual(try cuts(.seek), 3, "The seek handle keeps its grooves")
    }

    func testCompactPlaylistTitleIsCentredAndKeepsItsDescenders() throws {
        let audio = AudioPlayer(installRemoteCommands: false)
        let manager = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        let menu = PlaylistListOptionsMenu(manager: manager, keyboardAdapter: PlaylistKeyboardAdapter(manager: manager))
        let view = PlaylistCompactContent(skin: self.skin, manager: manager, audioPlayer: audio, listOptionsMenu: menu)
        view.frame = CGRect(x: 0, y: 0, width: AmpXMetrics.compositionWidth, height: AmpXCompactMetrics.playlistHeight)
        let well = AmpXCompactMetrics.playlistLayout(width: view.bounds.width).well
        func inkRows(_ title: String) throws -> ClosedRange<Int> {
            view.referencePresentation = AmpXCompactPlaylistSummary(title: title, duration: "")
            let bitmap = try self.bitmap(of: view)
            let columns = Int(well.minX * 2) + 16 ... Int(well.minX * 2) + 60
            let rows = (Int(well.minY * 2) + 3 ..< Int(well.maxY * 2) - 2).filter { y in
                columns.contains { (bitmap.colorAt(x: $0, y: y)?.greenComponent ?? 0) > 0.4 }
            }
            return try XCTUnwrap(rows.first) ... XCTUnwrap(rows.last)
        }
        let capital = try inkRows("H")
        XCTAssertEqual(CGFloat(capital.lowerBound + capital.upperBound + 1) / 4, well.midY, accuracy: 0.6)

        let font = self.skin.font(size: 11, weight: .regular)
        let descent = -font.boundingRect(forCGGlyph: CTFontGetGlyphWithName(font, "g" as CFString)).minY
        let drawn = try CGFloat(inkRows("g").upperBound - capital.upperBound) / 2
        XCTAssertEqual(drawn, descent, accuracy: 0.5)
    }

    func testPausedPlayerShowsThePauseSymbol() throws {
        let audio = AudioPlayer(installRemoteCommands: false)
        let content = PlayerModuleContent(
            skin: self.skin,
            audioPlayer: audio,
            playlistManager: PlaylistManager(
                audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
                alertPresenter: SilentPlaylistAlertPresenter()
            ),
            onToggleModule: { _ in }
        )
        content.frame = CGRect(
            x: 0, y: 0, width: AmpXMetrics.compositionWidth, height: AmpXMetrics.playerHeight - AmpXMetrics.headerHeight
        )
        let glyph = PlayerModuleContent.playGlyphFrame
        let x = glyph.minX + 2
        XCTAssertLessThan(try self.greenness(self.bitmap(of: content), x: x, y: glyph.minY + 3), 0.3)
        audio.testing_setPlaybackUIStateForTests(isPlaying: true, currentTime: 1)
        audio.duration = 60
        audio.pause()
        self.waitForMainQueue(until: { audio.isPaused }, timeout: 2)
        XCTAssertGreaterThan(try self.greenness(self.bitmap(of: content), x: x, y: glyph.minY + 3), 0.8)
        audio.stop()
        self.waitForMainQueue(until: { !audio.isPaused }, timeout: 2)
        XCTAssertLessThan(try self.greenness(self.bitmap(of: content), x: x, y: glyph.minY + 3), 0.3)
    }

    // MARK: - Automix light

    private func makeContent(onToggleModule: @escaping (AmpXModuleID) -> Void = { _ in }) -> PlayerModuleContent {
        let content = PlayerModuleContent(
            skin: self.skin, audioPlayer: self.makePlayer(),
            playlistManager: PlaylistManager(
                audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
                alertPresenter: SilentPlaylistAlertPresenter()
            ),
            onToggleModule: onToggleModule
        )
        content.frame = CGRect(
            x: 0, y: 0, width: AmpXMetrics.compositionWidth, height: AmpXMetrics.playerHeight - AmpXMetrics.headerHeight
        )
        return content
    }

    func testAutomixKeyFitsBetweenKHzAndMono() throws {
        let layout = PlayerModuleContent.metadataLayout(bitrate: "320", sampleRate: "44")
        let key = self.makeContent().automixLight.frame
        XCTAssertEqual(key, AmpXMetrics.playerAutomixKey)
        XCTAssertGreaterThanOrEqual(try key.minX - XCTUnwrap(layout.item(.kHz)).rect.maxX, 3)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(layout.item(.mono)).rect.minX - key.maxX, 3)
        XCTAssertLessThan(key.maxY, AmpXMetrics.playerEQToggle.minY)
    }

    /// Raised like the other keys, so it reads as one: light along the top edge, dark along the bottom.
    func testAutomixKeyLooksRaisedAndSinksWhenPressed() throws {
        let light = self.makeContent().automixLight
        let raised = try self.bitmap(of: light)
        XCTAssertGreaterThan(self.brightness(raised, x: 6, y: 1), self.brightness(raised, x: 6, y: light.bounds.maxY - 1) + 0.1)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        ))
        light.mouseDown(with: event)
        XCTAssertNotEqual(try self.bitmap(of: light).tiffRepresentation, raised.tiffRepresentation)
    }

    // MARK: - Window keys

    func testLibraryKeyTogglesTheLibraryAndLights() throws {
        var toggled: [AmpXModuleID] = []
        let content = self.makeContent { toggled.append($0) }
        let key = try XCTUnwrap(content.subviews.compactMap { $0 as? AmpXButton }.first { $0.label == "LIB" })
        key.action?()
        XCTAssertEqual(toggled, [.library])
        XCTAssertEqual(key.accessibilityTitle, "Library")
        XCTAssertEqual(key.toolTip, "Show or hide the Library")
        content.updateModuleToggleStates(eqOpen: false, plOpen: false, libraryOpen: true)
        XCTAssertTrue(key.isActive)
        content.updateModuleToggleStates(eqOpen: true, plOpen: true, libraryOpen: false)
        XCTAssertFalse(key.isActive)
    }

    func testWindowKeysKeepTheirSpacingAndFitTheirLabels() {
        let content = self.makeContent()
        content.layoutSubtreeIfNeeded()
        let keys = ["EQ", "PL", "LIB"].compactMap { label in
            content.subviews.compactMap { $0 as? AmpXButton }.first { $0.label == label }
        }
        XCTAssertEqual(keys.count, 3)
        for (left, right) in zip(keys, keys.dropFirst()) {
            XCTAssertEqual(right.frame.minX - left.frame.maxX, 4)
        }
        for key in keys {
            XCTAssertGreaterThanOrEqual(key.labelRect.minX - (key.indicatorRect?.maxX ?? 0), 3, key.label ?? "")
            XCTAssertLessThanOrEqual(key.labelRect.maxX, key.bounds.maxX - 4, key.label ?? "")
        }
    }

    func testMiniVisualizerExplainsItsClicks() {
        XCTAssertEqual(
            self.makeContent().spectrumWell.toolTip,
            "Click: next style. Double-click: large visualizer. Right-click: options."
        )
    }

    func testAutomixLightState() throws {
        let light = self.makeContent().automixLight
        light.reducesMotion = { false }
        func shown() throws -> CGFloat {
            let bitmap = try self.bitmap(of: light)
            return (0 ..< bitmap.pixelsWide * bitmap.pixelsHigh).map { index in
                let color = bitmap.colorAt(x: index % bitmap.pixelsWide, y: index / bitmap.pixelsWide)
                return ((color?.greenComponent ?? 0) - (color?.redComponent ?? 0)) * (color?.alphaComponent ?? 0)
            }.max() ?? 0
        }
        XCTAssertLessThan(try shown(), 0.3, "off")
        light.isOn = true
        let on = try shown()
        XCTAssertGreaterThan(on, 0.6)
        XCTAssertFalse(light.isBlinking)

        light.isMixing = true
        XCTAssertTrue(light.isBlinking)
        XCTAssertEqual(try shown(), on, accuracy: 0.01)
        light.blink()
        XCTAssertLessThan(try shown(), on - 0.2)
        light.blink()
        XCTAssertEqual(try shown(), on, accuracy: 0.01)
        light.blink()
        light.isMixing = false
        XCTAssertFalse(light.isBlinking)
        XCTAssertEqual(try shown(), on, accuracy: 0.01)

        light.reducesMotion = { true }
        light.isMixing = true
        XCTAssertFalse(light.isBlinking)
        XCTAssertEqual(try shown(), on, accuracy: 0.01)
    }

    func testAutomixLightTogglesWindow() throws {
        var toggled: [AmpXModuleID] = []
        let content = self.makeContent { toggled.append($0) }
        let light = content.automixLight
        let window = NSWindow(contentRect: content.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(content)
        XCTAssertIdentical(
            content.hitTest(content.convert(CGPoint(x: light.frame.midX, y: light.frame.midY), to: content.superview)),
            light
        )
        let point = light.convert(CGPoint(x: light.bounds.midX, y: light.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ))
            type == .leftMouseDown ? light.mouseDown(with: event) : light.mouseUp(with: event)
        }
        XCTAssertEqual(toggled, [.automix])
        XCTAssertTrue(light.accessibilityPerformPress())
        XCTAssertEqual(toggled, [.automix, .automix])
        XCTAssertEqual(light.accessibilityRole(), .button)
        XCTAssertEqual(light.accessibilityLabel(), "Automix")
        XCTAssertEqual(light.accessibilityValue() as? String, "off")
        XCTAssertFalse(light.toolTip?.isEmpty ?? true)
    }

    func testModuleWindowsKeepTheirMenusDark() {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 490, height: 224), styleMask: .borderless, backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        AmpXWindowChrome.apply(to: window, minimumHeaderHeight: AmpXMetrics.headerHeight)
        XCTAssertEqual(window.appearance?.name, .darkAqua)
    }

    // MARK: - Helpers

    private func makePlayer() -> AudioPlayer {
        let suite = "AmpXPlayerPolishTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        self.addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return AudioPlayer(
            installRemoteCommands: false,
            eqSettingsStore: EQSettingsStore(userDefaults: defaults, settingsKey: "settings", presetsKey: "presets")
        )
    }

    private func bitmap(of view: NSView) throws -> NSBitmapImageRep {
        try XCTUnwrap(NSBitmapImageRep(data: AmpXCompactCaptureSupport.capture(view, scale: 2)))
    }

    private func color(_ bitmap: NSBitmapImageRep, x: CGFloat, y: CGFloat) -> NSColor? {
        bitmap.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB)
    }

    private func brightness(_ bitmap: NSBitmapImageRep, x: CGFloat, y: CGFloat) -> CGFloat {
        guard let color = self.color(bitmap, x: x, y: y) else { return 0 }
        return max(color.redComponent, color.greenComponent, color.blueComponent) * color.alphaComponent
    }

    private func greenness(_ bitmap: NSBitmapImageRep, x: CGFloat, y: CGFloat) -> CGFloat {
        self.color(bitmap, x: x, y: y)?.greenComponent ?? 0
    }
}

private final class DrawingView: AmpXDrawingView {
    private let drawing: (any AmpXSkin, CGRect, CGContext) -> Void

    init(skin: any AmpXSkin, size: CGSize, drawing: @escaping (any AmpXSkin, CGRect, CGContext) -> Void) {
        self.drawing = drawing
        super.init(skin: skin)
        self.frame = CGRect(origin: .zero, size: size)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        self.drawing(self.skin, self.bounds, context)
    }
}
