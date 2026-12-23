import AppKit

/// The Help window's title bar, chapter keys and the open chapter.
@MainActor
final class HelpContentView: AmpXDrawingView {
    static let size = CGSize(width: 1000, height: 652)
    static let headerHeight: CGFloat = 29
    static let chapterFrame = CGRect(x: 208, y: 44, width: 770, height: 586)

    private(set) var chapter: HelpChapter = .start
    private(set) var chapterView: HelpChapterView
    let chapterKeys: [AmpXButton]
    let closeKey: AmpXButton
    var onClose: (() -> Void)?
    var onShowMe: ((AmpXModuleID, HelpPart) -> Void)?
    private let samples: HelpSamples
    /// Chapters keep their place while Help is open.
    private var views: [HelpChapter: HelpChapterView] = [:]

    init(samples: HelpSamples) {
        let skin = samples.skin
        self.samples = samples
        self.chapterKeys = HelpChapter.allCases.map { _ in AmpXButton(skin: skin) }
        self.closeKey = AmpXButton(skin: skin)
        self.chapterView = HelpChapterView(skin: skin)
        super.init(skin: skin)
        self.frame = CGRect(origin: .zero, size: Self.size)
        self.addSubview(HelpHeaderView(skin: skin))
        self.subviews.last?.frame = CGRect(x: 0, y: 0, width: Self.size.width, height: Self.headerHeight)

        self.closeKey.icon = .close
        self.closeKey.iconRect = AmpXMetrics.headerCloseGlyph
        self.closeKey.accessibilityTitle = "Close"
        self.closeKey.toolTip = "Close"
        self.closeKey.frame = CGRect(x: Self.size.width - 27, y: 5, width: 20, height: 20)
        self.closeKey.action = { [weak self] in self?.onClose?() }
        self.addSubview(self.closeKey)

        for (index, item) in HelpChapter.allCases.enumerated() {
            let key = self.chapterKeys[index]
            key.label = item.title
            key.labelFontSize = 13
            key.showsActiveFace = true
            key.labelBaselineOrigin = CGPoint(x: 12, y: 23.5)
            key.frame = CGRect(x: 22, y: 44 + CGFloat(index) * 43, width: 172, height: 38)
            key.action = { [weak self] in self?.show(item) }
            self.addSubview(key)
        }

        let hint = HelpText("Open Help any time with ⌘?", skin: skin, size: 12, color: skin.textDim)
        let height = hint.height(width: 172)
        hint.frame = CGRect(x: 22, y: Self.chapterFrame.maxY - height, width: 172, height: height)
        self.addSubview(hint)
        self.addSubview(self.chapterView)
        self.show(.start)
    }

    func show(_ chapter: HelpChapter) {
        self.chapter = chapter
        self.chapterView.end()
        let view = self.views[chapter] ?? self.makeView(for: chapter)
        self.views[chapter] = view
        view.frame = Self.chapterFrame
        self.replaceSubview(self.chapterView, with: view)
        self.chapterView = view
        for (key, item) in zip(self.chapterKeys, HelpChapter.allCases) {
            key.isActive = item == chapter
            key.setAccessibilitySelected(item == chapter)
        }
        view.begin()
    }

    private func makeView(for chapter: HelpChapter) -> HelpChapterView {
        switch chapter {
        case .start:
            let view = HelpStartView(samples: self.samples)
            view.onExplore = { [weak self] in self?.show(.explore) }
            return view
        case .explore:
            let view = HelpExploreView(samples: self.samples)
            view.onShowMe = { [weak self] in self?.onShowMe?($0, $1) }
            return view
        case .automix:
            return HelpAutomixView(samples: self.samples)
        case .keyboard:
            return HelpKeyboardView(skin: self.skin)
        case .problems:
            return HelpProblemsView(skin: self.skin)
        case .djs:
            let view = HelpDJsView(skin: self.skin)
            view.onShowMe = { [weak self] in self?.onShowMe?($0, $1) }
            view.onHowItWorks = { [weak self] in self?.show(.automix) }
            view.onKeys = { [weak self] scope in
                self?.show(.keyboard)
                (self?.chapterView as? HelpKeyboardView)?.scope = scope
            }
            return view
        }
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let content = CGRect(
            x: 7, y: Self.headerHeight, width: self.bounds.width - 14, height: self.bounds.height - Self.headerHeight - 7
        )
        self.skin.panelFrame(self.bounds, contentFrame: content, in: context, backingScale: self.window?.backingScaleFactor ?? 1)
    }

    // MARK: - Keys

    /// Holds the focus until Tab gives it to a key.
    override var acceptsFirstResponder: Bool {
        true
    }

    var focusOrder: [NSView] {
        self.chapterKeys + self.chapterView.focusViews + [self.closeKey]
    }

    /// Plain keys end here: the menu would play, skip or open files with them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        if self.chapterView.handleKey(event) {
            return true
        }
        let flags = event.modifierFlags.intersection([.command, .option, .control])
        guard flags.isDisjoint(with: [.command, .control]) else { return super.performKeyEquivalent(with: event) }
        guard flags.isEmpty else { return true }
        switch event.keyCode {
        case 53:
            self.onClose?()
        case 48:
            self.moveFocus(by: event.modifierFlags.contains(.shift) ? -1 : 1)
        case 36, 76, 49:
            // Only Help's own keys: the pictures hold the app's real ones.
            if !event.isARepeat, let key = self.focusOrder.first(where: { $0 === self.window?.firstResponder }) {
                _ = key.accessibilityPerformPress()
            }
        default:
            break
        }
        return true
    }

    private func moveFocus(by offset: Int) {
        let order = self.focusOrder
        let current = order.firstIndex { $0 === self.window?.firstResponder }
        let next = current.map { ($0 + offset + order.count) % order.count } ?? (offset > 0 ? 0 : order.count - 1)
        self.window?.makeFirstResponder(order[next])
    }
}

/// `AmpX HELP` between gold rules, in the modules' style; dragging it moves the window.
private final class HelpHeaderView: AmpXDrawingView {
    override init(skin: any AmpXSkin) {
        super.init(skin: skin)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("AmpX Help")
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let backingScale = self.window?.backingScaleFactor ?? 1
        AmpXIcon.brand.draw(
            in: AmpXMetrics.headerBrandGlyph, context: context, skin: self.skin, color: AmpXModuleHeaderView.brandColor
        )
        let brand = AmpXLabel(text: "AmpX", color: self.skin.text, fontSize: 18, weight: .semibold, tracking: 0.6)
        let title = AmpXLabel(text: "HELP", color: self.skin.text, fontSize: 14.5, tracking: 0.25)
        let brandWidth = brand.measuredSize(skin: self.skin).width
        let width = brandWidth + 14 + title.measuredSize(skin: self.skin).width
        let x = self.bounds.midX - width / 2
        brand.draw(x: x, baseline: 21, context: context, skin: self.skin)
        title.draw(x: x + brandWidth + 14, baseline: 21, context: context, skin: self.skin)
        let left = AmpXMetrics.headerRuleMinX
        let right = x + width + 16
        for rule in [
            CGRect(x: left, y: 10, width: x - 16 - left, height: AmpXMetrics.headerRuleHeight),
            CGRect(x: right, y: 10, width: self.bounds.width - 34 - right, height: AmpXMetrics.headerRuleHeight),
        ] {
            self.skin.headerRule(rule, in: context, backingScale: backingScale)
        }
    }

    override func mouseDown(with event: NSEvent) {
        self.window?.performDrag(with: event)
    }
}
