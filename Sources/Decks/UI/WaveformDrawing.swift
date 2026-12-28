import AppKit

/// Mono peak waveforms for the screen strip (Practice Decks spec § Screen; v1 draws peaks, not colours).
@MainActor
enum WaveformDrawing {
    static let wave = NSColor(srgbRed: 0x4F / 255, green: 0xA8 / 255, blue: 0xFF / 255, alpha: 1)
    static let cue = NSColor(srgbRed: 0xFF / 255, green: 0x9A / 255, blue: 0x1F / 255, alpha: 1)

    /// One bar per column, mirrored around the lane's centre line.
    static func peaks(_ values: [Float], in rect: CGRect, color: NSColor) {
        guard !values.isEmpty else { return }
        color.setFill()
        let column = rect.width / CGFloat(values.count)
        for (index, value) in values.enumerated() where value > 0 {
            let height = max(CGFloat(min(value, 1)) * rect.height, 1)
            CGRect(x: rect.minX + CGFloat(index) * column, y: rect.midY - height / 2, width: max(column, 1), height: height).fill()
        }
    }

    /// The whole track: the part already played dimmed, cue and hot cues as ticks, and the playhead.
    static func overview(_ deck: DecksController.DeckState, in rect: CGRect) {
        NSColor(white: 0.12, alpha: 1).setFill()
        rect.fill()
        guard deck.duration > 0 else { return }
        let x = { (time: Double) in rect.minX + CGFloat(min(max(time / deck.duration, 0), 1)) * rect.width }
        if let peaks = deck.peaks {
            let values = peaks.slice(from: 0, to: deck.duration, columns: max(Int(rect.width), 1))
            let playhead = x(deck.position)
            NSGraphicsContext.saveGraphicsState()
            CGRect(x: rect.minX, y: rect.minY, width: playhead - rect.minX, height: rect.height).clip()
            self.peaks(values, in: rect, color: self.wave.withAlphaComponent(0.5))
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.saveGraphicsState()
            CGRect(x: playhead, y: rect.minY, width: rect.maxX - playhead, height: rect.height).clip()
            self.peaks(values, in: rect, color: self.wave)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let transport = deck.transport {
            self.cue.setFill()
            CGRect(x: x(transport.cuePoint) - 1, y: rect.minY, width: 2, height: rect.height).fill()
            for time in transport.hotCues.values {
                CGRect(x: x(time) - 1, y: rect.minY, width: 2, height: rect.height / 3).fill()
            }
        }
        NSColor.white.setFill()
        CGRect(x: x(deck.position) - 1, y: rect.minY, width: 2, height: rect.height).fill()
    }

    /// `span` seconds around the playhead, which stays centred; beat lines over the peaks, bars brighter.
    static func zoomed(_ deck: DecksController.DeckState, span: Double, in rect: CGRect) {
        NSColor(white: 0.06, alpha: 1).setFill()
        rect.fill()
        guard deck.track != nil else { return }
        let from = deck.position - span / 2
        let to = deck.position + span / 2
        let x = { (time: Double) in rect.minX + CGFloat((time - from) / span) * rect.width }
        if let grid = deck.info?.grid {
            for line in DecksScreenView.beatLines(grid: grid, from: from, to: to) {
                NSColor(white: line.isBar ? 0.55 : 0.25, alpha: 1).setFill()
                CGRect(x: x(line.time), y: rect.minY, width: line.isBar ? 2 : 1, height: rect.height).fill()
            }
        }
        if let peaks = deck.peaks {
            self.peaks(peaks.slice(from: from, to: to, columns: max(Int(rect.width / 2), 1)), in: rect, color: self.wave)
        }
        if let transport = deck.transport {
            self.cue.setFill()
            for time in [transport.cuePoint] + Array(transport.hotCues.values) where time >= from && time <= to {
                CGRect(x: x(time) - 1, y: rect.minY, width: 2, height: rect.height).fill()
            }
        }
        NSColor.systemRed.setFill()
        CGRect(x: rect.midX - 1, y: rect.minY, width: 2, height: rect.height).fill()
    }
}
