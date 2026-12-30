import AppKit

/// The 8 × 8 pt rounded-square lamp of toggle keys and status readouts; only its core changes with state.
enum AmpXLamp {
    case off, on, busy

    func draw(in rect: CGRect, context: CGContext) {
        let (core, highlight) = switch self {
        case .off: (Self.color(41, 55, 70), Self.color(69, 83, 103))
        case .on: (Self.color(71, 240, 51), Self.color(158, 255, 133))
        case .busy: (Self.color(255, 153, 26), Self.color(255, 206, 140))
        }
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil))
        context.setFillColor(Self.color(5, 13, 10))
        context.fillPath()
        context.addPath(CGPath(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerWidth: 1, cornerHeight: 1, transform: nil))
        context.setFillColor(core)
        context.fillPath()
        context.setFillColor(highlight)
        context.fill(CGRect(x: rect.minX + 1.5, y: rect.minY + 1.5, width: rect.width - 3, height: 0.5))
    }

    private static func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1).cgColor
    }
}
