import AppKit

/// Draws FLX4 controls in panel pixels; the caller sets up the scale (Practice Decks plan Task 8).
@MainActor
enum DecksControlDrawing {
    static let panel = NSColor(srgbRed: 0xD9 / 255, green: 0xDA / 255, blue: 0xDB / 255, alpha: 1)
    static let dark = NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1)
    static let rim = NSColor(srgbRed: 0x3A / 255, green: 0x3B / 255, blue: 0x3D / 255, alpha: 1)
    static let play = NSColor(srgbRed: 0x3F / 255, green: 0xD1 / 255, blue: 0x6A / 255, alpha: 1)
    static let lit = NSColor(srgbRed: 0xFF / 255, green: 0x9A / 255, blue: 0x1F / 255, alpha: 1)
    static let labelSize: CGFloat = 11

    struct State {
        var value: Double?
        var lit: NSColor?
        var angle: Double = 0
        var meter: Float = 0
    }

    static func draw(_ item: DecksPanelLayout.Item, state: State) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if !item.isActive {
            NSGraphicsContext.current?.cgContext.setAlpha(0.4)
        }
        switch item.style {
        case .button: self.button(item, lit: state.lit)
        case .pad: self.pad(item, lit: state.lit)
        case .knob: self.knob(item, value: state.value)
        case .jog: self.jog(item.rect, angle: state.angle)
        case .verticalSlider: self.verticalSlider(item, value: state.value ?? 0)
        case .horizontalSlider: self.horizontalSlider(item.rect, value: state.value ?? 0.5)
        case .meter: self.meter(item.rect, level: state.meter)
        }
    }

    // MARK: - Controls

    private static func button(_ item: DecksPanelLayout.Item, lit: NSColor?) {
        let path = item.shape == .round
            ? NSBezierPath(ovalIn: item.rect)
            : NSBezierPath(roundedRect: item.rect, xRadius: 3, yRadius: 3)
        self.dark.setFill()
        path.fill()
        if let lit {
            lit.setStroke()
            path.lineWidth = item.rect.width > 50 ? 4 : 2
            path.stroke()
        }
        let inside = item.rect.width >= 44 && item.shape == .round || item.shape == .rectangle
        if inside {
            self.text(item.label, in: item.rect, color: lit ?? .white, size: item.rect.height < 20 ? 9 : self.labelSize)
        } else {
            self.text(item.label, below: item.rect)
        }
    }

    private static func pad(_ item: DecksPanelLayout.Item, lit: NSColor?) {
        let path = NSBezierPath(roundedRect: item.rect.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4)
        (lit ?? self.dark).setFill()
        path.fill()
        self.text(item.label, in: item.rect, color: lit == nil ? NSColor(white: 0.55, alpha: 1) : self.dark, size: self.labelSize)
    }

    /// `value` 0…1 sweeps −135°…+135°; nil (the endless rotary selector) draws no pointer travel.
    private static func knob(_ item: DecksPanelLayout.Item, value: Double?) {
        let rect = item.rect
        self.dark.setFill()
        NSBezierPath(ovalIn: rect).fill()
        self.rim.setStroke()
        let rim = NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3))
        rim.lineWidth = 2
        rim.stroke()
        let angle = (-135 + 270 * (value ?? 0.5)) * .pi / 180
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let radius = rect.width / 2 - 4
        let pointer = NSBezierPath()
        pointer.move(to: CGPoint(x: centre.x + sin(angle) * radius * 0.35, y: centre.y - cos(angle) * radius * 0.35))
        pointer.line(to: CGPoint(x: centre.x + sin(angle) * radius, y: centre.y - cos(angle) * radius))
        pointer.lineWidth = 3
        pointer.lineCapStyle = .round
        NSColor.white.setStroke()
        pointer.stroke()
        self.text(item.label, below: rect)
    }

    /// `angle` in radians, clockwise; the platter turns at 33⅓ rpm like a record.
    private static func jog(_ rect: CGRect, angle: Double) {
        self.rim.setFill()
        NSBezierPath(ovalIn: rect).fill()
        self.dark.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: rect.width * 0.06, dy: rect.width * 0.06)).fill()
        NSColor(white: 0.16, alpha: 1).setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: rect.width * 0.3, dy: rect.width * 0.3)).fill()
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let inner = rect.width * 0.22
        let outer = rect.width * 0.42
        let marker = NSBezierPath()
        marker.move(to: CGPoint(x: centre.x + sin(angle) * inner, y: centre.y - cos(angle) * inner))
        marker.line(to: CGPoint(x: centre.x + sin(angle) * outer, y: centre.y - cos(angle) * outer))
        marker.lineWidth = 4
        marker.lineCapStyle = .round
        NSColor(white: 0.85, alpha: 1).setStroke()
        marker.stroke()
    }

    /// `value` 0 at the top, 1 at the bottom.
    private static func verticalSlider(_ item: DecksPanelLayout.Item, value: Double) {
        let rect = item.rect
        let track = CGRect(x: rect.midX - 2, y: rect.minY, width: 4, height: rect.height)
        self.dark.setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        let notch = NSBezierPath()
        notch.move(to: CGPoint(x: rect.minX + 4, y: rect.midY))
        notch.line(to: CGPoint(x: rect.maxX - 4, y: rect.midY))
        self.dark.withAlphaComponent(0.5).setStroke()
        notch.stroke()
        let handleHeight: CGFloat = 16
        let y = rect.minY + CGFloat(min(max(value, 0), 1)) * (rect.height - handleHeight)
        let handle = CGRect(x: rect.minX, y: y, width: rect.width, height: handleHeight)
        self.rim.setFill()
        NSBezierPath(roundedRect: handle, xRadius: 3, yRadius: 3).fill()
        NSColor.white.setFill()
        CGRect(x: handle.minX + 3, y: handle.midY - 1, width: handle.width - 6, height: 2).fill()
        if !item.label.isEmpty {
            self.text(item.label, above: rect)
        }
    }

    /// `value` 0 at the left, 1 at the right.
    private static func horizontalSlider(_ rect: CGRect, value: Double) {
        let track = CGRect(x: rect.minX, y: rect.midY - 2, width: rect.width, height: 4)
        self.dark.setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        let handleWidth: CGFloat = 16
        let x = rect.minX + CGFloat(min(max(value, 0), 1)) * (rect.width - handleWidth)
        let handle = CGRect(x: x, y: rect.minY, width: handleWidth, height: rect.height)
        self.rim.setFill()
        NSBezierPath(roundedRect: handle, xRadius: 3, yRadius: 3).fill()
        NSColor.white.setFill()
        CGRect(x: handle.midX - 1, y: handle.minY + 3, width: 2, height: handle.height - 6).fill()
    }

    /// Ten segments over −48…0 dBFS of the channel's peak.
    private static func meter(_ rect: CGRect, level: Float) {
        let decibels = 20 * log10(max(Double(level), 1e-6))
        let lit = Int(((decibels + 48) / 48 * 10).rounded(.down))
        let segment = rect.height / 10
        for index in 0 ..< 10 {
            let y = rect.maxY - CGFloat(index + 1) * segment
            let color: NSColor = index >= 9 ? .systemRed : index >= 7 ? self.lit : self.play
            (index < lit ? color : self.dark).setFill()
            CGRect(x: rect.minX, y: y + 1, width: rect.width, height: segment - 2).fill()
        }
    }

    /// A key cap over a control, shown while ⌥ is held.
    static func keyTag(_ label: String, on rect: CGRect) {
        let attributed = self.attributed(label, color: self.dark, size: 13)
        let size = attributed.size()
        let tag = CGRect(x: rect.midX - size.width / 2 - 5, y: rect.midY - size.height / 2 - 2, width: size.width + 10, height: size.height + 4)
        NSColor.systemYellow.setFill()
        NSBezierPath(roundedRect: tag, xRadius: 4, yRadius: 4).fill()
        attributed.draw(at: CGPoint(x: tag.minX + 5, y: tag.minY + 2))
    }

    // MARK: - Labels

    static func text(_ string: String, in rect: CGRect, color: NSColor, size: CGFloat) {
        guard !string.isEmpty else { return }
        var attributed = self.attributed(string, color: color, size: size)
        let room = rect.width - 6
        if attributed.size().width > room {
            attributed = self.attributed(string, color: color, size: size * room / attributed.size().width)
        }
        let bounds = attributed.size()
        attributed.draw(at: CGPoint(x: rect.midX - bounds.width / 2, y: rect.midY - bounds.height / 2))
    }

    private static func text(_ string: String, below rect: CGRect) {
        guard !string.isEmpty else { return }
        let attributed = self.attributed(string, color: self.dark, size: self.labelSize)
        let bounds = attributed.size()
        attributed.draw(at: CGPoint(x: rect.midX - bounds.width / 2, y: rect.maxY + 2))
    }

    private static func text(_ string: String, above rect: CGRect) {
        let attributed = self.attributed(string, color: self.dark, size: self.labelSize)
        let bounds = attributed.size()
        attributed.draw(at: CGPoint(x: rect.midX - bounds.width / 2, y: rect.minY - bounds.height - 2))
    }

    private static func attributed(_ string: String, color: NSColor, size: CGFloat) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: color,
        ])
    }
}
