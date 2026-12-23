import AppKit

/// For DJs: what AmpX does with rekordbox data, and where to find it.
final class HelpDJsView: HelpChapterView {
    static let cards = [
        CGRect(x: 0, y: 0, width: 380, height: 288), CGRect(x: 390, y: 0, width: 380, height: 288),
        CGRect(x: 0, y: 298, width: 380, height: 288), CGRect(x: 390, y: 298, width: 380, height: 288),
    ]

    let showFoldersKey: AmpXButton
    let showAutomixKey: AmpXButton
    let howKey: AmpXButton
    let rehearsalKeysKey: AmpXButton
    let decksKeysKey: AmpXButton
    var onShowMe: ((AmpXModuleID, HelpPart) -> Void)?
    var onHowItWorks: (() -> Void)?
    var onKeys: ((HelpShortcut.Scope) -> Void)?

    override init(skin: any AmpXSkin) {
        self.showFoldersKey = .help("SHOW ME", skin: skin)
        self.showAutomixKey = .help("SHOW ME", skin: skin)
        self.howKey = .help("HOW IT WORKS", skin: skin)
        self.rehearsalKeysKey = .help("ITS KEYS", skin: skin)
        self.decksKeysKey = .help("ITS KEYS", skin: skin)
        super.init(skin: skin)
        self.addCard(0, "Your rekordbox data", [
            "With it, AmpX knows every track’s beats, key and cue points.",
        ], steps: [
            "In rekordbox, choose File ▸ Export Collection in xml format.",
            "Save the file in your music folder.",
            "Add that folder with FOLDERS in the Library.",
        ], keys: [self.showFoldersKey])
        self.addCard(1, "Automix", [
            "Plays the Playlist as one set: it matches speeds, lines up the beats and blends the tracks.",
            "Press ON in its window. Without rekordbox data, tracks blend with a 6-second crossfade.",
        ], keys: [self.showAutomixKey, self.howKey])
        self.addCard(2, "Rehearse a set", [
            "Automix ▸ Rehearse Transitions plays only the mixes: 30 seconds before, the blend, and 15 seconds after. It turns Automix on.",
            "Mark each one with G for good or R to practise. You can then go through only the ones to practise.",
        ], keys: [self.rehearsalKeysKey])
        self.addCard(3, "Decks", [
            "Two decks laid out like the DDJ-FLX4, to practise mixing by hand. Opening them pauses the Player.",
            "Choose View ▸ Decks. Hold ⌥ there to see every control’s key.",
        ], keys: [self.decksKeysKey])
        let caps = HelpKeyCaps(["⌘", "D"], skin: skin)
        caps.place(right: Self.cards[3].maxX - 16, y: Self.cards[3].maxY - 39)
        self.addSubview(caps)
        self.configureKeys()
    }

    private func configureKeys() {
        self.showFoldersKey.accessibilityTitle = "Show me FOLDERS"
        self.showFoldersKey.action = { [weak self] in self?.showMe(.library, "Folders") }
        self.showAutomixKey.accessibilityTitle = "Show me Automix’s ON key"
        self.showAutomixKey.action = { [weak self] in self?.showMe(.automix, "On") }
        self.howKey.accessibilityTitle = "How Automix works"
        self.howKey.action = { [weak self] in self?.onHowItWorks?() }
        self.rehearsalKeysKey.accessibilityTitle = "The rehearsal’s keys"
        self.rehearsalKeysKey.action = { [weak self] in self?.onKeys?(.rehearsal) }
        self.decksKeysKey.accessibilityTitle = "The Decks’ keys"
        self.decksKeysKey.action = { [weak self] in self?.onKeys?(.decks) }
    }

    private func showMe(_ window: AmpXModuleID, _ name: String) {
        guard let part = HelpPart.parts(of: window).first(where: { $0.name == name }) else { return }
        self.onShowMe?(window, part)
    }

    private func addCard(_ index: Int, _ title: String, _ paragraphs: [String], steps: [String] = [], keys: [AmpXButton]) {
        let card = Self.cards[index]
        var y = card.minY + 14
        func add(_ text: HelpText, indent: CGFloat = 0, gap: CGFloat) {
            text.place(x: card.minX + 14 + indent, y: y, width: card.width - 28 - indent)
            self.addSubview(text)
            y = text.frame.maxY + gap
        }
        add(HelpText(title, skin: self.skin, size: 16, weight: .semibold, color: self.skin.green), gap: 8)
        for paragraph in paragraphs {
            add(HelpText(paragraph, skin: self.skin), gap: 8)
        }
        for (index, step) in steps.enumerated() {
            let number = HelpText("\(index + 1).", skin: self.skin)
            number.place(x: card.minX + 14, y: y, width: 22)
            self.addSubview(number)
            add(HelpText(step, skin: self.skin), indent: 24, gap: 2)
        }
        AmpXButton.placeRow(keys, x: card.minX + 16, y: card.maxY - 42)
        keys.forEach(self.addSubview)
    }

    override var focusViews: [NSView] {
        [self.showFoldersKey, self.showAutomixKey, self.howKey, self.rehearsalKeysKey, self.decksKeysKey]
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for card in Self.cards {
            self.skin.displayWell(card, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
        }
    }
}
