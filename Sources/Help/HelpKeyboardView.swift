import AppKit

/// Keyboard: press or click a key to see everything it does. Nothing pressed here reaches the player.
final class HelpKeyboardView: HelpChapterView {
    private static let infoWell = CGRect(x: 0, y: 342, width: 770, height: 244)
    /// Shortcuts that keep working: Close, Minimize, Quit, Hide, Help and the next window.
    private static let passing: Set<String> = ["w", "m", "q", "h", "?", "`"]

    private(set) var keyCode: UInt16 = 7
    private(set) var uses: [(shortcut: HelpShortcut, isLit: Bool)] = []
    let scopeKeys: [AmpXButton]
    let board: HelpKeyboardWell
    let nothing: HelpText
    private let title: HelpText
    private let hint: HelpText
    private var rows: [NSView] = []
    /// Modifiers held on the real keyboard, and those clicked in the picture.
    private var held: NSEvent.ModifierFlags = []
    private var clicked: NSEvent.ModifierFlags = []

    var scope = HelpShortcut.Scope.anywhere {
        didSet {
            self.clicked = []
            self.refresh()
        }
    }

    var modifiers: NSEvent.ModifierFlags {
        self.held.union(self.clicked)
    }

    var keyViews: [HelpKeyView] {
        self.board.keyViews
    }

    override init(skin: any AmpXSkin) {
        self.scopeKeys = HelpShortcut.Scope.allCases.map { AmpXButton.help($0.title, skin: skin) }
        self.board = HelpKeyboardWell(skin: skin)
        self.title = HelpText(skin: skin, size: 15, weight: .semibold, color: skin.green)
        self.nothing = HelpText("This key does nothing in AmpX.", skin: skin)
        self.hint = HelpText("Press a key, or click one", skin: skin, size: 12, color: skin.textDim)
        super.init(skin: skin)
        AmpXButton.placeRow(self.scopeKeys, y: 0)
        for (key, scope) in zip(self.scopeKeys, HelpShortcut.Scope.allCases) {
            key.showsActiveFace = true
            key.action = { [weak self] in self?.scope = scope }
            self.addSubview(key)
        }
        let hintWidth = ceil(self.hint.attributedStringValue.size().width) + 4
        self.hint.place(x: 770 - 8 - hintWidth, y: 6, width: hintWidth)
        self.board.frame = CGRect(x: 0, y: 38, width: 770, height: 294)
        for key in self.board.keyViews {
            key.press = { [weak self] in self?.press(key.key.keyCode) }
        }
        self.nothing.place(x: 14, y: Self.infoWell.minY + 40, width: 700)
        for view in [self.hint, self.board, self.title, self.nothing] as [NSView] {
            self.addSubview(view)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(self.windowResignedKey(_:)), name: NSWindow.didResignKeyNotification, object: nil
        )
        self.refresh()
    }

    override func begin() {
        super.begin()
        self.window?.makeFirstResponder(self.board)
        self.board.showsFocusRing = false
    }

    override func end() {
        super.end()
        self.held = []
        self.clicked = []
        self.refresh()
    }

    // MARK: - Keys

    /// Shows a key; a modifier stays held until it is pressed again.
    func press(_ keyCode: UInt16) {
        guard let modifier = HelpShortcut.modifier(keyCode) else {
            self.keyCode = keyCode
            self.refresh()
            return
        }
        self.clicked.formSymmetricDifference(modifier)
        self.chooseConsoleModifier()
        self.refresh()
    }

    override func modifiersChanged(_ modifiers: NSEvent.ModifierFlags) {
        self.held = modifiers.intersection([.command, .option, .shift])
        self.chooseConsoleModifier()
        self.refresh()
    }

    /// ⇧ and ⌥ are keys of their own in the Decks.
    private func chooseConsoleModifier() {
        guard self.scope == .decks else { return }
        if self.modifiers.contains(.shift) {
            self.keyCode = 56
        } else if self.modifiers.contains(.option) {
            self.keyCode = 58
        }
    }

    @objc private func windowResignedKey(_: Notification) {
        guard !self.held.isEmpty else { return }
        self.held = []
        self.refresh()
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.contains(.command) {
            let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""
            guard !flags.contains(.control), !Self.passing.contains(characters) else { return false }
        } else if event.keyCode == 53 {
            return false
        } else if self.window?.firstResponder !== self.board, [36, 76, 49, 48].contains(event.keyCode) {
            return false
        }
        if HelpKeyboardKey.rows.joined().contains(where: { $0.keyCode == event.keyCode }) {
            self.held = flags.subtracting(.control)
            self.keyCode = event.keyCode
            self.refresh()
        }
        // Tab also moves on, so the keyboard doesn't hold the focus.
        return event.keyCode != 48 || !flags.isDisjoint(with: [.command, .option, .control])
    }

    override var focusViews: [NSView] {
        [self.board] + self.scopeKeys
    }

    // MARK: - Showing

    private func isLit(_ shortcut: HelpShortcut) -> Bool {
        // The console's own ⇧ and ⌥ change no other key.
        let modifiers = self.scope == .decks ? self.modifiers.subtracting([.shift, .option]) : self.modifiers
        return shortcut.scope == self.scope && shortcut.modifiers == modifiers
    }

    private func refresh() {
        for (key, scope) in zip(self.scopeKeys, HelpShortcut.Scope.allCases) {
            key.isActive = scope == self.scope
            key.setAccessibilitySelected(scope == self.scope)
        }
        for view in self.board.keyViews {
            let code = view.key.keyCode
            view.shortcut = HelpShortcut.all.first { $0.keyCode == code && self.isLit($0) }
            view.isHeld = HelpShortcut.modifier(code).map(self.modifiers.contains) ?? false
            view.isChosen = code == self.keyCode && !view.isHeld
        }
        self.uses = (0 ... 3).flatMap { count in
            HelpShortcut.all.filter { $0.keyCode == self.keyCode && HelpShortcut.symbols($0.modifiers).count == count }
        }.map { ($0, self.isLit($0)) }
        self.showUses()
    }

    private func showUses() {
        self.rows.forEach { $0.removeFromSuperview() }
        self.rows = []
        let label = HelpKeyboardKey.rows.joined().first { $0.keyCode == self.keyCode }?.label ?? ""
        self.title.show(label)
        self.title.place(x: 14, y: Self.infoWell.minY + 12, width: 700)
        self.nothing.isHidden = !self.uses.isEmpty

        let caps = self.uses.map { use in
            let caps = HelpKeyCaps(HelpShortcut.symbols(use.shortcut.modifiers) + [label], skin: self.skin)
            caps.color = use.isLit ? self.skin.green : nil
            return caps
        }
        let textX = 164 + (caps.map(\.fittingWidth).max() ?? 0) + 18
        for (index, use) in self.uses.enumerated() {
            let y = Self.infoWell.minY + 42 + CGFloat(index) * 27
            let scope = HelpText(use.shortcut.scope.title, skin: self.skin, color: use.isLit ? self.skin.green : self.skin.textDim)
            scope.place(x: 14, y: y + 1, width: 145)
            caps[index].place(x: 164, y: y)
            let action = HelpText(use.shortcut.action, skin: self.skin, color: use.isLit ? self.skin.green : self.skin.text)
            action.place(x: textX, y: y + 1, width: 760 - textX)
            self.rows += [scope, caps[index], action]
        }
        self.rows.forEach(self.addSubview)
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        self.skin.displayWell(Self.infoWell, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
    }
}

/// The drawn keyboard. While it has the focus every key only lights up.
final class HelpKeyboardWell: AmpXControlView {
    let keyViews: [HelpKeyView]

    override init(skin: any AmpXSkin) {
        self.keyViews = HelpKeyboardKey.rows.joined().map { HelpKeyView(key: $0, skin: skin) }
        super.init(skin: skin)
        self.focusRingInset = 2
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.group)
        self.setAccessibilityLabel("Keyboard")
        var views = self.keyViews[...]
        for (index, row) in HelpKeyboardKey.rows.enumerated() {
            let unit = (746 - 5 * CGFloat(row.count - 1)) / row.reduce(0) { $0 + $1.width }
            var x: CGFloat = 12
            for (key, view) in zip(row, views) {
                view.frame = CGRect(x: x, y: 12 + CGFloat(index) * 55, width: key.width * unit, height: 50)
                x += view.frame.width + 5
                self.addSubview(view)
            }
            views = views.dropFirst(row.count)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = self.superview.map { self.convert(point, from: $0) } ?? point
        return self.keyViews.first { $0.frame.contains(local) }
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let backingScale = self.window?.backingScaleFactor ?? 2
        self.skin.displayWell(self.bounds, in: context, backingScale: backingScale)
        self.drawFocusRing(in: context, backingScale: backingScale)
    }
}

final class HelpKeyView: AmpXDrawingView {
    let key: HelpKeyboardKey
    var press: (() -> Void)?

    var shortcut: HelpShortcut? {
        didSet {
            self.setAccessibilityLabel(self.shortcut.map { "\(self.key.label), \($0.action)" } ?? self.key.label)
            self.needsDisplay = true
        }
    }

    var isChosen = false {
        didSet {
            self.setAccessibilitySelected(self.isChosen || self.isHeld)
            self.needsDisplay = true
        }
    }

    var isHeld = false {
        didSet { self.needsDisplay = true }
    }

    init(key: HelpKeyboardKey, skin: any AmpXSkin) {
        self.key = key
        super.init(skin: skin)
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.button)
        self.setAccessibilityLabel(key.label)
    }

    override func mouseDown(with _: NSEvent) {
        self.press?()
    }

    override func accessibilityPerformPress() -> Bool {
        self.press?()
        return true
    }

    private var shortLabel: AmpXLabel {
        AmpXLabel(text: self.shortcut?.short ?? "", color: self.skin.green, fontSize: 9.5, weight: .semibold, tracking: -0.5)
    }

    var shortLabelMaxX: CGFloat {
        5 + self.shortLabel.measuredSize(skin: self.skin).width
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let isModifier = HelpShortcut.modifier(self.key.keyCode) != nil
        let isLit = self.isChosen || self.isHeld
        let isRaised = self.shortcut != nil && !isLit
        context.saveGState()
        context.setAlpha(isRaised ? 1 : 0.45)
        self.skin.raisedFace(
            self.bounds, style: self.isHovered ? .hovered : .normal, in: context, backingScale: self.window?.backingScaleFactor ?? 2
        )
        context.restoreGState()
        if isLit {
            let color = self.isHeld ? self.skin.yellow : self.skin.green
            context.addPath(CGPath(roundedRect: self.bounds.insetBy(dx: 1, dy: 1), cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.setFillColor(color.withAlphaComponent(0.22).cgColor)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(1.5)
            context.drawPath(using: .fillStroke)
        }
        let ink = isRaised || isLit || isModifier ? self.skin.text : self.skin.textDim
        AmpXLabel(text: self.key.label, color: ink, fontSize: 13, weight: .semibold)
            .draw(x: 6, baseline: 17, context: context, skin: self.skin)
        self.shortLabel.draw(x: 5, baseline: 42, context: context, skin: self.skin)
    }
}
