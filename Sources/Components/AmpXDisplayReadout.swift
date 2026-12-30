import AppKit

/// What the Automix and Rekordbox windows draw alike in their display wells.
extension AmpXContinuousView {
    static func countdown(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    func drawText(
        _ text: String, x: CGFloat, baseline: CGFloat, size: CGFloat, color: NSColor, alignment: NSTextAlignment = .left,
        in context: CGContext
    ) {
        AmpXLabel(text: text, color: color, fontSize: size, alignment: alignment)
            .draw(x: x, baseline: baseline, context: context, skin: self.skin)
    }

    /// Minutes and seconds in seven segments, right aligned; nil leaves them unlit.
    func drawCountdown(_ seconds: Int?, in rect: CGRect, digit width: CGFloat, context: CGContext) {
        let stroke = rect.height * 0.12
        let digits = AmpXSegmentDigits(skin: self.skin, metrics: .init(
            digitSize: CGSize(width: width, height: rect.height), gap: width * 0.3, colonWidth: stroke, minusWidth: 0,
            stroke: stroke, joint: rect.height * 0.02, colonDot: CGSize(width: stroke, height: stroke)
        ))
        let text = seconds.map(Self.countdown) ?? ""
        digits.drawUnlit(behind: text, in: rect, context: context)
        digits.draw(text, in: rect, context: context)
    }

    /// One cell per bar, the first `filled` of them lit.
    func drawCells(_ count: Int, filled: Double, in rect: CGRect, context: CGContext, color: (Int) -> NSColor) {
        for index in 0 ..< count {
            let cell = Self.cell(index, of: count, in: rect)
            let color = color(index)
            context.setFillColor(color.withAlphaComponent(0.16).cgColor)
            context.fill(cell)
            let part = min(max(filled - Double(index), 0), 1)
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: cell.minX, y: cell.minY, width: cell.width * CGFloat(part), height: cell.height))
        }
    }

    static func cell(_ index: Int, of count: Int, in rect: CGRect) -> CGRect {
        let gap: CGFloat = 2
        let width = (rect.width - CGFloat(count - 1) * gap) / CGFloat(count)
        return CGRect(x: rect.minX + CGFloat(index) * (width + gap), y: rect.minY, width: width, height: rect.height)
    }
}

extension AmpXLabel {
    /// Shortened with an ellipsis to fit `width`.
    func fitted(to width: CGFloat, skin: any AmpXSkin) -> AmpXLabel {
        guard self.measuredSize(skin: skin).width > width else { return self }
        var label = self, text = self.text
        repeat {
            text.removeLast()
            label.text = text.trimmingCharacters(in: .whitespaces) + "…"
        } while !text.isEmpty && label.measuredSize(skin: skin).width > width
        return label
    }
}
