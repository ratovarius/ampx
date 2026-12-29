import AppKit

/// The playing track's whole waveform with its drops and vocals (waveforms spec § The Player's waveform).
struct PlayerWaveform: Equatable {
    /// How far the white line reaches past the well, above and below.
    private static let overhang: CGFloat = 1.5
    /// From the well's edge to the wave.
    static let inset: CGFloat = 2
    // From the well's top.
    private static let middle: CGFloat = 10
    private static let reach: CGFloat = 8.5
    private static let vocalLine: CGFloat = 20.5
    /// Around a triangle, what a click takes for it.
    private static let dropReach = CGSize(width: 5, height: 8)

    var peaks: WaveformPeaks? {
        didSet { self.columns = [] }
    }

    var marks = TrackMarks.empty
    /// 0 without a track.
    var duration = 0.0 {
        didSet { self.columns = [] }
    }

    var palette = PlayerWaveformPalette.greens
    /// Measured from the peaks for the size on screen.
    private var columns: [WaveformColumn] = []

    init() {}

    private static func well(in bounds: CGRect) -> CGRect {
        bounds.insetBy(dx: 0, dy: self.overhang)
    }

    private func x(_ time: Double, in bounds: CGRect) -> CGFloat {
        bounds.minX + Self.inset + (bounds.width - 2 * Self.inset) * CGFloat(time / self.duration)
    }

    /// Those inside the file, which can be shorter than the library says.
    private var drops: [Double] {
        self.marks.drops.filter { $0 <= self.duration }
    }

    /// The drop whose triangle is at `point`.
    func drop(at point: CGPoint, in bounds: CGRect) -> Double? {
        guard self.duration > 0, point.y <= Self.well(in: bounds).minY + Self.dropReach.height else { return nil }
        let distance = { (drop: Double) in abs(self.x(drop, in: bounds) - point.x) }
        return self.drops
            .filter { distance($0) <= Self.dropReach.width }
            .min { distance($0) < distance($1) }
    }

    // MARK: - Drawing

    mutating func draw(in bounds: CGRect, fraction: Double, skin: any AmpXSkin, context: CGContext, scale: CGFloat) {
        let well = Self.well(in: bounds)
        skin.displayWell(well, in: context, backingScale: scale)
        guard self.duration > 0 else { return }
        let now = self.x(fraction * self.duration, in: bounds)
        self.drawWave(in: well, now: now, color: skin.green, context: context, scale: scale)
        for span in self.marks.vocals where span.start < self.duration {
            let (from, to) = (self.x(span.start, in: bounds), self.x(min(span.end, self.duration), in: bounds))
            WaveformMark.drawVocals(from ... max(from, to), y: well.minY + Self.vocalLine, color: skin.text, in: context)
        }
        for drop in self.drops {
            WaveformMark.drawDrop(x: self.x(drop, in: bounds), top: well.minY, lineEnd: well.maxY - 1, in: context)
        }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: now - 0.75, y: bounds.minY, width: 1.5, height: bounds.height))
    }

    private mutating func drawWave(in well: CGRect, now: CGFloat, color: NSColor, context: CGContext, scale: CGFloat) {
        guard let peaks = self.peaks else { return }
        let frame = CGRect(
            x: well.minX + Self.inset, y: well.minY + Self.middle - Self.reach, width: well.width - 2 * Self.inset, height: 2 * Self.reach
        )
        let count = Int(frame.width * scale)
        if self.columns.count != count {
            self.columns = peaks.columns(from: 0, to: self.duration, count: count)
        }
        var bitmap = WaveformBitmap(frame: frame, scale: scale)
        let (played, coming) = (self.paint(color, strength: 0.38), self.paint(color, strength: 1))
        for (index, column) in self.columns.enumerated() {
            bitmap.fill(
                column: index, with: column.heights(bassIsCut: false), middle: Self.reach, half: Self.reach,
                paint: frame.minX + CGFloat(index) / scale < now ? played : coming
            )
        }
        bitmap.draw(in: context)
    }

    private func paint(_ color: NSColor, strength: CGFloat) -> WaveformPaint {
        switch self.palette {
        case .greens: .shades(of: color, strength: strength)
        case .bands: .bands(strength: strength)
        }
    }
}
