import AppKit

extension PlayerModuleContent {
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
