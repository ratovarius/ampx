import AppKit

/// A gold outline around a part of the user's own window. It lies over the module and lets every click through.
final class HelpOutlineView: AmpXDrawingView {
    private let part: HelpPart

    init(part: HelpPart, skin: any AmpXSkin, reducesMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        self.part = part
        super.init(skin: skin)
        self.autoresizingMask = [.width, .height]
        self.setAccessibilityElement(false)
        guard !reducesMotion else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.45
        pulse.duration = 0.5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        self.layer?.add(pulse, forKey: "pulse")
    }

    func show(in module: AmpXModuleView) {
        self.frame = module.bounds
        module.addSubview(self)
    }

    /// Around the part, or around the whole window while the part isn't shown there.
    var outline: CGRect {
        let part = (self.superview as? AmpXModuleView).flatMap(self.part.locate)
        return part?.insetBy(dx: -3, dy: -3) ?? self.bounds.insetBy(dx: 1.5, dy: 1.5)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        self.needsDisplay = true
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = self.outline.intersection(self.bounds.insetBy(dx: 1.5, dy: 1.5))
        context.setStrokeColor(self.skin.yellow.cgColor)
        context.setLineWidth(2.5)
        context.setShadow(offset: .zero, blur: 8, color: self.skin.yellow.cgColor)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil))
        context.strokePath()
    }
}
