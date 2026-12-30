import AppKit

/// Keyboard keys drawn as small caps, such as `⌘ T`.
final class HelpKeyCaps: AmpXDrawingView {
    private static let size = CGSize(width: 26, height: 22)
    private static let gap: CGFloat = 4

    var color: NSColor? {
        didSet { self.needsDisplay = true }
    }

    var keys: [String] = [] {
        didSet {
            self.setAccessibilityLabel(self.keys.joined(separator: " "))
            self.needsDisplay = true
        }
    }

    init(_ keys: [String] = [], skin: any AmpXSkin) {
        super.init(skin: skin)
        self.keys = keys
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.staticText)
        self.setAccessibilityLabel(keys.joined(separator: " "))
    }

    var fittingWidth: CGFloat {
        self.widths.reduce(0, +) + CGFloat(max(self.keys.count - 1, 0)) * Self.gap
    }

    func place(x: CGFloat, y: CGFloat) {
        self.frame = CGRect(x: x, y: y, width: self.fittingWidth, height: Self.size.height)
        self.isHidden = self.keys.isEmpty
    }

    func place(right: CGFloat, y: CGFloat) {
        self.place(x: right - self.fittingWidth, y: y)
    }

    private var widths: [CGFloat] {
        self.keys.map { max(Self.size.width, self.label($0).measuredSize(skin: self.skin).width + 14) }
    }

    private func label(_ key: String) -> AmpXLabel {
        AmpXLabel(text: key, color: self.color ?? self.skin.text, fontSize: 12, weight: .semibold, alignment: .center)
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        var x: CGFloat = 0
        for (key, width) in zip(self.keys, self.widths) {
            let cap = CGRect(x: x, y: 0, width: width, height: Self.size.height)
            self.skin.raisedFace(cap, style: .normal, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
            self.label(key).draw(x: cap.midX, baseline: 15.5, context: context, skin: self.skin)
            x += width + Self.gap
        }
    }
}

extension AmpXButton {
    /// A 28 pt key of Help's, as wide as its label needs.
    static func help(_ label: String, skin: any AmpXSkin, action: (() -> Void)? = nil) -> AmpXButton {
        let button = AmpXButton(skin: skin)
        button.label = label
        button.applyKeyLabelStyle()
        button.action = action
        button.frame.size = CGSize(width: ceil(button.labelRect.width) + 24, height: 28)
        return button
    }

    /// Lays keys out from the left, 6 pt apart.
    static func placeRow(_ keys: [AmpXButton], x: CGFloat = 0, y: CGFloat) {
        var x = x
        for key in keys {
            key.frame.origin = CGPoint(x: x, y: y)
            x += key.frame.width + 6
        }
    }
}
