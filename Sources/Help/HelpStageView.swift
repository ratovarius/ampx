import AppKit

/// A window as a picture at any size: clicks reach only the `clickable` views, and VoiceOver skips the rest.
final class HelpStageView: NSView {
    let module: AmpXModuleView
    private let clickable: [NSView]

    init(module: AmpXModuleView, scale: CGFloat, clickable: [NSView] = []) {
        self.module = module
        self.clickable = clickable
        let size = module.frame.size
        super.init(frame: CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
        self.bounds = CGRect(origin: .zero, size: size)
        self.wantsLayer = true
        self.addSubview(module)
        self.setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override nonisolated var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point).flatMap { hit in self.clickable.contains { hit === $0 } ? hit : nil }
    }

    override func accessibilityChildren() -> [Any]? {
        self.clickable
    }
}
