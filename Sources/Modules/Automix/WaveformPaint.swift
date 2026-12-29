import AppKit

/// The three colors of a waveform, from the edge to the bass core.
struct WaveformPaint {
    let edge: UInt32
    let shade: UInt32
    let core: UInt32

    /// Shades of one color. `strength` dims all three.
    static func shades(of color: NSColor, strength: CGFloat) -> WaveformPaint {
        WaveformPaint(
            edge: WaveformBitmap.pixel(color.withAlphaComponent(0.35 * strength)),
            shade: WaveformBitmap.pixel(color.withAlphaComponent(0.7 * strength)),
            core: WaveformBitmap.pixel((color.blended(withFraction: 0.55, of: .white) ?? color).withAlphaComponent(strength))
        )
    }

    /// Highs blue, mids green, bass amber.
    static func bands(strength: CGFloat) -> WaveformPaint {
        let pixel = { (hex: UInt32) in WaveformBitmap.pixel(NSColor(hex: hex).withAlphaComponent(strength)) }
        return WaveformPaint(edge: pixel(0x1C5C96), shade: pixel(0x00CD3C), core: pixel(0xFFB000))
    }
}

extension WaveformBitmap {
    /// One column around `middle`, `half` high to each side at its loudest. Both count in points from the frame's top.
    mutating func fill(
        column: Int, with heights: (edge: Float, shade: Float, core: Float), middle: CGFloat, half: CGFloat, paint: WaveformPaint
    ) {
        func rows(_ height: Float) -> Range<Int> {
            let reach = CGFloat(height) * half
            let top = Int(((middle - reach) * self.scale).rounded())
            return top ..< max(Int(((middle + reach) * self.scale).rounded()), top + 1)
        }
        // Pixels are replaced, not blended: from the outside in. Silence leaves the edge's thin line.
        self.fill(column: column, rows: rows(heights.edge), with: paint.edge)
        for (height, pixel) in [(heights.shade, paint.shade), (heights.core, paint.core)] where height > 0 {
            self.fill(column: column, rows: rows(height), with: pixel)
        }
    }
}

/// The marks on a waveform (waveforms spec § The Player's waveform).
enum WaveformMark {
    static let dropSize = CGSize(width: 7, height: 5)
    static let vocalHeight: CGFloat = 1.5

    /// A triangle that points down at `x`, with a thin line down to `lineEnd`.
    static func drawDrop(x: CGFloat, top: CGFloat, lineEnd: CGFloat? = nil, alpha: CGFloat = 1, in context: CGContext) {
        context.setFillColor(NSColor(hex: 0xFFD21A).withAlphaComponent(alpha).cgColor)
        if let lineEnd {
            context.fill(CGRect(x: x - 0.25, y: top, width: 0.5, height: lineEnd - top))
        }
        context.move(to: CGPoint(x: x - self.dropSize.width / 2, y: top))
        context.addLine(to: CGPoint(x: x + self.dropSize.width / 2, y: top))
        context.addLine(to: CGPoint(x: x, y: top + self.dropSize.height))
        context.closePath()
        context.fillPath()
    }

    static func drawVocals(_ span: ClosedRange<CGFloat>, y: CGFloat, color: NSColor, in context: CGContext) {
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: span.lowerBound, y: y, width: max(span.upperBound - span.lowerBound, 0.5), height: self.vocalHeight))
    }
}
