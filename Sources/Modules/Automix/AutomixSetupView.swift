import AppKit

/// Stands in for the waveforms while no library folder has a rekordbox export: how to get beats matched.
final class AutomixSetupView: AmpXDrawingView {
    private static let title = "TO MATCH BEATS, AUTOMIX NEEDS REKORDBOX DATA"
    private static let steps = [
        "rekordbox: File > Export Collection in xml format",
        "Save the file in your music folder",
        "Add that folder to the AmpX library",
    ]
    private static let note = "Without it, tracks still blend with a 6-second crossfade."
    private static let inset: CGFloat = 14

    let addFolderKey: AmpXButton

    override init(skin: any AmpXSkin) {
        self.addFolderKey = AmpXButton(skin: skin)
        super.init(skin: skin)
        self.addFolderKey.label = "ADD FOLDER…"
        self.addFolderKey.applyKeyLabelStyle()
        self.addFolderKey.frame = CGRect(x: 338, y: 58, width: 106, height: 28)
        self.addFolderKey.accessibilityTitle = "Add Folder to Library"
        self.addFolderKey.toolTip = "Choose the folder that holds your music and the rekordbox file"
        addSubview(self.addFolderKey)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel((["To match beats, Automix needs rekordbox data"] + Self.steps + [Self.note]).joined(separator: ". "))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        skin.displayWell(bounds, in: context, backingScale: window?.backingScaleFactor ?? 1)
        func draw(_ text: String, size: CGFloat = 12, color: NSColor, x: CGFloat = Self.inset, baseline: CGFloat) {
            AmpXLabel(text: text, color: color, fontSize: size).draw(x: x, baseline: baseline, context: context, skin: skin)
        }
        draw(Self.title, color: skin.green, baseline: 20)
        for (index, step) in Self.steps.enumerated() {
            let baseline = 42 + CGFloat(index) * 18
            draw("\(index + 1)", color: skin.green, baseline: baseline)
            draw(step, color: skin.text, x: Self.inset + 16, baseline: baseline)
        }
        draw(Self.note, size: 10.5, color: skin.textDim, baseline: 108)
    }
}
