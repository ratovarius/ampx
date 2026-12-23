import AppKit

/// Explore: a window's picture whose every part can be chosen and read about.
final class HelpExploreView: HelpChapterView {
    private static let stageWell = CGRect(x: 0, y: 38, width: 770, height: 426)
    private static let infoWell = CGRect(x: 0, y: 474, width: 770, height: 112)

    private(set) var selected: (window: AmpXModuleID, part: Int) = (.player, 0)
    private(set) var spots: [HelpSpotView] = []
    let windowKeys: [AmpXButton]
    let count: HelpText
    let title: HelpText
    let text: HelpText
    let caps: HelpKeyCaps
    let previousKey: AmpXButton
    let nextKey: AmpXButton
    let showMeKey: AmpXButton
    var onShowMe: ((AmpXModuleID, HelpPart) -> Void)?

    private let samples: HelpSamples
    private let shade: HelpShadeView
    private var stage: HelpStageView?

    init(samples: HelpSamples) {
        let skin = samples.skin
        self.samples = samples
        self.shade = HelpShadeView(skin: skin)
        self.windowKeys = HelpPart.windows.map { AmpXButton.help($0.title.uppercased(), skin: skin) }
        self.count = HelpText(skin: skin, size: 12, color: skin.textDim)
        self.title = HelpText(skin: skin, size: 16, weight: .semibold, color: skin.green)
        self.text = HelpText(skin: skin)
        self.caps = HelpKeyCaps(skin: skin)
        self.previousKey = .help("◀", skin: skin)
        self.nextKey = .help("▶", skin: skin)
        self.showMeKey = .help("SHOW ME", skin: skin)
        super.init(skin: skin)
        self.configureKeys()
        for view in [self.count, self.title, self.text, self.caps, self.previousKey, self.nextKey, self.showMeKey] as [NSView] {
            self.addSubview(view)
        }
        self.show(.player, part: 0)
    }

    private func configureKeys() {
        AmpXButton.placeRow(self.windowKeys, y: 0)
        for (key, id) in zip(self.windowKeys, HelpPart.windows) {
            key.showsActiveFace = true
            key.action = { [weak self] in self?.show(id, part: 0) }
            self.addSubview(key)
        }
        self.previousKey.accessibilityTitle = "Previous part"
        self.previousKey.action = { [weak self] in self?.step(by: -1) }
        self.nextKey.accessibilityTitle = "Next part"
        self.nextKey.action = { [weak self] in self?.step(by: 1) }
        self.showMeKey.toolTip = "Outline this part in your own window"
        self.showMeKey.action = { [weak self] in
            guard let self else { return }
            self.onShowMe?(self.selected.window, self.part)
        }
        let row = [self.previousKey, self.nextKey, self.showMeKey]
        let width = row.reduce(12) { $0 + $1.frame.width }
        AmpXButton.placeRow(row, x: Self.infoWell.maxX - 16 - width, y: Self.infoWell.maxY - 40)
    }

    private var part: HelpPart {
        HelpPart.parts(of: self.selected.window)[self.selected.part]
    }

    func show(_ window: AmpXModuleID, part: Int) {
        if self.stage == nil || window != self.selected.window {
            self.selected = (window, part)
            self.buildStage()
        }
        self.selected = (window, part)
        for (key, id) in zip(self.windowKeys, HelpPart.windows) {
            key.isActive = id == window
            key.setAccessibilitySelected(id == window)
        }
        for (index, spot) in self.spots.enumerated() {
            spot.setAccessibilitySelected(index == part)
        }
        self.shade.hole = self.spots[part].frame

        let info = Self.infoWell
        self.count.show("\(part + 1) of \(self.spots.count)")
        self.count.place(x: info.maxX - ceil(self.count.attributedStringValue.size().width) - 8, y: 6, width: 90)
        self.caps.keys = self.part.keys
        self.caps.place(right: info.maxX - 16, y: info.minY + 12)
        self.title.show(self.part.name)
        self.title.place(x: 14, y: info.minY + 10, width: 480)
        self.text.show(self.part.text)
        self.text.place(x: 14, y: info.minY + 36, width: 540)
    }

    private static func scale(of id: AmpXModuleID) -> CGFloat {
        switch id {
        case .library: 0.78
        case .playlist: 1.27
        default: 1.5
        }
    }

    private func buildStage() {
        self.stage?.removeFromSuperview()
        self.spots.forEach { $0.removeFromSuperview() }
        let id = self.selected.window
        let scale = Self.scale(of: id)
        let stage = HelpStageView(module: self.samples.module(id), scale: scale)
        let well = Self.stageWell
        stage.frame.origin = CGPoint(
            x: (well.midX - stage.frame.width / 2).rounded(), y: (well.midY - stage.frame.height / 2).rounded()
        )
        self.addSubview(stage)
        self.stage = stage
        self.shade.frame = stage.frame
        self.addSubview(self.shade)

        self.spots = HelpPart.parts(of: id).enumerated().map { index, part in
            let rect = part.locate(stage.module) ?? .zero
            let spot = HelpSpotView(part: part, skin: self.skin) { [weak self] in self?.show(id, part: index) }
            spot.frame = CGRect(
                x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale
            )
            return spot
        }
        // The clock lies on the visualizer: the smaller part goes on top.
        for spot in self.spots.sorted(by: { $0.frame.width * $0.frame.height > $1.frame.width * $1.frame.height }) {
            self.shade.addSubview(spot)
        }
    }

    private func step(by offset: Int) {
        let hadFocus = self.window?.firstResponder is HelpSpotView
        let count = self.spots.count
        self.show(self.selected.window, part: (self.selected.part + offset + count) % count)
        if hadFocus {
            self.window?.makeFirstResponder(self.spots[self.selected.part])
        }
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
        switch event.keyCode {
        case 123, 126: self.step(by: -1)
        case 124, 125: self.step(by: 1)
        default: return false
        }
        return true
    }

    override var focusViews: [NSView] {
        self.windowKeys + [self.spots[self.selected.part], self.previousKey, self.nextKey, self.showMeKey]
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for well in [Self.stageWell, Self.infoWell] {
            self.skin.displayWell(well, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
        }
    }
}

/// The dark cover over a picture, open and outlined around the chosen part.
final class HelpShadeView: AmpXDrawingView {
    var hole = CGRect.zero {
        didSet { self.needsDisplay = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let hole = self.hole.intersection(self.bounds.insetBy(dx: 1, dy: 1))
        let outline = CGPath(roundedRect: hole, cornerWidth: 3, cornerHeight: 3, transform: nil)
        context.addRect(self.bounds)
        context.addPath(outline)
        context.setFillColor(NSColor(hex: 0x060A14).withAlphaComponent(0.66).cgColor)
        context.fillPath(using: .evenOdd)
        context.addPath(outline)
        context.setStrokeColor(self.skin.yellow.cgColor)
        context.setLineWidth(1.5)
        context.strokePath()
    }
}

/// The clickable area over one part of a picture.
final class HelpSpotView: AmpXControlView {
    private let press: () -> Void

    init(part: HelpPart, skin: any AmpXSkin, press: @escaping () -> Void) {
        self.press = press
        super.init(skin: skin)
        self.confinesHitTestingToBounds = true
        self.focusRingInset = 1
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.button)
        self.setAccessibilityLabel(part.name)
        self.setAccessibilityHelp(part.keys.isEmpty ? part.text : "\(part.text) Key: \(part.keys.joined(separator: " "))")
    }

    override func mouseDown(with _: NSEvent) {
        self.press()
    }

    override func accessibilityPerformPress() -> Bool {
        self.press()
        return true
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if self.isHovered {
            context.setStrokeColor(self.skin.yellow.cgColor)
            context.setLineWidth(1.5)
            context.addPath(CGPath(roundedRect: self.bounds.insetBy(dx: 1, dy: 1), cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.strokePath()
        }
        self.drawFocusRing(in: context, backingScale: self.window?.backingScaleFactor ?? 2)
    }
}
