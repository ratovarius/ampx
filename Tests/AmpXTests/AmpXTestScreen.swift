import AppKit

/// Fixed-geometry screen for layout tests, so results don't depend on the host display.
/// CI runners have a small virtual display (~1024×768) that clamps frames a developer Mac never would.
final class AmpXTestScreen: NSScreen {
    static var standard: NSScreen {
        AmpXTestScreen()
    }

    /// A 14-inch laptop's own display.
    static var laptop: NSScreen {
        let screen = AmpXTestScreen()
        screen.size = NSSize(width: 1440, height: 900)
        return screen
    }

    private var size = NSSize(width: 1920, height: 1080)

    override var frame: NSRect {
        NSRect(origin: .zero, size: self.size)
    }

    override var visibleFrame: NSRect {
        NSRect(x: 0, y: 0, width: self.size.width, height: self.size.height - 25)
    }

    override var backingScaleFactor: CGFloat {
        2
    }
}
