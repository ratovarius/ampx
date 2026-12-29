import AppKit

/// The playing track with its whole waveform and sections, and the other loaded one; or why there is none.
final class RekordboxTrackView: RekordboxDisplayView {
    static let titleWidth: CGFloat = 325
    /// The waveform, the sections and the playhead.
    private static let picture = CGRect(x: 2, y: 17, width: 446, height: 77)
    private static let middle: CGFloat = 51
    private static let sections = (y: CGFloat(85), height: CGFloat(6))

    let waveforms: WaveformStore
    /// Called when the input's name changes, which the window draws.
    var onInput: (() -> Void)?
    private(set) var titles: (now: String, also: String)?
    private var isVisible = false
    private var playhead: Int?
    private var waves: Waves?

    /// The waveform drawn once: what has been played is dimmer than what comes.
    private struct Waves {
        let url: URL
        let isDim: Bool
        let scale: CGFloat
        let past, coming: WaveformBitmap
    }

    init(skin: any AmpXSkin, waveforms: WaveformStore) {
        self.waveforms = waveforms
        super.init(skin: skin)
        self.setAccessibilityLabel("Rekordbox tracks")
        waveforms.onChange = { [weak self] in self?.needsDisplay = true }
    }

    // MARK: - State

    override func setEffectivelyVisible(_ value: Bool) {
        super.setEffectivelyVisible(value)
        self.isVisible = value
        self.updateWaveforms()
    }

    /// The other track's too, so that it is there after a mix. Hidden, it finishes nothing new but keeps what it has.
    private func updateWaveforms() {
        let urls = [self.status.now?.url, self.status.also?.url].compactMap(\.self)
        self.waveforms.keep(self.isVisible ? urls : urls.filter { self.waveforms.peaks(for: $0) != nil })
    }

    override func redraw(_ readout: RekordboxReadout, last: RekordboxReadout?, at host: Double) {
        if last?.input != readout.input {
            self.onInput?()
        }
        let playhead = self.x(at: self.status.time(at: host)).map { Int($0 * (self.window?.backingScaleFactor ?? 2)) }
        if self.titles == nil || last?.now != readout.now || last?.also != readout.also || last?.message != readout.message
            || last?.messageDetail != readout.messageDetail || last?.lamp != readout.lamp
        {
            self.titles = (self.fitted(readout.now.title), self.fitted(readout.also.title))
            self.updateWaveforms()
            self.needsDisplay = true
        } else if playhead != self.playhead {
            self.setNeedsDisplay(Self.picture)
        }
        self.playhead = playhead
    }

    private func fitted(_ title: String) -> String {
        AmpXLabel(text: title, color: self.skin.green, fontSize: 11.5).fitted(to: Self.titleWidth, skin: self.skin).text
    }

    private func x(at time: Double) -> CGFloat? {
        guard let now = self.status.now, now.duration > 0 else { return nil }
        return Self.picture.minX + Self.picture.width * CGFloat(min(max(time / now.duration, 0), 1))
    }

    override func accessibilityValue() -> Any? {
        guard let readout = self.readout else { return nil }
        let rows = [("Now", readout.now), ("Also", readout.also)].flatMap { ["\($0) \($1.title)", $1.bpm, $1.key] }
        return (rows + [readout.message, readout.messageDetail]).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: - Drawing

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let readout = self.readout, let titles = self.titles else { return }
        self.skin.displayWell(self.bounds, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
        self.drawRow(
            "NOW",
            titles.now,
            readout.now,
            baseline: 13.5,
            color: self.status.now == nil ? self.skin.textDim : self.skin.green,
            context
        )
        self.drawRow(
            "ALSO",
            titles.also,
            readout.also,
            baseline: 112.5,
            color: self.status.also == nil ? self.skin.textDim : AutomixDisplayView.nextColor,
            context
        )
        if readout.message.isEmpty {
            self.drawTrack(in: context)
        } else {
            let middle = self.bounds.midX
            self.drawText(
                readout.message,
                x: middle,
                baseline: 50,
                size: 12,
                color: self.color(readout.messageTone),
                alignment: .center,
                in: context
            )
            self.drawText(
                readout.messageDetail,
                x: middle,
                baseline: 67,
                size: 10,
                color: self.skin.textDim,
                alignment: .center,
                in: context
            )
        }
    }

    private func drawRow(
        _ label: String, _ title: String, _ row: RekordboxReadout.Row, baseline: CGFloat, color: NSColor, _ context: CGContext
    ) {
        self.drawText(label, x: 6, baseline: baseline - 0.5, size: 9, color: self.skin.textDim, in: context)
        self.drawText(title, x: 35, baseline: baseline, size: 11.5, color: color, in: context)
        self.drawText(row.bpm, x: 409, baseline: baseline, size: 11.5, color: color, alignment: .right, in: context)
        self.drawText(row.key, x: 443, baseline: baseline, size: 11.5, color: color, alignment: .right, in: context)
    }

    private func drawTrack(in context: CGContext) {
        guard let now = self.status.now else { return }
        let scale = self.window?.backingScaleFactor ?? 2
        // Not sure of the place.
        let isDim = self.status.phase == .searching || self.status.phase == .holding
        let x = CGFloat(self.playhead ?? 0) / scale
        let picture = Self.picture
        if let waves = self.waves(of: now, isDim: isDim, scale: scale) {
            for (bitmap, part) in [
                (waves.past, CGRect(x: picture.minX, y: picture.minY, width: x - picture.minX, height: picture.height)),
                (waves.coming, CGRect(x: x, y: picture.minY, width: picture.maxX - x, height: picture.height)),
            ] {
                context.saveGState()
                context.clip(to: part)
                bitmap.draw(in: context)
                context.restoreGState()
            }
        }
        if let grid = now.grid {
            for section in RekordboxReadout.Section.all(of: now) {
                guard let start = self.x(at: grid.time(ofBeat: section.start)),
                      let end = self.x(at: grid.time(ofBeat: section.end)) else { continue }
                context.setFillColor(Self.color(of: section).withAlphaComponent(isDim ? 0.35 : 1).cgColor)
                context.fill(CGRect(x: start, y: Self.sections.y, width: max(end - start - 1, 1), height: Self.sections.height))
            }
        }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: x - 0.75, y: picture.minY, width: 1.5, height: picture.height))
    }

    private static func color(of section: RekordboxReadout.Section) -> NSColor {
        switch LightsLook(section.kind) {
        case .drop, .dropB: NSColor(hex: 0x00FF32)
        case .build: NSColor(hex: 0x00A424)
        case .breakdown: NSColor(hex: 0x2563A8)
        case .groove, .home: NSColor(hex: 0x0A5C1A)
        }
    }

    private func waves(of now: AutomixStatus.Deck, isDim: Bool, scale: CGFloat) -> Waves? {
        guard let url = now.url, let peaks = self.waveforms.peaks(for: url) else { return nil }
        if let waves = self.waves, waves.url == url, waves.isDim == isDim, waves.scale == scale {
            return waves
        }
        let frame = CGRect(x: Self.picture.minX, y: Self.middle - 30, width: Self.picture.width, height: 60)
        let strength: CGFloat = isDim ? 0.35 : 1
        let (pastPaint, comingPaint) = (
            WaveformPaint.shades(of: self.skin.green, strength: 0.38 * strength), WaveformPaint.shades(
                of: self.skin.green,
                strength: strength
            )
        )
        var (past, coming) = (WaveformBitmap(frame: frame, scale: scale), WaveformBitmap(frame: frame, scale: scale))
        let columns = peaks.columns(from: 0, to: now.duration, count: Int(frame.width * scale))
        for (index, column) in columns.enumerated() {
            let heights = column.heights(bassIsCut: false)
            past.fill(column: index, with: heights, middle: 30, half: 30, paint: pastPaint)
            coming.fill(column: index, with: heights, middle: 30, half: 30, paint: comingPaint)
        }
        let waves = Waves(url: url, isDim: isDim, scale: scale, past: past, coming: coming)
        self.waves = waves
        return waves
    }
}
