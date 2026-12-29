import AppKit

/// The countdown, the section with one cell per bar, and the lamps.
final class RekordboxStatusView: RekordboxDisplayView {
    enum Style {
        case full
        /// The collapsed window's: the countdown and the cells.
        case compact
    }

    private let style: Style

    init(skin: any AmpXSkin, style: Style) {
        self.style = style
        super.init(skin: skin)
        self.setAccessibilityLabel("Rekordbox status")
    }

    override func accessibilityValue() -> Any? {
        guard let readout = self.readout else { return nil }
        return [
            readout.countdownLabel, readout.seconds.map(Self.countdown) ?? "", readout.line, readout.detail, readout.lampText, readout.look,
        ].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let readout = self.readout else { return }
        let scale = self.window?.backingScaleFactor ?? 2
        switch self.style {
        case .full:
            self.skin.displayWell(CGRect(x: 0, y: 0, width: 107, height: 45), in: context, backingScale: scale)
            self.drawText(readout.countdownLabel, x: 8, baseline: 12, size: 9, color: self.skin.textDim, in: context)
            self.drawCountdown(readout.seconds, in: CGRect(x: 8, y: 18, width: 91, height: 21), digit: 11.5, context: context)

            self.skin.displayWell(CGRect(x: 114, y: 0, width: 236, height: 45), in: context, backingScale: scale)
            self.drawText(readout.line, x: 122, baseline: 13, size: 11.5, color: self.color(readout.lineTone), in: context)
            self.drawCells(readout, in: CGRect(x: 122, y: 18, width: 220, height: 9), context: context)
            self.drawText(readout.detail, x: 122, baseline: 39, size: 9.5, color: self.skin.textDim, in: context)

            self.drawLamp(readout.lamp, readout.lampText, baseline: 12, in: context)
            self.drawLamp(readout.lookIsLit ? .on : .off, readout.look, baseline: 28, in: context)
        case .compact:
            self.skin.displayWell(CGRect(x: 0, y: 0, width: 94, height: 20), in: context, backingScale: scale)
            let label = readout.countdownLabel.replacingOccurrences(of: "TRACK ", with: "").replacingOccurrences(of: " IN", with: "")
            self.drawText(label, x: 6, baseline: 13.2, size: 9, color: self.skin.textDim, in: context)
            self.drawCountdown(readout.seconds, in: CGRect(x: 46, y: 3.5, width: 43.5, height: 13), digit: 7.5, context: context)

            self.skin.displayWell(CGRect(x: 100, y: 0, width: 162, height: 20), in: context, backingScale: scale)
            self.drawCells(readout, in: CGRect(x: 105.5, y: 5.75, width: 151, height: 8.5), context: context)
        }
    }

    private func drawCells(_ readout: RekordboxReadout, in rect: CGRect, context: CGContext) {
        self.drawCells(readout.cells, filled: readout.filled, in: rect, context: context) { _ in self.skin.green }
    }

    private func drawLamp(_ tone: RekordboxReadout.Tone, _ text: String, baseline: CGFloat, in context: CGContext) {
        let lamp: AmpXLamp = switch tone {
        case .off: .off
        case .on: .on
        case .warning: .busy
        }
        lamp.draw(in: CGRect(x: 358.5, y: baseline - 7.5, width: 8, height: 8), context: context)
        self.drawText(text, x: 371, baseline: baseline, size: 10, color: tone == .off ? self.skin.textDim : self.skin.text, in: context)
    }
}
