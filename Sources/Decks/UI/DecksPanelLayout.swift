import CoreGraphics

/// A deck section's controls on the FLX4 top panel.
enum DeckControl: Hashable, Sendable {
    case play, cue, shift, sync, tempo, jog
    case pad(Int)
    case padMode(String)
    case loopButton(String)
}

/// The mixer section's controls; channel indexes are 0 (left) and 1 (right).
enum MixerControl: Hashable, Sendable {
    case load(Int), browse
    case trim(Int), hi(Int), mid(Int), low(Int), cfx(Int)
    case meter(Int), cue(Int), fader(Int)
    case crossfader, masterLevel, masterCue, headphonesMix, headphonesLevel
}

enum DecksControl: Hashable, Sendable {
    case deck(Int, DeckControl)
    case mixer(MixerControl)
    /// Printed on the FLX4 but not part of the practice console: drawn dimmed, does nothing.
    case inactive(String)
}

/// The DDJ-FLX4 top panel traced from the manual (DRI1804A p. 11 rendered 1624 px wide), in panel pixels
/// with the origin at the panel's top-left corner and y down. Deck 2 is deck 1 shifted 790 px right.
struct DecksPanelLayout: Sendable {
    enum Shape: Sendable {
        case round, rectangle
    }

    enum Style: Sendable {
        case button, knob, pad, jog, verticalSlider, horizontalSlider, meter
    }

    struct Item: Sendable {
        let control: DecksControl
        let label: String
        let rect: CGRect
        let shape: Shape
        let style: Style

        var isActive: Bool {
            switch self.control {
            case .inactive, .deck(_, .loopButton): false
            case let .deck(_, .padMode(name)): name == "HOT CUE"
            default: true
            }
        }

        func contains(_ point: CGPoint) -> Bool {
            switch self.shape {
            case .rectangle:
                return self.rect.contains(point)
            case .round:
                let dx = point.x - self.rect.midX
                let dy = point.y - self.rect.midY
                return dx * dx + dy * dy <= (self.rect.width / 2) * (self.rect.width / 2)
            }
        }

        func overlaps(_ other: Item) -> Bool {
            switch (self.shape, other.shape) {
            case (.rectangle, .rectangle):
                return self.rect.intersects(other.rect)
            case (.round, .round):
                let distance = hypot(self.rect.midX - other.rect.midX, self.rect.midY - other.rect.midY)
                return distance < (self.rect.width + other.rect.width) / 2
            case (.round, .rectangle):
                return Self.circle(self.rect, meets: other.rect)
            case (.rectangle, .round):
                return Self.circle(other.rect, meets: self.rect)
            }
        }

        private static func circle(_ circle: CGRect, meets rect: CGRect) -> Bool {
            let x = min(max(circle.midX, rect.minX), rect.maxX)
            let y = min(max(circle.midY, rect.minY), rect.maxY)
            return hypot(circle.midX - x, circle.midY - y) < circle.width / 2
        }
    }

    static let size = CGSize(width: 1207, height: 668)
    private static let origin = CGPoint(x: 208, y: 380)
    static let deckOffset: CGFloat = 790

    let items: [Item]

    var controls: [(DecksControl, CGRect)] {
        self.items.map { ($0.control, $0.rect) }
    }

    init() {
        var items: [Item] = []
        for deck in 0 ..< 2 {
            items += Self.deckItems(deck)
        }
        items += Self.mixerItems()
        self.items = items
    }

    func item(_ control: DecksControl) -> Item? {
        self.items.first { $0.control == control }
    }

    /// The control under `point` (panel pixels); smaller controls win over the jog wheel they sit beside.
    func hit(_ point: CGPoint) -> DecksControl? {
        self.items.filter { $0.contains(point) }.min { $0.rect.width < $1.rect.width }?.control
    }

    // MARK: - Geometry from the manual

    private static func centred(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat? = nil) -> CGRect {
        let height = height ?? width
        return CGRect(x: x - self.origin.x - width / 2, y: y - self.origin.y - height / 2, width: width, height: height)
    }

    private static func span(x: CGFloat, y0: CGFloat, y1: CGFloat, width: CGFloat) -> CGRect {
        CGRect(x: x - self.origin.x - width / 2, y: y0 - self.origin.y, width: width, height: y1 - y0)
    }

    private static func deckItems(_ deck: Int) -> [Item] {
        let dx = CGFloat(deck) * self.deckOffset
        func item(_ control: DeckControl, _ label: String, _ rect: CGRect, _ shape: Shape, _ style: Style) -> Item {
            Item(control: .deck(deck, control), label: label, rect: rect.offsetBy(dx: dx, dy: 0), shape: shape, style: style)
        }
        var items = [
            item(.loopButton("IN"), "IN", self.centred(265, 449, 38), .round, .button),
            item(.loopButton("OUT"), "OUT", self.centred(329, 449, 38), .round, .button),
            item(.loopButton("4 BEAT/EXIT"), "4 BEAT/EXIT", self.centred(393, 449, 26), .round, .button),
            item(.loopButton("CUE/LOOP CALL ◄"), "◄", self.centred(456, 449, 20), .round, .button),
            item(.loopButton("CUE/LOOP CALL ►"), "►", self.centred(510, 449, 20), .round, .button),
            item(.sync, "BEAT SYNC", self.centred(570, 449, 34), .round, .button),
            item(.jog, "", self.centred(417, 662, 356), .round, .jog),
            item(.shift, "SHIFT", self.centred(265, 835, 26), .round, .button),
            item(.cue, "CUE", self.centred(265, 904, 64), .round, .button),
            item(.play, "PLAY/PAUSE", self.centred(265, 975, 64), .round, .button),
            item(.tempo, "TEMPO", self.span(x: 570, y0: 830, y1: 1000, width: 40), .rectangle, .verticalSlider),
        ]
        let columns: [CGFloat] = [333, 389, 445, 500]
        for (index, name) in ["HOT CUE", "PAD FX1", "BEAT JUMP", "SAMPLER"].enumerated() {
            items.append(item(.padMode(name), name, self.centred(columns[index], 874, 46, 18), .rectangle, .button))
        }
        for (row, y) in [CGFloat(932), 988].enumerated() {
            for (column, x) in columns.enumerated() {
                let pad = row * 4 + column + 1
                items.append(item(.pad(pad), "\(pad)", self.centred(x, y, 50), .rectangle, .pad))
            }
        }
        return items
    }

    private static func mixerItems() -> [Item] {
        func item(_ control: MixerControl, _ label: String, _ rect: CGRect, _ shape: Shape, _ style: Style) -> Item {
            Item(control: .mixer(control), label: label, rect: rect, shape: shape, style: style)
        }
        func inactive(_ label: String, _ rect: CGRect, _ style: Style = .knob) -> Item {
            Item(control: .inactive(label), label: label, rect: rect, shape: .round, style: style)
        }
        var items = [
            item(.load(0), "LOAD", self.centred(731, 424, 40, 16), .rectangle, .button),
            item(.load(1), "LOAD", self.centred(894, 424, 40, 16), .rectangle, .button),
            item(.browse, "", self.centred(812, 414, 40), .round, .knob),
            item(.crossfader, "", CGRect(x: 760 - self.origin.x, y: 1005 - self.origin.y - 15, width: 110, height: 30), .rectangle, .horizontalSlider),
            item(.masterLevel, "MASTER LEVEL", self.centred(955, 475, 36), .round, .knob),
            item(.masterCue, "CUE", self.centred(955, 537, 38, 18), .rectangle, .button),
            item(.headphonesMix, "MIX", self.centred(669, 795, 34), .round, .knob),
            item(.headphonesLevel, "LEVEL", self.centred(669, 862, 34), .round, .knob),
            inactive("MIC LEVEL", self.centred(669, 600, 34)),
            inactive("SMART CFX", self.centred(669, 719, 34), .button),
            inactive("SMART FADER", self.centred(669, 933, 34), .button),
        ]
        for (channel, x) in [CGFloat(762), 862].enumerated() {
            let rows: [(MixerControl, String, CGFloat)] = [
                (.trim(channel), "TRIM", 472), (.hi(channel), "HI", 535), (.mid(channel), "MID", 598),
                (.low(channel), "LOW", 658), (.cfx(channel), "CFX", 720),
            ]
            for (control, label, y) in rows {
                items.append(item(control, label, self.centred(x, y, 40), .round, .knob))
            }
            items.append(item(.cue(channel), "CUE", self.centred(x, 784, 38, 18), .rectangle, .button))
            items.append(item(.fader(channel), "", self.span(x: x, y0: 830, y1: 945, width: 30), .rectangle, .verticalSlider))
            items.append(item(.meter(channel), "", self.span(x: channel == 0 ? 802 : 822, y0: 545, y1: 650, width: 8), .rectangle, .meter))
        }
        let beatFX: [(String, CGFloat, Style)] = [
            ("BEAT FX", 660, .knob), ("FX SELECT", 720, .button), ("BEAT ◄►", 784, .button),
            ("LEVEL/DEPTH", 860, .knob), ("ON/OFF", 933, .button),
        ]
        for (label, y, style) in beatFX {
            items.append(inactive(label, self.centred(955, y, 34), style))
        }
        return items
    }
}
