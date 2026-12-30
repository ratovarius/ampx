import AppKit

final class AmpXModuleHeaderView: AmpXDrawingView, NSViewToolTipOwner {
    enum HeaderButton {
        case minimize, collapse, expand, close

        var accessibilityLabel: String {
            switch self {
            case .minimize: "Minimize"
            case .collapse: "Collapse"
            case .expand: "Expand"
            case .close: "Close"
            }
        }
    }

    static let brandColor = NSColor(srgbRed: 1, green: 0.8, blue: 0.08, alpha: 1)

    let moduleID: AmpXModuleID
    var onCollapse: (() -> Void)?
    var onClose: (() -> Void)?
    var onMinimize: (() -> Void)?
    /// Winamp title-bar drag, in screen coordinates: anywhere on the title bar outside the buttons.
    var onTitleDragBegan: ((CGPoint) -> Void)?
    var onTitleDragChanged: ((CGPoint) -> Void)?
    var onTitleDragEnded: ((CGPoint) -> Void)?

    private var titleTracking = false
    private var suppressMouseUp = false
    /// Header key held down by the current click; it paints pressed until mouse-up.
    private var pressedButton: HeaderButton? {
        didSet { needsDisplay = true }
    }

    init(moduleID: AmpXModuleID, skin: any AmpXSkin) {
        self.moduleID = moduleID
        super.init(skin: skin)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(self.accessibilityTitle(for: moduleID))
        setAccessibilityHelp("Module header")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became, let coordinator = findCoordinator(in: window) {
            coordinator.noteFocusedModule(self.moduleID)
        }
        return became
    }

    private func findCoordinator(in window: NSWindow?) -> AmpXHostCoordinator? {
        guard let window else { return nil }
        return (window.windowController as? AmpXModuleWindowController)?.coordinator
    }

    // MARK: - Geometry (reference coordinates scaled with the module width)

    /// Library and ENTHEA keep this header while collapsed; its collapse key then expands.
    var isModuleCollapsed = false {
        didSet {
            needsDisplay = true
            needsLayout = true
        }
    }

    /// Playlist headers stretch: reference geometry at scale 1, title centered, buttons right-anchored.
    var stretchesHorizontally = false {
        didSet { needsDisplay = true }
    }

    private var scale: CGFloat {
        self.stretchesHorizontally ? 1 : bounds.width / AmpXMetrics.compositionWidth
    }

    /// Extra width beyond the reference, added to right-anchored elements.
    private var rightAnchorOffset: CGFloat {
        self.stretchesHorizontally ? bounds.width - AmpXMetrics.compositionWidth : 0
    }

    /// Half the extra width, added to the centered brand/title group.
    private var centerOffset: CGFloat {
        self.rightAnchorOffset / 2
    }

    private func scaled(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * self.scale, y: rect.minY * self.scale, width: rect.width * self.scale, height: rect.height * self.scale)
    }

    /// Drag handle around the left brand mark; stops short of the gold rules.
    var gripFrame: CGRect {
        self.scaled(CGRect(x: 4, y: 2, width: 29, height: 24.5))
    }

    private var usesInsetHeader: Bool {
        self.moduleID == .player || self.moduleID == .equalizer || self.moduleID == .playlist
    }

    func headerButtonLayout() -> [(button: HeaderButton, frame: CGRect)] {
        var layout: [(button: HeaderButton, frame: CGRect)] = []
        if self.moduleID == .player {
            layout.append((.minimize, self.scaled(AmpXMetrics.headerMinimizeButton)))
        }
        layout.append((self.isModuleCollapsed ? .expand : .collapse, self.scaled(AmpXMetrics.headerCollapseButton)))
        layout.append((.close, self.scaled(AmpXMetrics.headerCloseButton)))
        let offset = self.rightAnchorOffset - (self.usesInsetHeader ? 2 * self.scale : 0)
        guard offset != 0 else { return layout }
        return layout.map { ($0.button, $0.frame.offsetBy(dx: offset, dy: 0)) }
    }

    // MARK: - Tooltips

    /// The keys are drawn rather than hosted as views, so each needs a tooltip rectangle.
    override func layout() {
        super.layout()
        removeAllToolTips()
        for item in self.headerButtonLayout() {
            addToolTip(item.frame, owner: self, userData: nil)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    func view(_: NSView, stringForToolTip _: NSView.ToolTipTag, point: NSPoint, userData _: UnsafeMutableRawPointer?) -> String {
        self.headerButton(at: point)?.accessibilityLabel ?? ""
    }

    private var brandLabel: AmpXLabel {
        AmpXLabel(
            text: "AmpX",
            color: skin.text,
            fontSize: 18 * self.scale,
            weight: .semibold,
            tracking: 0.6 * self.scale
        )
    }

    /// Ink-positioned brand + title for non-Player headers, in reference points.
    private struct TitlePlacement {
        /// `nil` places the brand ink a fixed gap before the title.
        var brandInkX: CGFloat?
        var titleInkX: CGFloat
        var baseline: CGFloat
        var ruleGapBefore: CGFloat
        var ruleGapAfter: CGFloat
    }

    /// Equalizer measured (eq-measurements-v2); Playlist estimated from the full reference until Task 4.
    private var titlePlacement: TitlePlacement? {
        switch self.moduleID {
        case .player: nil
        case .equalizer: TitlePlacement(brandInkX: 171.5, titleInkX: 239.5, baseline: 21, ruleGapBefore: 15.5, ruleGapAfter: 18)
        case .playlist: TitlePlacement(brandInkX: 181, titleInkX: 240.5, baseline: 21, ruleGapBefore: 14.5, ruleGapAfter: 16)
        case .enthea: TitlePlacement(brandInkX: nil, titleInkX: 243.5, baseline: 21, ruleGapBefore: 19.5, ruleGapAfter: 16.5)
        case .library: TitlePlacement(brandInkX: nil, titleInkX: 244.5, baseline: 21, ruleGapBefore: 18.5, ruleGapAfter: 16)
        case .automix: TitlePlacement(brandInkX: 172, titleInkX: 240, baseline: 21, ruleGapBefore: 16, ruleGapAfter: 37)
        case .rekordbox: TitlePlacement(brandInkX: 174, titleInkX: 238, baseline: 21, ruleGapBefore: 16, ruleGapAfter: 20)
        }
    }

    private var moduleTitleLabel: AmpXLabel? {
        let title: String? = switch self.moduleID {
        case .player: nil
        case .equalizer: "EQUALIZER"
        case .playlist: "PLAYLIST"
        case .enthea: "ENTHEA"
        case .library: "LIBRARY"
        case .automix: "AUTOMIX"
        case .rekordbox: "REKORDBOX"
        }
        return title.map {
            AmpXLabel(text: $0, color: skin.text, fontSize: 14.5 * self.scale, weight: .regular, tracking: 0.25 * self.scale)
        }
    }

    /// Horizontal extent of the centered brand/title group.
    var titleGroupFrame: CGRect {
        let brandWidth = self.brandLabel.measuredSize(skin: skin).width
        let titleWidth = self.moduleTitleLabel.map { $0.measuredSize(skin: skin).width + 20 * self.scale } ?? 0
        let width = brandWidth + titleWidth
        return CGRect(
            x: AmpXMetrics.headerTitleCenterX * self.scale + self.centerOffset - width / 2,
            y: AmpXMetrics.headerBrandInkTop * self.scale,
            width: width,
            height: 18 * self.scale
        )
    }

    // MARK: - Drawing

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let backingScale = window?.backingScaleFactor ?? 1

        AmpXIcon.brand.draw(
            in: self.scaled(AmpXMetrics.headerBrandGlyph),
            context: context,
            skin: skin,
            color: Self.brandColor
        )
        self.drawTitleAndRules(in: context, backingScale: backingScale)
        for item in self.headerButtonLayout() {
            self.drawButton(item.button, frame: item.frame, in: context, backingScale: backingScale)
        }
    }

    private var ruleY: CGFloat {
        (AmpXMetrics.headerRuleY + (self.usesInsetHeader ? 1 : 0)) * self.scale
    }

    private func drawTitleAndRules(in context: CGContext, backingScale: CGFloat) {
        if let placement = titlePlacement {
            self.drawPlacedTitleAndRules(placement, in: context, backingScale: backingScale)
            return
        }
        let group = self.titleGroupFrame
        let ruleY = self.ruleY
        let ruleHeight = AmpXMetrics.headerRuleHeight * self.scale
        let leftMaxX = group.minX - AmpXMetrics.headerRuleGapBeforeTitle * self.scale
        let rightMinX = group.maxX + AmpXMetrics.headerRuleGapAfterTitle * self.scale
        let leftMinX = AmpXMetrics.headerRuleMinX * self.scale
        skin.headerRule(
            CGRect(x: leftMinX, y: ruleY, width: leftMaxX - leftMinX, height: ruleHeight),
            in: context,
            backingScale: backingScale
        )
        skin.headerRule(
            CGRect(x: rightMinX, y: ruleY, width: AmpXMetrics.headerRuleMaxX * self.scale - rightMinX, height: ruleHeight),
            in: context,
            backingScale: backingScale
        )

        let brand = self.brandLabel
        let brandFont = brand.font(skin: skin)
        let baseline = group.minY + brandFont.capHeight
        brand.draw(x: group.minX, baseline: baseline, context: context, skin: skin)
        if let title = moduleTitleLabel {
            let titleX = group.minX + brand.measuredSize(skin: skin).width + 20 * self.scale
            title.draw(x: titleX, baseline: baseline, context: context, skin: skin)
        }
    }

    private func drawPlacedTitleAndRules(_ placement: TitlePlacement, in context: CGContext, backingScale: CGFloat) {
        let brand = self.brandLabel
        let brandInk = brand.inkBounds(skin: skin)
        let title = self.moduleTitleLabel
        let titleInk = title?.inkBounds(skin: skin) ?? .zero
        let titleInkX = placement.titleInkX * self.scale + self.centerOffset
        let brandInkX = placement.brandInkX.map { $0 * self.scale + self.centerOffset }
            ?? (titleInkX - 20 * self.scale - brandInk.width)
        let brandX = brandInkX - brandInk.minX
        let titleX = titleInkX - titleInk.minX
        let baseline = placement.baseline * self.scale

        let ruleY = self.ruleY
        let ruleHeight = AmpXMetrics.headerRuleHeight * self.scale
        let leftMinX = AmpXMetrics.headerRuleMinX * self.scale
        let leftMaxX = brandInkX - placement.ruleGapBefore * self.scale
        let inkMaxX = title == nil ? brandX + brandInk.maxX : titleX + titleInk.maxX
        let rightMinX = inkMaxX + placement.ruleGapAfter * self.scale
        // Run the rule up to the leftmost button: non-Player headers have no minimize button.
        let buttonsMinX = self.headerButtonLayout().map(\.frame.minX).min() ?? bounds.maxX
        let ruleMaxX = buttonsMinX - AmpXMetrics.headerRuleGapBeforeButtons * self.scale
        skin.headerRule(
            CGRect(x: leftMinX, y: ruleY, width: leftMaxX - leftMinX, height: ruleHeight),
            in: context,
            backingScale: backingScale
        )
        skin.headerRule(
            CGRect(x: rightMinX, y: ruleY, width: ruleMaxX - rightMinX, height: ruleHeight),
            in: context,
            backingScale: backingScale
        )

        brand.draw(x: brandX, baseline: baseline, context: context, skin: skin)
        title?.draw(x: titleX, baseline: baseline, context: context, skin: skin)
    }

    /// Header keys share the button face, states and light ink.
    private func drawButton(_ button: HeaderButton, frame: CGRect, in context: CGContext, backingScale: CGFloat) {
        let style = AmpXFaceStyle.resolve(
            pressed: self.pressedButton == button,
            hovered: self.pressedButton == nil && self.hoveredButton == button
        )
        skin.raisedFace(frame, style: style, in: context, backingScale: backingScale)
        let icon: AmpXIcon
        let glyphRect: CGRect
        switch button {
        case .minimize:
            icon = .minimize
            glyphRect = AmpXMetrics.headerMinimizeGlyph
        case .collapse:
            icon = .collapse
            glyphRect = AmpXMetrics.headerCollapseGlyph
        case .expand:
            icon = .expand
            glyphRect = AmpXMetrics.headerCollapseGlyph
        case .close:
            icon = .close
            glyphRect = AmpXMetrics.headerCloseGlyph
        }
        let sink = style.isPressed ? AmpXButton.pressedInkOffset : 0
        icon.draw(
            in: self.scaled(glyphRect).offsetBy(dx: frame.minX, dy: frame.minY + sink),
            context: context,
            skin: skin,
            color: skin.faceInk
        )
    }

    private var hoveredButton: HeaderButton? {
        guard isHovered, let window else { return nil }
        return self.headerButton(at: convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private func accessibilityTitle(for moduleID: AmpXModuleID) -> String {
        switch moduleID {
        case .player:
            "AmpX"
        case .equalizer:
            "Equalizer"
        case .playlist:
            "Playlist"
        case .enthea:
            "ENTHEA"
        case .library:
            "Library"
        case .automix:
            "Automix"
        case .rekordbox:
            "Rekordbox"
        }
    }

    // MARK: - Interaction

    private func headerButton(at point: CGPoint) -> HeaderButton? {
        self.headerButtonLayout().first { $0.frame.contains(point) }?.button
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        self.suppressMouseUp = false
        guard self.bounds.contains(point) else { return }

        if let button = self.headerButton(at: point) {
            self.pressedButton = button
            return
        }

        if event.clickCount == 2 {
            self.titleTracking = false
            self.suppressMouseUp = true
            self.onCollapse?()
            return
        }

        self.titleTracking = true
        self.onTitleDragBegan?(self.screenPoint(of: event))
    }

    override func mouseDragged(with event: NSEvent) {
        guard self.titleTracking else { return }
        self.onTitleDragChanged?(self.screenPoint(of: event))
    }

    private func screenPoint(of event: NSEvent) -> CGPoint {
        self.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        let pressed = self.pressedButton
        self.pressedButton = nil
        if self.suppressMouseUp {
            self.suppressMouseUp = false
            return
        }
        if self.titleTracking {
            self.titleTracking = false
            self.onTitleDragEnded?(self.screenPoint(of: event))
            return
        }

        let released = self.headerButton(at: convert(event.locationInWindow, from: nil))
        // A key fires only when the click that pressed it is released over it.
        if let released, pressed == released {
            self.perform(released)
        }
    }

    private func perform(_ button: HeaderButton) {
        switch button {
        case .close:
            self.onClose?()
        case .collapse, .expand:
            self.onCollapse?()
        case .minimize:
            self.onMinimize?()
        }
    }

    /// The keys are drawn rather than hosted as views, so they need elements of their own.
    override func accessibilityChildren() -> [Any]? {
        self.headerButtonLayout().map { item in
            let element = AmpXHeaderKeyAccessibilityElement(header: self, frame: item.frame) { [weak self] in
                self?.perform(item.button)
            }
            element.setAccessibilityRole(.button)
            element.setAccessibilityParent(self)
            element.setAccessibilityLabel(item.button.accessibilityLabel)
            return element
        }
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        var actions: [NSAccessibilityCustomAction] = []

        if self.moduleID == .player, self.onMinimize != nil {
            actions.append(NSAccessibilityCustomAction(name: "Minimize", target: self, selector: #selector(self.accessibilityMinimize)))
        }

        let collapse = self.isModuleCollapsed ? "Expand" : "Collapse"
        actions.append(NSAccessibilityCustomAction(name: collapse, target: self, selector: #selector(self.accessibilityCollapse)))
        actions.append(NSAccessibilityCustomAction(name: "Close", target: self, selector: #selector(self.accessibilityClose)))

        return actions
    }

    @objc func accessibilityCollapse() -> Bool {
        self.onCollapse?()
        return true
    }

    @objc func accessibilityClose() -> Bool {
        self.onClose?()
        return true
    }

    @objc func accessibilityMinimize() -> Bool {
        self.onMinimize?()
        return true
    }
}

private final class AmpXHeaderKeyAccessibilityElement: NSAccessibilityElement {
    private weak var header: NSView?
    private let frame: CGRect
    private let press: () -> Void

    init(header: NSView, frame: CGRect, press: @escaping () -> Void) {
        self.header = header
        self.frame = frame
        self.press = press
        super.init()
    }

    override func accessibilityFrame() -> NSRect {
        self.header.map { NSAccessibility.screenRect(fromView: $0, rect: self.frame) } ?? .zero
    }

    override func accessibilityPerformPress() -> Bool {
        self.press()
        return true
    }
}
