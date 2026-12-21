import AppKit

extension PlayerModuleContent {
    /// Keep the grain fixed as metadata and playback state redraw the panel.
    private static let grain: CGImage? = {
        let side = 128
        var seed: UInt32 = 23
        let samples = (0 ..< side * side).map { _ -> UInt8 in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return UInt8(seed >> 24)
        }
        guard let provider = CGDataProvider(data: Data(samples) as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }()

    func drawChassis(in context: CGContext) {
        guard let grain = Self.grain else { return }
        context.saveGState()
        let interior = bounds.insetBy(dx: 10.5, dy: 1.5)
        context.clip(to: CGRect(
            x: interior.minX, y: interior.minY, width: interior.width,
            height: max(0, interior.height - AmpXMetrics.contentFrameInsets.bottom)
        ))
        context.setBlendMode(.overlay)
        context.setAlpha(0.016)
        context.draw(grain, in: CGRect(x: 0, y: 0, width: 64, height: 64), byTiling: true)
        context.restoreGState()
    }

    func drawSliderGuides(in context: CGContext) {
        let balance = AmpXMetrics.playerBalance
        let volume = AmpXMetrics.playerVolume
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(skin.text.withAlphaComponent(0.75).cgColor)
        for y in [balance.midY - 14.5, balance.midY + 11] {
            context.fill(CGRect(x: balance.midX - 0.5, y: y, width: 1, height: 3.5))
        }
        context.translateBy(x: volume.minX - 15, y: volume.midY)
        context.addLines(between: [
            CGPoint(x: 0, y: -2), CGPoint(x: 3, y: -2), CGPoint(x: 6, y: -5),
            CGPoint(x: 6, y: 5), CGPoint(x: 3, y: 2), CGPoint(x: 0, y: 2),
        ])
        context.fillPath()
        context.setStrokeColor(skin.text.withAlphaComponent(0.75).cgColor)
        context.setLineWidth(1)
        context.move(to: CGPoint(x: 8, y: -2.5))
        context.addQuadCurve(to: CGPoint(x: 8, y: 2.5), control: CGPoint(x: 11, y: 0))
        context.strokePath()
    }
}
