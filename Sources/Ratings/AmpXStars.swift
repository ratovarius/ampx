import AppKit

/// Five clickable stars, drawn and hit-tested the same way in the Playlist and the Library (track ratings spec).
@MainActor
enum AmpXStars {
    static let size: CGFloat = 11
    static let pitch: CGFloat = 13
    static let width = pitch * 4 + size

    /// The star at `x`; the gaps belong to the stars beside them.
    static func star(at x: CGFloat, in rect: CGRect) -> Int? {
        let index = Int(floor((x - rect.minX + (self.pitch - self.size) / 2) / self.pitch))
        return (0 ..< 5).contains(index) ? index + 1 : nil
    }

    /// Clicking the current rating clears it.
    static func result(clicking star: Int, current: Int) -> Int {
        star == current ? 0 : star
    }

    /// `hover`: the star under the pointer, showing the rating a click would give.
    static func draw(rating: Int, hover: Int?, in rect: CGRect, context: CGContext, skin: any AmpXSkin) {
        let lit = hover == nil ? skin.green : skin.green.blended(withFraction: 0.7, of: .white) ?? skin.text
        for index in 0 ..< 5 {
            let center = CGPoint(x: rect.minX + self.pitch * CGFloat(index) + self.size / 2, y: rect.midY + 0.4)
            context.saveGState()
            if index < hover ?? rating {
                context.setShadow(offset: .zero, blur: 3, color: skin.green.withAlphaComponent(0.55).cgColor)
                context.setFillColor(lit.cgColor)
                context.addPath(self.path(center: center, radius: self.size / 2))
                context.fillPath()
            } else {
                context.setFillColor(skin.green.withAlphaComponent(0.1).cgColor)
                context.addPath(self.path(center: center, radius: self.size / 2))
                context.fillPath()
                context.setStrokeColor(skin.green.withAlphaComponent(0.55).cgColor)
                context.setLineWidth(1)
                context.setLineJoin(.round)
                context.addPath(self.path(center: center, radius: self.size / 2 - 0.6))
                context.strokePath()
            }
            context.restoreGState()
        }
    }

    /// "Rating" with a submenu. `current` is checked; nil when the rows have different ratings.
    static func menuItem(current: Int?, rate: @escaping (Int) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: "Rating", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for stars in [1, 2, 3, 4, 5, 0] {
            if stars == 0 {
                submenu.addItem(.separator())
            }
            let choice = ClosureMenuItem(title: stars == 0 ? "None" : String(repeating: "★", count: stars)) { rate(stars) }
            choice.state = stars == current ? .on : .off
            submenu.addItem(choice)
        }
        item.submenu = submenu
        return item
    }

    static func spoken(_ rating: Int) -> String {
        rating == 0 ? "not rated" : "rated \(rating) of 5"
    }

    private static func path(center: CGPoint, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for point in 0 ..< 10 {
            let angle = -CGFloat.pi / 2 + CGFloat(point) * .pi / 5
            let distance = point.isMultiple(of: 2) ? radius : radius * 0.46
            let position = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
            if point == 0 {
                path.move(to: position)
            } else {
                path.addLine(to: position)
            }
        }
        path.closeSubpath()
        return path
    }
}

/// The pointer on a table's stars. Rows move while the user clicks (a rating can change the sort order), so a star
/// belongs to its track, not to its position.
struct AmpXStarPointer {
    struct Hit: Equatable {
        let id: UUID
        let star: Int
    }

    /// The star to light up.
    private(set) var hovered: Hit?
    /// The mouse button went down on the stars; the row must ignore the drag and the release.
    private(set) var isPressed = false
    private var pressed: Hit?
    /// Just clicked: the row shows its rating until the pointer leaves this star.
    private var settled: Hit?
    private var lastClicked: UUID?

    /// Returns whether the drawing changes.
    mutating func move(to hit: Hit?) -> Bool {
        guard hit == nil || hit != self.settled else { return false }
        self.settled = nil
        defer { self.hovered = hit }
        return hit != self.hovered
    }

    /// Returns whether the press belongs to the stars. The second click of a double-click that began on a star does,
    /// wherever it lands, and only counts on the same track.
    mutating func press(_ hit: Hit?, clickCount: Int) -> Bool {
        if clickCount >= 2, let lastClicked = self.lastClicked {
            self.pressed = hit?.id == lastClicked ? hit : nil
            self.isPressed = true
        } else {
            self.lastClicked = hit?.id
            self.pressed = hit
            self.isPressed = hit != nil
        }
        return self.isPressed
    }

    /// The clicked star, when the pointer is still on the one it pressed.
    mutating func release(_ hit: Hit?) -> Hit? {
        defer { self.cancel() }
        guard let hit, hit == self.pressed else { return nil }
        self.settled = hit
        self.hovered = nil
        return hit
    }

    mutating func cancel() {
        self.pressed = nil
        self.isPressed = false
    }
}
