import AppKit

/// The small `automix` key beside the Player's channel lights: green when Automix is on, blinking during a mix. A click
/// shows or hides the Automix window.
final class AutomixLightView: AmpXControlView {
    static let text = "automix"
    static let fontSize: CGFloat = 10
    private static let baseline: CGFloat = 14
    private static let blinkInterval = 0.35

    var action: (() -> Void)?
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var isOn = false {
        didSet { self.needsDisplay = true }
    }

    var isMixing = false {
        didSet { self.updateBlinking() }
    }

    private var isDimmed = false {
        didSet { self.needsDisplay = true }
    }

    private var timer: Timer?
    private var isPressed = false {
        didSet { self.needsDisplay = true }
    }

    override init(skin: any AmpXSkin) {
        super.init(skin: skin)
        self.toolTip = "Show or hide the Automix window"
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.button)
        self.setAccessibilityLabel("Automix")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The View menu has the same command, so Tab skips the light.
    override var acceptsFirstResponder: Bool {
        false
    }

    var isBlinking: Bool {
        self.timer != nil
    }

    func blink() {
        self.isDimmed.toggle()
    }

    private func updateBlinking() {
        self.timer?.invalidate()
        self.timer = nil
        self.isDimmed = false
        guard self.isMixing, !self.reducesMotion() else { return }
        let timer = Timer(timeInterval: Self.blinkInterval, repeats: true) { [weak self] _ in
            // A real `Task`, not `MainActor.assumeIsolated` (see AudioPlayer.startTimer).
            Task { @MainActor in self?.blink() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            self.timer?.invalidate()
            self.timer = nil
        } else if self.isMixing, self.timer == nil {
            self.updateBlinking()
        }
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        self.skin.raisedFace(
            self.bounds, style: .resolve(pressed: self.isPressed, hovered: self.isHovered), in: context,
            backingScale: self.window?.backingScaleFactor ?? 1
        )
        let green = self.isDimmed ? self.skin.green.withAlphaComponent(0.4) : self.skin.green
        let label = AmpXLabel(text: Self.text, color: self.isOn || self.isMixing ? green : self.skin.textDim, fontSize: Self.fontSize)
        label.draw(
            x: (self.bounds.width - label.measuredSize(skin: self.skin).width) / 2,
            baseline: Self.baseline + (self.isPressed ? AmpXButton.pressedInkOffset : 0), context: context, skin: self.skin
        )
    }

    // MARK: - Interaction

    override func mouseDown(with _: NSEvent) {
        self.isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        if self.isPressed, self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
            self.action?()
        }
        self.isPressed = false
    }

    override func cancelInteraction() {
        self.isPressed = false
    }

    override func accessibilityPerformPress() -> Bool {
        self.action?()
        return true
    }

    override func accessibilityValue() -> Any? {
        self.isMixing ? "mixing" : self.isOn ? "on" : "off"
    }
}
