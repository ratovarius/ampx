import AppKit

/// The countdown, what Automix is doing, one cell per bar of the blend, and the lamp.
final class AutomixStatusView: AutomixDisplayView {
    enum Style {
        case full
        /// The collapsed window's: the countdown and the cells.
        case compact
    }

    /// The full style's two wells.
    static let countdownWell = CGRect(x: 0, y: 0, width: 108, height: 46)
    static let mixWell = CGRect(x: 114, y: 0, width: 236, height: 46)

    private(set) var readout: AutomixReadout?
    private let style: Style

    init(skin: any AmpXSkin, audioPlayer: AudioPlayer, style: Style) {
        self.style = style
        super.init(skin: skin, audioPlayer: audioPlayer)
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.staticText)
        self.setAccessibilityLabel("Automix status")
    }

    override func show(_ clock: MixClock, at _: TimeInterval) {
        let readout = AutomixReadout(clock: clock).rounded
        guard readout != self.readout else { return }
        self.readout = readout
        self.needsDisplay = true
    }

    override func accessibilityValue() -> Any? {
        guard let readout = self.readout else { return nil }
        return [readout.label, readout.seconds.map(Self.time) ?? "", readout.line, readout.detail]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private static func time(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    // MARK: - Drawing

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let readout = self.readout else { return }
        let scale = self.window?.backingScaleFactor ?? 2
        switch self.style {
        case .full:
            self.skin.displayWell(Self.countdownWell, in: context, backingScale: scale)
            self.text(readout.label, x: 8, baseline: 11.5, size: 9, color: self.skin.textDim, in: context)
            self.drawTime(readout.seconds, in: CGRect(x: 8, y: 16, width: 92, height: 23), digit: 12.5, context: context)

            self.skin.displayWell(Self.mixWell, in: context, backingScale: scale)
            self.text(readout.line, x: 122, baseline: 12, size: 11, color: self.skin.green, in: context)
            self.drawCells(readout, in: CGRect(x: 122, y: 17.5, width: 220, height: 9), context: context)
            let detail = readout.isWarning ? self.skin.orange : self.skin.textDim
            self.text(readout.detail, x: 122, baseline: 39, size: 9.5, color: detail, in: context)
            self.drawLamp(readout, in: context)
        case .compact:
            self.skin.displayWell(CGRect(x: 0, y: 0, width: 94, height: 20), in: context, backingScale: scale)
            let label = readout.label.replacingOccurrences(of: "BASS ", with: "")
                .replacingOccurrences(of: "MIX ENDS", with: "ENDS").replacingOccurrences(of: "TRACK ", with: "")
            self.text(label, x: 6, baseline: 13.2, size: 9, color: self.skin.textDim, in: context)
            self.drawTime(readout.seconds, in: CGRect(x: 46, y: 3.5, width: 43.5, height: 13), digit: 7.5, context: context)

            self.skin.displayWell(CGRect(x: 100, y: 0, width: 186, height: 20), in: context, backingScale: scale)
            self.drawCells(readout, in: CGRect(x: 105.5, y: 5.75, width: 175, height: 8.5), context: context)
        }
    }

    private func text(_ text: String, x: CGFloat, baseline: CGFloat, size: CGFloat, color: NSColor, in context: CGContext) {
        AmpXLabel(text: text, color: color, fontSize: size).draw(x: x, baseline: baseline, context: context, skin: self.skin)
    }

    private func drawTime(_ seconds: Int?, in rect: CGRect, digit width: CGFloat, context: CGContext) {
        let stroke = rect.height * 0.12
        let digits = AmpXSegmentDigits(skin: self.skin, metrics: .init(
            digitSize: CGSize(width: width, height: rect.height), gap: width * 0.3, colonWidth: stroke, minusWidth: 0,
            stroke: stroke, joint: rect.height * 0.02, colonDot: CGSize(width: stroke, height: stroke)
        ))
        let text = seconds.map(Self.time) ?? ""
        digits.drawUnlit(behind: text, in: rect, context: context)
        digits.draw(text, in: rect, context: context)
    }

    private func drawCells(_ readout: AutomixReadout, in rect: CGRect, context: CGContext) {
        let gap: CGFloat = 2
        let width = (rect.width - CGFloat(readout.cells - 1) * gap) / CGFloat(readout.cells)
        for index in 0 ..< readout.cells {
            let cell = CGRect(x: rect.minX + CGFloat(index) * (width + gap), y: rect.minY, width: width, height: rect.height)
            let color = self.color(ofCell: index, readout)
            context.setFillColor(color.withAlphaComponent(0.16).cgColor)
            context.fill(cell)
            let filled = min(max(readout.filled - Double(index), 0), 1)
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: cell.minX, y: cell.minY, width: width * CGFloat(filled), height: cell.height))
        }
        if let swap = readout.swapCell {
            context.setFillColor(Self.swapColor.cgColor)
            let x = rect.minX + CGFloat(swap) * (width + gap) - gap / 2
            context.fill(CGRect(x: x - 0.6, y: rect.minY - 2, width: 1.2, height: rect.height + 4))
        }
    }

    /// Up to the change of the leading track in the playing track's colour, then in the next one's.
    private func color(ofCell index: Int, _ readout: AutomixReadout) -> NSColor {
        switch readout.lamp {
        case .off: self.skin.textDim
        case .warning: self.skin.orange
        case .on: index < readout.leadCells ? self.skin.green : Self.nextColor
        }
    }

    private func drawLamp(_ readout: AutomixReadout, in context: CGContext) {
        guard !readout.lampText.isEmpty else { return }
        let (lamp, color): (AmpXLamp, NSColor) = switch readout.lamp {
        case .off: (.off, self.skin.textDim)
        case .on: (.on, self.skin.text)
        case .warning: (.busy, self.skin.orange)
        }
        lamp.draw(in: CGRect(x: 358, y: 34, width: 8, height: 8), context: context)
        self.text(readout.lampText, x: 371, baseline: 41.5, size: 10, color: color, in: context)
    }
}
