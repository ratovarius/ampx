import AppKit

/// Start here: adding music, playing it and finding the other windows, each to try in a picture.
final class HelpStartView: HelpChapterView {
    static let pictureFrame = CGRect(x: 0, y: 64, width: 770, height: 420)
    private static let infoWell = CGRect(x: 0, y: 494, width: 770, height: 92)
    private struct Step {
        let key, title, text: String
    }

    private static let steps = [
        Step(
            key: "Add your music", title: "Drag a folder of music onto the Playlist. Try it here.",
            text: "You can also drop it on the Player, press ADD FILES…, or use a playlist file (M3U)."
        ),
        Step(
            key: "Press Play", title: "Press ▶ on the Player, or the space bar.",
            text: "With an empty Playlist, Play asks you for files. Double-click any track to play that one."
        ),
        Step(
            key: "Find the other windows", title: "EQ, PL, LIB and automix show and hide them. Try the keys.",
            text: "Drag a window by its title bar. Windows snap together, and the Player carries the ones docked to it."
        ),
    ]

    private(set) var step = 0
    private(set) var picture: HelpStartPicture
    let stepKeys: [AmpXButton]
    let nextKey: AmpXButton
    let title: HelpText
    let text: HelpText
    let caps: HelpKeyCaps
    let ticker: HelpTicker
    var onExplore: (() -> Void)?
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private let samples: HelpSamples

    init(samples: HelpSamples) {
        let skin = samples.skin
        self.samples = samples
        self.picture = HelpStartPicture(skin: skin)
        self.stepKeys = Self.steps.map { _ in AmpXButton(skin: skin) }
        self.nextKey = .help("EXPLORE ▶", skin: skin)
        self.title = HelpText(skin: skin, size: 16, weight: .semibold, color: skin.green)
        self.text = HelpText(skin: skin)
        self.caps = HelpKeyCaps(skin: skin)
        self.ticker = HelpTicker(skin: skin)
        super.init(skin: skin)
        let width = (770 - 2 * 6) / CGFloat(Self.steps.count)
        for (index, key) in self.stepKeys.enumerated() {
            key.label = Self.steps[index].key
            key.labelFontSize = 13
            key.showsActiveFace = true
            key.labelBaselineOrigin = CGPoint(x: 42, y: 31.5)
            key.frame = CGRect(x: CGFloat(index) * (width + 6), y: 0, width: width, height: 54)
            key.action = { [weak self] in self?.show(step: index) }
            let number = HelpText("\(index + 1)", skin: skin, size: 24, weight: .bold, color: skin.green)
            number.setAccessibilityElement(false)
            number.place(x: 12, y: 9, width: 26)
            key.addSubview(number)
            self.addSubview(key)
        }
        self.nextKey.frame.origin = CGPoint(x: 754 - self.nextKey.frame.width, y: Self.infoWell.maxY - 40)
        self.nextKey.action = { [weak self] in
            guard let self else { return }
            if self.step < Self.steps.count - 1 {
                self.show(step: self.step + 1)
            } else {
                self.onExplore?()
            }
        }
        self.ticker.frame = Self.pictureFrame
        self.ticker.onTick = { [weak self] in self?.picture.advance(by: $0) }
        for view in [self.ticker, self.picture, self.title, self.text, self.caps, self.nextKey] as [NSView] {
            self.addSubview(view)
        }
        self.show(step: 0)
    }

    override func begin() {
        super.begin()
        self.ticker.setEffectivelyVisible(true)
        self.show(step: self.step)
    }

    override func end() {
        super.end()
        self.picture.stopDemo()
        self.ticker.setEffectivelyVisible(false)
    }

    /// Shows a step from its beginning.
    func show(step: Int) {
        self.step = step
        let picture: HelpStartPicture = switch step {
        case 0: HelpFolderPicture(samples: self.samples)
        case 1: HelpPlayPicture(samples: self.samples)
        default: HelpWindowsPicture(samples: self.samples)
        }
        picture.frame = Self.pictureFrame
        self.replaceSubview(self.picture, with: picture)
        self.picture = picture
        picture.onChange = { [weak self] in self?.refresh() }
        (picture as? HelpFolderPicture)?.onFocusedDrop = { [weak self] in
            self?.window?.makeFirstResponder(self?.nextKey)
        }
        if self.isRunning, !self.reducesMotion() {
            picture.startDemo()
        }
        for (index, key) in self.stepKeys.enumerated() {
            key.isActive = index == step
            key.setAccessibilitySelected(index == step)
        }
        self.text.show(Self.steps[step].text)
        self.text.place(x: 14, y: Self.infoWell.minY + 36, width: 560)
        self.caps.keys = step == 1 ? ["Space"] : []
        self.caps.place(right: 754, y: Self.infoWell.minY + 12)
        self.nextKey.label = step < Self.steps.count - 1 ? "NEXT ▶" : "EXPLORE ▶"
        self.refresh()
    }

    private func refresh() {
        self.ticker.setContinuousRenderingPaused(!self.picture.isDemoRunning)
        self.title.show(self.picture.outcome ?? Self.steps[self.step].title)
        self.title.place(x: 14, y: Self.infoWell.minY + 10, width: 670)
    }

    /// The space bar plays the picture, as its text says, unless a key has the focus.
    override func handleKey(_ event: NSEvent) -> Bool {
        guard event.keyCode == 49, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
              let play = (self.picture as? HelpPlayPicture)?.playKey, !(self.window?.firstResponder is AmpXControlView)
        else { return false }
        return play.accessibilityPerformPress()
    }

    override var focusViews: [NSView] {
        self.stepKeys + self.picture.focusViews + [self.nextKey]
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for well in [Self.pictureFrame, Self.infoWell] {
            self.skin.displayWell(well, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
        }
    }
}

/// A step's picture. Its demo plays once by itself, until it ends or someone takes over.
class HelpStartPicture: AmpXDrawingView {
    /// What trying it led to, as the new title.
    var outcome: String? {
        didSet { self.onChange?() }
    }

    var onChange: (() -> Void)?
    let pointer = HelpPointerView()
    private var elapsed: TimeInterval?

    override init(skin: any AmpXSkin) {
        super.init(skin: skin)
        self.pointer.isHidden = true
        self.addSubview(self.pointer)
    }

    var isDemoRunning: Bool {
        self.elapsed != nil
    }

    var focusViews: [NSView] {
        []
    }

    func startDemo() {
        self.elapsed = 0
        self.pointer.isHidden = false
        self.showDemo(at: 0)
    }

    func stopDemo() {
        self.elapsed = nil
        self.pointer.isHidden = true
        self.onChange?()
    }

    func advance(by seconds: TimeInterval) {
        guard let elapsed = self.elapsed else { return }
        self.elapsed = elapsed + seconds
        self.showDemo(at: elapsed + seconds)
    }

    /// Stops at its end with `stopDemo()`.
    func showDemo(at _: TimeInterval) {}

    /// 0…1 with a soft start and end.
    static func eased(_ value: Double) -> CGFloat {
        let value = min(max(value, 0), 1)
        return value * value * (3 - 2 * value)
    }
}

/// The mouse pointer of a demo.
final class HelpPointerView: NSImageView {
    init() {
        let image = NSCursor.arrow.image
        super.init(frame: CGRect(origin: .zero, size: image.size))
        self.image = image
        self.unregisterDraggedTypes()
        self.setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func point(at point: CGPoint) {
        let tip = NSCursor.arrow.hotSpot
        self.setFrameOrigin(CGPoint(x: point.x - tip.x, y: point.y - tip.y))
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }
}

/// A gold frame around a place in a picture.
final class HelpFrameView: AmpXDrawingView {
    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setStrokeColor(self.skin.yellow.cgColor)
        context.setLineWidth(2)
        context.addPath(CGPath(roundedRect: self.bounds.insetBy(dx: 1, dy: 1), cornerWidth: 4, cornerHeight: 4, transform: nil))
        context.strokePath()
    }
}
