import AppKit
import CoreGraphics

struct ClassicModernSkin: AmpXSkin {
    let background = NSColor(srgbRed: 0.043, green: 0.059, blue: 0.094, alpha: 1)
    let panel = NSColor(srgbRed: 0.082, green: 0.106, blue: 0.161, alpha: 1)
    let panelLight = NSColor(srgbRed: 0.125, green: 0.157, blue: 0.227, alpha: 1)
    let border = NSColor(srgbRed: 0.231, green: 0.275, blue: 0.361, alpha: 1)
    let borderHighlight = NSColor(srgbRed: 0.396, green: 0.443, blue: 0.529, alpha: 1)
    let borderDark = NSColor(srgbRed: 0.035, green: 0.047, blue: 0.078, alpha: 1)
    let text = NSColor(srgbRed: 0.902, green: 0.929, blue: 0.969, alpha: 1)
    let textDim = NSColor(srgbRed: 0.545, green: 0.588, blue: 0.667, alpha: 1)
    let selection = NSColor(srgbRed: 0.13, green: 0.18, blue: 0.29, alpha: 1)
    let green = NSColor(hex: 0x00FF32)
    let yellow = NSColor(hex: 0xFFD21A)
    let orange = NSColor(hex: 0xFF9D00)
    let display = NSColor(hex: 0x000000)
    let gold = NSColor(srgbRed: 0.749, green: 0.627, blue: 0.322, alpha: 1)
    let goldLight = NSColor(srgbRed: 1.0, green: 0.953, blue: 0.286, alpha: 1)
    // Light ink on the Midnight Hardware navy face.
    let faceInk = NSColor(srgbRed: 238 / 255, green: 243 / 255, blue: 252 / 255, alpha: 1)
    let faceInkDim = NSColor(srgbRed: 128 / 255, green: 141 / 255, blue: 163 / 255, alpha: 1)
    // The navy face is dark enough for the bright accents themselves.
    let faceGreen = NSColor(hex: 0x00FF32)
    let faceAmber = NSColor(hex: 0xFFD21A)
    let faceOrange = NSColor(hex: 0xFF9D00)

    func font(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        AmpXFonts.font(size: size, weight: weight)
    }

    func bevel(_ rect: CGRect, in context: CGContext, backingScale: CGFloat) {
        self.raisedFace(rect, style: .surface, in: context, backingScale: backingScale)
    }

    func inset(_ rect: CGRect, in context: CGContext, backingScale: CGFloat) {
        let inner = AmpXPixelGrid.strokeRect(rect.insetBy(dx: 1, dy: 1), lineWidth: 1, backingScale: backingScale)
        context.setFillColor(self.panel.cgColor)
        context.fill(inner)

        context.setStrokeColor(self.borderDark.cgColor)
        context.setLineWidth(1 / backingScale)
        context.stroke(inner)
    }

    func accentLine(_ rect: CGRect, in context: CGContext, backingScale: CGFloat) {
        let line = CGRect(
            x: AmpXPixelGrid.align(rect.minX, backingScale: backingScale),
            y: AmpXPixelGrid.align(rect.minY, backingScale: backingScale),
            width: rect.width,
            height: max(1 / backingScale, AmpXPixelGrid.align(rect.height, backingScale: backingScale))
        )
        context.setFillColor(self.yellow.cgColor)
        context.fill(line)
    }

    // MARK: - Layered materials (edge bands sampled from ReferenceMeasurementsV2 edge profiles)

    func displayWell(_ rect: CGRect, in context: CGContext, backingScale: CGFloat) {
        let well = self.snapped(rect, backingScale: backingScale)
        let unit = self.bandUnit(for: well)
        context.setFillColor(Palette.wellBlack.cgColor)
        context.fill(well)
        self.drawBands(in: well, unit: unit, context: context, edges: Edges(
            top: [rgb(35, 43, 69), rgb(52, 64, 92), rgb(28, 35, 55)],
            left: [rgb(38, 48, 72), rgb(50, 62, 88), rgb(24, 31, 50)],
            bottom: [rgb(56, 68, 96), rgb(44, 55, 80), rgb(16, 20, 32)],
            right: [rgb(50, 62, 88), rgb(44, 55, 80), rgb(20, 26, 42)]
        ))
    }

    func panelFrame(_ rect: CGRect, contentFrame: CGRect?, in context: CGContext, backingScale: CGFloat) {
        let panelRect = self.snapped(rect, backingScale: backingScale)
        context.setFillColor(Palette.panel.cgColor)
        context.fill(panelRect)
        self.drawBands(in: panelRect, unit: 0.5, context: context, edges: Frame.rim)

        guard let contentFrame else { return }
        let frame = self.snapped(contentFrame, backingScale: backingScale)
        let gap = frame.insetBy(dx: -0.5, dy: -0.5)
        context.addPath(self.roundedPath(gap, radius: Frame.radius + 0.5))
        context.setFillColor(rgb(6, 9, 18).cgColor)
        context.fillPath()
        context.saveGState()
        context.addPath(self.roundedPath(frame, radius: Frame.radius))
        context.clip()
        self.drawGradient(
            in: frame,
            stops: [(0, rgb(29, 40, 65)), (1, rgb(23, 32, 54))],
            context: context
        )
        context.restoreGState()
        self.drawRoundedBands(in: frame, radius: Frame.radius, unit: 0.5, context: context, edges: Frame.bead)
    }

    /// Every side has the same number of bands, so the bands meet at the corners.
    private enum Frame {
        static let radius: CGFloat = 2
        static let rim = Edges(
            top: [rgb(30, 37, 52), rgb(104, 120, 150), rgb(78, 92, 122), rgb(64, 78, 107), rgb(48, 60, 86), rgb(12, 17, 30)],
            left: [rgb(28, 35, 50), rgb(92, 107, 136), rgb(70, 84, 112), rgb(59, 72, 100), rgb(46, 57, 82), rgb(13, 18, 31)],
            bottom: [rgb(8, 12, 22), rgb(38, 48, 70), rgb(48, 60, 85), rgb(54, 67, 94), rgb(66, 80, 108), rgb(34, 44, 66)],
            right: [rgb(10, 14, 25), rgb(42, 52, 75), rgb(52, 64, 90), rgb(56, 69, 96), rgb(63, 76, 104), rgb(31, 41, 62)]
        )
        static let bead = Edges(
            top: [rgb(66, 80, 107), rgb(112, 129, 160), rgb(82, 97, 126), rgb(44, 55, 80), rgb(13, 19, 34)],
            left: [rgb(60, 73, 99), rgb(101, 117, 147), rgb(75, 89, 117), rgb(42, 53, 77), rgb(15, 21, 37)],
            bottom: [rgb(40, 50, 73), rgb(72, 86, 115), rgb(98, 113, 143), rgb(60, 73, 99), rgb(30, 40, 62)],
            right: [rgb(43, 54, 78), rgb(77, 91, 121), rgb(93, 108, 138), rgb(57, 70, 96), rgb(28, 38, 59)]
        )
    }

    /// Midnight Hardware: one navy key material for every button and handle. Hover lifts the face and
    /// brightens the bevel; a press reverses the light and shadow.
    private enum Hardware {
        static let radius: CGFloat = 2
        static let face: [(CGFloat, NSColor)] = [(0, rgb(49, 64, 89)), (0.48, rgb(39, 53, 78)), (1, rgb(30, 42, 64))]
        static let hovered: [(CGFloat, NSColor)] = [(0, rgb(78, 95, 124)), (0.48, rgb(64, 80, 108)), (1, rgb(50, 64, 90))]
        static let pressed: [(CGFloat, NSColor)] = [(0, rgb(24, 36, 56)), (0.48, rgb(31, 45, 69)), (1, rgb(39, 54, 79))]
        static let edges = Edges(
            top: [rgb(6, 9, 16), rgb(93, 112, 141), rgb(62, 79, 106)],
            left: [rgb(6, 9, 16), rgb(76, 95, 124), rgb(52, 69, 96)],
            bottom: [rgb(3, 5, 13), rgb(12, 20, 35), rgb(23, 34, 53)],
            right: [rgb(3, 5, 13), rgb(17, 28, 45), rgb(31, 44, 65)]
        )
        static let menuFace: [(CGFloat, NSColor)] = [(0, rgb(252, 165, 48)), (0.5, rgb(245, 150, 36)), (1, rgb(232, 126, 22))]
        static let menuHovered: [(CGFloat, NSColor)] = [(0, rgb(255, 173, 56)), (1, rgb(240, 134, 30))]
        static let menuPressed: [(CGFloat, NSColor)] = [(0, rgb(220, 133, 25)), (1, rgb(200, 103, 15))]
        static let menuEdges = Edges(
            top: [rgb(6, 6, 7), rgb(125, 116, 61), rgb(255, 230, 99), rgb(242, 170, 48)],
            left: [rgb(6, 6, 7), rgb(196, 138, 52), rgb(250, 190, 80)],
            bottom: [rgb(11, 6, 14), rgb(122, 46, 14), rgb(203, 80, 9), rgb(200, 93, 13)],
            right: [rgb(11, 6, 14), rgb(150, 70, 15), rgb(215, 110, 20)]
        )
        static let hoverBands: CGFloat = 1.7
    }

    func raisedFace(_ rect: CGRect, style: AmpXFaceStyle, in context: CGContext, backingScale: CGFloat) {
        let face = self.snapped(rect, backingScale: backingScale)
        context.saveGState()
        context.addPath(CGPath(roundedRect: face, cornerWidth: Hardware.radius, cornerHeight: Hardware.radius, transform: nil))
        context.clip()

        switch style {
        case .normal:
            self.drawGradient(in: face, stops: Hardware.face, context: context)
            self.drawBands(in: face, unit: 0.5, context: context, edges: Hardware.edges)
        case .hovered:
            self.drawGradient(in: face, stops: Hardware.hovered, context: context)
            self.drawBands(in: face, unit: 0.5, context: context, edges: Hardware.edges.scaled(Hardware.hoverBands))
        case .pressed:
            self.drawGradient(in: face, stops: Hardware.pressed, context: context)
            self.drawBands(in: face, unit: 0.5, context: context, edges: Hardware.edges.recessed)
        case .menu:
            self.drawGradient(in: face, stops: Hardware.menuFace, context: context)
            self.drawBands(in: face, unit: 0.5, context: context, edges: Hardware.menuEdges)
        case .menuHovered:
            self.drawGradient(in: face, stops: Hardware.menuHovered, context: context)
            self.drawBands(in: face, unit: 0.5, context: context, edges: Hardware.menuEdges.scaled(Hardware.hoverBands))
        case .menuPressed:
            self.drawGradient(in: face, stops: Hardware.menuPressed, context: context)
            self.drawBands(in: face, unit: 0.5, context: context, edges: Hardware.menuEdges.recessed)
        case .surface:
            self.drawGradient(
                in: face,
                stops: [(0, rgb(39, 51, 76)), (1, rgb(31, 42, 64))],
                context: context
            )
            self.drawBands(in: face, unit: 0.5, context: context, edges: Edges(
                top: [rgb(6, 9, 16), rgb(25, 29, 40), rgb(110, 125, 150), rgb(111, 131, 159), rgb(89, 105, 129)],
                left: [rgb(6, 9, 16), rgb(60, 70, 90), rgb(98, 113, 139), rgb(58, 70, 94)],
                bottom: [rgb(3, 5, 13), rgb(1, 2, 8), rgb(7, 14, 26), rgb(15, 25, 41), rgb(16, 23, 40), rgb(21, 28, 46)],
                right: [rgb(3, 5, 12), rgb(14, 20, 34), rgb(26, 35, 52)]
            ))
        }
        context.restoreGState()
    }

    func headerRule(_ rect: CGRect, in context: CGContext, backingScale: CGFloat) {
        let lineHeight = rect.height * 3.5 / 9.5
        let upper = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: lineHeight)
        let lower = CGRect(x: rect.minX, y: rect.maxY - lineHeight, width: rect.width, height: lineHeight)
        self.fillRows(in: self.snapped(upper, backingScale: backingScale), colors: [
            rgb(108, 116, 122), rgb(247, 250, 254), rgb(212, 193, 133), rgb(133, 93, 8),
            rgb(215, 194, 100), rgb(255, 255, 242), rgb(182, 185, 175),
        ], context: context)
        self.fillRows(in: self.snapped(lower, backingScale: backingScale), colors: [
            rgb(29, 33, 43), rgb(216, 218, 223), rgb(240, 224, 160), rgb(167, 112, 12),
            rgb(212, 150, 5), rgb(253, 220, 46), rgb(202, 178, 73),
        ], context: context)
    }

    func dotGrid(_ rect: CGRect, in context: CGContext) {
        context.saveGState()
        context.clip(to: rect)
        context.setFillColor(rgb(26, 33, 45).cgColor)
        var y = rect.minY + 1.15
        while y < rect.maxY {
            var x = rect.minX + 1.35
            while x < rect.maxX {
                context.fill(CGRect(x: x, y: y, width: 1.5, height: 2))
                x += 4.25
            }
            y += 5
        }
        context.restoreGState()
    }

    func sliderTrack(
        _ rect: CGRect,
        fill: AmpXTrackFill,
        fraction: Double,
        in context: CGContext,
        backingScale: CGFloat
    ) {
        let track = self.snapped(rect, backingScale: backingScale)
        let ramp = AmpXSliderColorRamp.color(for: fill, fraction: fraction)
        let color = TrackColor(r: ramp.r, g: ramp.g, b: ramp.b)
        // Winamp's full-width bar: the ramp color spans the whole track; only its color follows the value.
        self.drawTrackShell(track, context: context) { inner in
            self.drawGradient(in: inner, stops: [
                (0, rgb(color.r * 0.88, color.g * 0.85, color.b)),
                (0.2, rgb(color.r, color.g, color.b)),
                (0.8, rgb(color.r, color.g, color.b)),
                (1, rgb(min(255, color.r + 8), min(255, color.g + 50), min(255, color.b + 110))),
            ], context: context)
        }
    }

    func seekWell(_: CGRect, track: CGRect, in context: CGContext, backingScale: CGFloat) {
        self.neutralTrack(track, in: context, backingScale: backingScale)
    }

    func neutralTrack(_ rect: CGRect, in context: CGContext, backingScale: CGFloat) {
        self.drawTrackShell(self.snapped(rect, backingScale: backingScale), context: context) { inner in
            self.drawGradient(in: inner, stops: [(0, rgb(12, 18, 33)), (1, rgb(17, 26, 44))], context: context)
        }
    }

    /// Shared track construction: a 0.5 pt steel ring, a lower lip 1 pt down, a black channel and the fill
    /// inset 1.5 pt, all on the 2 pt key radius.
    private func drawTrackShell(_ track: CGRect, context: CGContext, fill: (CGRect) -> Void) {
        let radius = Hardware.radius
        context.addPath(self.roundedPath(track.insetBy(dx: -0.5, dy: -0.5), radius: radius + 0.5))
        context.setFillColor(rgb(58, 70, 90).cgColor)
        context.fillPath()
        context.addPath(self.roundedPath(track.offsetBy(dx: 0, dy: 1), radius: radius))
        context.setFillColor(rgb(88, 106, 130).cgColor)
        context.fillPath()
        context.addPath(self.roundedPath(track, radius: radius))
        context.setFillColor(rgb(2, 3, 6).cgColor)
        context.fillPath()

        let inner = track.insetBy(dx: 1.5, dy: 1.5)
        guard inner.width > 0, inner.height > 0 else { return }
        context.saveGState()
        context.addPath(self.roundedPath(inner, radius: 0.5))
        context.clip()
        fill(inner)
        context.restoreGState()
    }

    /// Seek and scrollbar handles are keys with three grip cuts across their travel; value sliders carry the slotted cap.
    func metallicThumb(
        _ rect: CGRect,
        material: AmpXThumbMaterial,
        style: AmpXFaceStyle,
        in context: CGContext,
        backingScale: CGFloat
    ) {
        let thumb = self.snapped(rect, backingScale: backingScale)
        if material == .cap || material == .levelCap {
            self.drawCap(thumb, vertical: material.travelsVertically, style: style, context: context)
            return
        }
        self.raisedFace(thumb, style: style, in: context, backingScale: backingScale)
        let sink: CGFloat = style.isPressed ? AmpXButton.pressedInkOffset : 0
        context.setFillColor(self.faceInk.cgColor)
        for offset: CGFloat in [-3, 0, 3] {
            let cut = material.travelsVertically
                ? CGRect(x: thumb.midX - 4, y: thumb.midY + offset - 0.5 + sink, width: 8, height: 1)
                : CGRect(x: thumb.midX + offset - 0.5, y: thumb.midY - 4 + sink, width: 1, height: 8)
            if material == .engraved || material == .steelLevel {
                let pixel = 1 / backingScale
                context.setFillColor(self.borderDark.cgColor)
                context.fill(cut)
                context.setFillColor(self.faceInkDim.cgColor)
                let highlight = material.travelsVertically
                    ? CGRect(x: cut.minX + pixel, y: cut.maxY, width: cut.width, height: pixel)
                    : CGRect(x: cut.maxX, y: cut.minY + pixel, width: pixel, height: cut.height)
                context.fill(highlight)
            } else {
                context.fill(cut)
            }
        }
    }

    // MARK: - Band drawing

    private struct TrackColor {
        var r: CGFloat
        var g: CGFloat
        var b: CGFloat
    }

    private struct Edges {
        var top: [NSColor]
        var left: [NSColor]
        var bottom: [NSColor]
        var right: [NSColor]

        var recessed: Edges {
            Edges(top: self.bottom, left: self.right, bottom: self.top, right: self.left)
        }

        /// Every band's RGB multiplied by `factor`, clamped to 1.
        func scaled(_ factor: CGFloat) -> Edges {
            func scale(_ colors: [NSColor]) -> [NSColor] {
                colors.map { color in
                    let c = color.usingColorSpace(.sRGB) ?? color
                    return NSColor(
                        srgbRed: min(1, c.redComponent * factor),
                        green: min(1, c.greenComponent * factor),
                        blue: min(1, c.blueComponent * factor),
                        alpha: c.alphaComponent
                    )
                }
            }
            return Edges(top: scale(self.top), left: scale(self.left), bottom: scale(self.bottom), right: scale(self.right))
        }
    }

    private enum Palette {
        static let panel = rgb(19, 27, 45)
        static let wellBlack = rgb(3, 5, 7)
    }

    private func bandUnit(for rect: CGRect) -> CGFloat {
        min(0.5, min(rect.width, rect.height) / 12)
    }

    /// Draws edge bands from the outside inward; each band is `unit` points wide.
    private func drawBands(in rect: CGRect, unit: CGFloat, context: CGContext, edges: Edges) {
        for (index, color) in edges.left.enumerated() {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: rect.minX + CGFloat(index) * unit, y: rect.minY, width: unit, height: rect.height))
        }
        for (index, color) in edges.right.enumerated() {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: rect.maxX - CGFloat(index + 1) * unit, y: rect.minY, width: unit, height: rect.height))
        }
        for (index, color) in edges.top.enumerated() {
            let inset = CGFloat(index) * unit
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: rect.minX + inset, y: rect.minY + inset, width: rect.width - inset * 2, height: unit))
        }
        for (index, color) in edges.bottom.enumerated() {
            let inset = CGFloat(index) * unit
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: rect.minX + inset, y: rect.maxY - inset - unit, width: rect.width - inset * 2, height: unit))
        }
    }

    /// Draws edge bands that follow a rounded outline, so each band runs unbroken around the corners.
    private func drawRoundedBands(in rect: CGRect, radius: CGFloat, unit: CGFloat, context: CGContext, edges: Edges) {
        let corner = Int((radius / unit).rounded(.up)) + 1
        let bands = zip(zip(edges.top, edges.left), zip(edges.bottom, edges.right))
        for (index, ((top, left), (bottom, right))) in bands.enumerated() {
            let inset = CGFloat(index) * unit
            let band = rect.insetBy(dx: inset, dy: inset)
            context.saveGState()
            context.addPath(self.roundedPath(band, radius: radius - inset))
            context.addPath(self.roundedPath(band.insetBy(dx: unit, dy: unit), radius: radius - inset - unit))
            context.clip(using: .evenOdd)
            self.drawBands(in: band, unit: unit, context: context, edges: Edges(
                top: Array(repeating: top, count: corner),
                left: Array(repeating: left, count: corner),
                bottom: Array(repeating: bottom, count: corner),
                right: Array(repeating: right, count: corner)
            ))
            context.restoreGState()
        }
    }

    private func roundedPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let r = max(0, min(radius, rect.width / 2, rect.height / 2))
        return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    private func fillRows(in rect: CGRect, colors: [NSColor], context: CGContext) {
        guard !colors.isEmpty else { return }
        let rowHeight = rect.height / CGFloat(colors.count)
        for (index, color) in colors.enumerated() {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: rect.minX, y: rect.minY + CGFloat(index) * rowHeight, width: rect.width, height: rowHeight))
        }
    }

    private func drawGradient(in rect: CGRect, stops: [(CGFloat, NSColor)], horizontal: Bool = false, context: CGContext) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: stops.map(\.1.cgColor) as CFArray,
            locations: stops.map(\.0)
        ) else { return }
        context.saveGState()
        context.clip(to: rect)
        context.drawLinearGradient(
            gradient,
            start: horizontal ? CGPoint(x: rect.minX, y: rect.midY) : CGPoint(x: rect.midX, y: rect.minY),
            end: horizontal ? CGPoint(x: rect.maxX, y: rect.midY) : CGPoint(x: rect.midX, y: rect.maxY),
            options: []
        )
        context.restoreGState()
    }

    private func snapped(_ rect: CGRect, backingScale: CGFloat) -> CGRect {
        let minX = AmpXPixelGrid.align(rect.minX, backingScale: backingScale)
        let minY = AmpXPixelGrid.align(rect.minY, backingScale: backingScale)
        return CGRect(
            x: minX,
            y: minY,
            width: AmpXPixelGrid.align(rect.maxX, backingScale: backingScale) - minX,
            height: AmpXPixelGrid.align(rect.maxY, backingScale: backingScale) - minY
        )
    }
}

// MARK: - Slotted slider cap

extension ClassicModernSkin {
    /// Winamp block: a raised key with a sunken slot across its travel, casting a soft shadow on the track.
    private enum Cap {
        static let face: [(CGFloat, NSColor)] = [(0, rgb(78, 95, 125)), (0.5, rgb(52, 67, 94)), (1, rgb(35, 47, 70))]
        static let hovered: [(CGFloat, NSColor)] = [(0, rgb(98, 119, 156)), (0.5, rgb(65, 84, 118)), (1, rgb(44, 59, 88))]
        static let pressed: [(CGFloat, NSColor)] = [(0, rgb(30, 40, 60)), (0.5, rgb(44, 57, 80)), (1, rgb(66, 81, 106))]
        static let edges = Edges(
            top: [rgb(4, 6, 12), rgb(118, 135, 165)],
            left: [rgb(4, 6, 12), rgb(118, 135, 165)],
            bottom: [rgb(4, 6, 12), rgb(24, 33, 50)],
            right: [rgb(4, 6, 12), rgb(24, 33, 50)]
        )
        static let slot = Edges(
            top: [rgb(7, 10, 19)], left: [rgb(7, 10, 19)], bottom: [rgb(108, 126, 157)], right: [rgb(108, 126, 157)]
        )
        static let shadow: [(offset: CGFloat, alpha: CGFloat)] = [(2.5, 0.16), (2, 0.2), (1.5, 0.26), (1, 0.34)]
    }

    private func drawCap(_ cap: CGRect, vertical: Bool, style: AmpXFaceStyle, context: CGContext) {
        for layer in Cap.shadow {
            context.addPath(self.roundedPath(cap.offsetBy(dx: layer.offset * 0.35, dy: layer.offset), radius: 2.5))
            context.setFillColor(NSColor.black.withAlphaComponent(layer.alpha).cgColor)
            context.fillPath()
        }
        let (face, edges) = switch style {
        case .pressed: (Cap.pressed, Cap.edges.recessed)
        case .hovered: (Cap.hovered, Cap.edges.scaled(1.25))
        default: (Cap.face, Cap.edges)
        }
        context.saveGState()
        context.addPath(self.roundedPath(cap, radius: Hardware.radius))
        context.clip()
        self.drawGradient(in: cap, stops: face, horizontal: !vertical, context: context)
        self.drawBands(in: cap, unit: 0.5, context: context, edges: edges)
        let sink: CGFloat = style.isPressed ? AmpXButton.pressedInkOffset : 0
        let slot = cap.insetBy(dx: vertical ? 4 : cap.width / 2 - 2.5, dy: vertical ? cap.height / 2 - 2.5 : 4)
            .offsetBy(dx: 0, dy: sink)
        context.setFillColor(rgb(20, 28, 45).cgColor)
        context.fill(slot)
        self.drawBands(in: slot, unit: 0.5, context: context, edges: Cap.slot)
        context.restoreGState()
    }
}

// MARK: - Equalizer level sliders

extension ClassicModernSkin {
    private struct LevelRGB {
        var r: CGFloat
        var g: CGFloat
        var b: CGFloat

        func mixed(with other: LevelRGB, _ t: CGFloat) -> LevelRGB {
            LevelRGB(r: self.r + (other.r - self.r) * t, g: self.g + (other.g - self.g) * t, b: self.b + (other.b - self.b) * t)
        }

        var color: NSColor {
            rgb(self.r, self.g, self.b)
        }
    }

    func levelTrack(_ slot: CGRect, decibels: Double, in context: CGContext, backingScale: CGFloat) {
        let color = self.levelColor(decibels: decibels)
        let bottom = LevelRGB(r: color.r, g: color.g * 0.96, b: color.b * 0.5)
        self.drawTrackShell(self.snapped(slot, backingScale: backingScale), context: context) { bar in
            self.drawGradient(in: bar, stops: [
                (0, rgb(color.r, color.g, min(255, color.b + 40))),
                (0.05, color.color),
                (1, bottom.color),
            ], context: context)
            self.drawGradient(in: bar, stops: [
                (0, NSColor.black.withAlphaComponent(0.42)),
                (0.25, NSColor.black.withAlphaComponent(0.16)),
                (0.55, NSColor.black.withAlphaComponent(0.12)),
                (1, NSColor.black.withAlphaComponent(0.26)),
            ], horizontal: true, context: context)
        }
    }

    /// Bar hue by gain: shared slider green at −12 dB, yellow near 0, and shared red at +12 dB.
    private func levelColor(decibels: Double) -> LevelRGB {
        let minimum = AmpXSliderColorRamp.green
        let maximum = AmpXSliderColorRamp.red
        let stops: [(decibels: Double, color: LevelRGB)] = [
            (-12, LevelRGB(r: minimum.r, g: minimum.g, b: minimum.b)), (-6, LevelRGB(r: 200, g: 236, b: 50)),
            (-3.2, LevelRGB(r: 204, g: 230, b: 42)), (-2.3, LevelRGB(r: 250, g: 222, b: 46)),
            (-1, LevelRGB(r: 234, g: 220, b: 40)), (0, LevelRGB(r: 238, g: 218, b: 36)),
            (0.4, LevelRGB(r: 241, g: 214, b: 33)), (0.8, LevelRGB(r: 253, g: 192, b: 70)),
            (1.7, LevelRGB(r: 250, g: 206, b: 50)), (3, LevelRGB(r: 251, g: 168, b: 30)),
            (12, LevelRGB(r: maximum.r, g: maximum.g, b: maximum.b)),
        ]
        let value = min(max(decibels, -12), 12)
        for (lower, upper) in zip(stops, stops.dropFirst()) where value <= upper.decibels {
            let t = CGFloat((value - lower.decibels) / (upper.decibels - lower.decibels))
            return lower.color.mixed(with: upper.color, t)
        }
        return stops[stops.count - 1].color
    }
}

private func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
    NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
}

private extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        self.init(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}
