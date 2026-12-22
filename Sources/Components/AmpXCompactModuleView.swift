import AppKit

/// Retained collapsed presentation; subclasses own their controls and model bindings.
class AmpXCompactModuleView: AmpXModuleContent {
    let moduleID: AmpXModuleID
    let expandButton: AmpXButton
    let closeButton: AmpXButton
    let minimizeButton: AmpXButton?
    var onExpand: (() -> Void)?
    var onClose: (() -> Void)?
    var onMinimize: (() -> Void)?
    /// Winamp title-bar drag in screen coordinates, as on the expanded header.
    var onTitleDragBegan: ((CGPoint) -> Void)?
    var onTitleDragChanged: ((CGPoint) -> Void)?
    var onTitleDragEnded: ((CGPoint) -> Void)?
    private var titleTracking = false

    var chromeLayout: AmpXCompactMetrics.Chrome {
        AmpXCompactMetrics.chrome(moduleID: self.moduleID, width: self.bounds.width)
    }

    var protectedRects: [CGRect] {
        [self.chromeLayout.expand, self.chromeLayout.close] + [self.chromeLayout.minimize].compactMap { $0 }
    }

    init(moduleID: AmpXModuleID, skin: any AmpXSkin) {
        self.moduleID = moduleID
        self.expandButton = AmpXButton(skin: skin)
        self.closeButton = AmpXButton(skin: skin)
        self.minimizeButton = moduleID == .player ? AmpXButton(skin: skin) : nil
        super.init(skin: skin)
        self.setAccessibilityRole(.group)
        self.setAccessibilityLabel("\(moduleID.rawValue.capitalized) compact")
        for button in [self.expandButton, self.closeButton] + [self.minimizeButton].compactMap({ $0 }) {
            button.confinesHitTestingToBounds = true
            button.focusRingInset = 1
            self.addSubview(button)
        }
        self.expandButton.icon = .expand
        self.expandButton.accessibilityTitle = "Expand \(moduleID.rawValue)"
        self.expandButton.toolTip = "Expand"
        self.expandButton.action = { [weak self] in self?.onExpand?() }
        self.closeButton.icon = .close
        self.closeButton.iconColor = skin.faceInk
        self.closeButton.accessibilityTitle = "Close \(moduleID.rawValue)"
        self.closeButton.toolTip = "Close"
        self.closeButton.action = { [weak self] in self?.onClose?() }
        self.minimizeButton?.icon = .minimize
        self.minimizeButton?.iconColor = skin.faceInk
        self.minimizeButton?.accessibilityTitle = "Minimize Player"
        self.minimizeButton?.toolTip = "Minimize"
        self.minimizeButton?.action = { [weak self] in self?.onMinimize?() }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func cancelInteraction() {
        self.titleTracking = false
    }

    override func cancelInteractions() {
        super.cancelInteractions()
        self.cancelInteraction()
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        var actions = [
            NSAccessibilityCustomAction(name: "Expand", target: self, selector: #selector(self.accessibilityExpand)),
            NSAccessibilityCustomAction(name: "Close", target: self, selector: #selector(self.accessibilityClose)),
        ]
        if self.minimizeButton != nil {
            actions.append(NSAccessibilityCustomAction(name: "Minimize", target: self, selector: #selector(self.accessibilityMinimize)))
        }
        return actions
    }

    @objc private func accessibilityExpand() -> Bool {
        self.expandButton.accessibilityPerformPress()
    }

    @objc private func accessibilityClose() -> Bool {
        self.closeButton.accessibilityPerformPress()
    }

    @objc private func accessibilityMinimize() -> Bool {
        self.minimizeButton?.accessibilityPerformPress() ?? false
    }

    override func layout() {
        super.layout()
        let chrome = self.chromeLayout
        self.expandButton.frame = chrome.expand
        self.closeButton.frame = chrome.close
        if let minimize = chrome.minimize {
            self.minimizeButton?.frame = minimize
        }
        self.expandButton.iconRect = self.expandButton.bounds.insetBy(dx: 5, dy: 4.5)
        self.closeButton.iconRect = self.closeButton.bounds.insetBy(dx: 5, dy: 5)
        if let button = self.minimizeButton {
            button.iconRect = CGRect(x: 5, y: button.bounds.height - 7, width: button.bounds.width - 10, height: 2)
        }
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = self.window?.backingScaleFactor ?? 1
        self.skin.panelFrame(self.bounds, contentFrame: self.bounds.insetBy(dx: 2.5, dy: 2.5), in: context, backingScale: scale)
        let grip = self.chromeLayout.grip
        AmpXIcon.brand.draw(
            in: CGRect(x: grip.minX + 2, y: grip.midY - 7, width: 15.75, height: 14),
            context: context,
            skin: self.skin,
            color: AmpXModuleHeaderView.brandColor
        )
        let label = AmpXLabel(text: "AmpX", color: self.skin.text, fontSize: 14.5, weight: .semibold, tracking: 0.45)
        let baseline = grip.midY + label.font(skin: self.skin).capHeight / 2
        label.draw(x: self.chromeLayout.brand.minX, baseline: baseline, context: context, skin: self.skin)
        for separator in self.chromeLayout.separators {
            self.drawSeparator(separator, in: context)
        }
    }

    func drawSeparator(_ rect: CGRect, in context: CGContext) {
        context.setFillColor(self.skin.borderDark.cgColor)
        context.fill(rect)
        context.setFillColor(self.skin.borderHighlight.cgColor)
        context.fill(CGRect(x: rect.midX, y: rect.minY, width: 0.65, height: rect.height))
    }

    override func mouseDown(with event: NSEvent) {
        let point = self.convert(event.locationInWindow, from: nil)
        guard self.bounds.contains(point) else { return }
        guard !self.protectedRects.contains(where: { $0.contains(point) }) else { return }
        if event.clickCount == 2 {
            self.cancelInteraction()
            self.onExpand?()
            return
        }
        self.titleTracking = true
        self.onTitleDragBegan?(self.screenPoint(of: event))
    }

    override func mouseDragged(with event: NSEvent) {
        guard self.titleTracking else { return }
        self.onTitleDragChanged?(self.screenPoint(of: event))
    }

    override func mouseUp(with event: NSEvent) {
        guard self.titleTracking else { return }
        self.titleTracking = false
        self.onTitleDragEnded?(self.screenPoint(of: event))
    }

    private func screenPoint(of event: NSEvent) -> CGPoint {
        self.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }
}
