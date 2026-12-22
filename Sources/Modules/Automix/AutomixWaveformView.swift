import AppKit

/// The playing track above and the next one below, moving left past the playhead, with what the mix does to each.
final class AutomixWaveformView: AutomixDisplayView {
    typealias Side = CrossfadeReason.Side

    private static let lanes = CGRect(x: 3, y: 18, width: 448, height: 87)
    private static let laneHeight: CGFloat = 41
    private static let laneStep: CGFloat = 46
    private static let playheadX: CGFloat = 95
    private static let columnWidth: CGFloat = 0.5

    let waveforms: WaveformStore
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private(set) var clock: MixClock?
    /// Seconds shown right of the playhead.
    private(set) var ahead = 0.0
    /// 1 when a mix has just ended and its next track still sits in the lower lane, 0 once that has moved up.
    private(set) var laneShift: CGFloat = 0
    /// How the playing track came in, for the fade behind the playhead.
    private var entry: (trackID: UUID, start: Double, end: Double)?
    private var glide: (from: Double, start: TimeInterval)?
    private var laneMoveStart: TimeInterval?
    private var isVisible = false
    private var titles: [Side: String] = [:]

    init(skin: any AmpXSkin, audioPlayer: AudioPlayer, waveforms: WaveformStore) {
        self.waveforms = waveforms
        super.init(skin: skin, audioPlayer: audioPlayer)
        waveforms.onChange = { [weak self] in self?.needsDisplay = true }
        self.setAccessibilityElement(false)
    }

    override func setEffectivelyVisible(_ value: Bool) {
        super.setEffectivelyVisible(value)
        self.isVisible = value
        self.updateWaveforms()
    }

    /// Hidden, it finishes nothing new but keeps what it has.
    private func updateWaveforms() {
        let urls = [self.clock?.status.now?.url, self.clock?.status.next?.url].compactMap(\.self)
        self.waveforms.keep(self.isVisible ? urls : urls.filter { self.waveforms.peaks(for: $0) != nil })
    }

    // MARK: - Motion

    override func show(_ clock: MixClock, at time: TimeInterval) {
        let last = self.clock
        self.clock = clock
        if last?.status.now != clock.status.now || last?.status.next != clock.status.next {
            self.updateWaveforms()
            self.titles = [.playing: self.fitted(clock.status.now?.title), .next: self.fitted(clock.status.next?.title)]
        }
        self.move(from: last, to: clock, at: time)
        self.needsDisplay = true
    }

    private func move(from last: MixClock?, to clock: MixClock, at time: TimeInterval) {
        let target = AutomixPicture.ahead(clock)
        guard !self.reducesMotion() else {
            self.glide = nil
            self.laneMoveStart = nil
            self.laneShift = 0
            self.ahead = 9
            while self.ahead < target {
                self.ahead *= 2
            }
            return
        }
        if let last {
            if last.status.phase == .mixing, let next = last.status.next, next.trackID == clock.status.now?.trackID {
                self.laneMoveStart = time
                let start = last.status.plan?.incomingStart ?? 0
                self.entry = (next.trackID, start, last.fileTime(.next, mixTime: last.mixLength) ?? start)
            }
            // The zoom follows the approaching mix by itself; a jump is a new plan, a seek or the end of a mix.
            let expected = AutomixPicture.ahead(last)
            if abs(target - expected) > max(expected * 0.1, 1), !self.isContinuousRenderingPaused {
                self.glide = (self.ahead, time)
            }
        }
        if self.isContinuousRenderingPaused {
            self.glide = nil
            self.laneMoveStart = nil
        }
        self.laneShift = 1 - CGFloat(Self.eased(self.laneMoveStart.map { (time - $0) / 0.9 } ?? 1))
        let progress = Self.eased(self.glide.map { (time - $0.start) / 2.2 } ?? 1)
        if let glide = self.glide, progress < 1 {
            self.ahead = glide.from * pow(target / glide.from, progress)
        } else {
            self.glide = nil
            self.ahead = target
        }
    }

    private static func eased(_ value: Double) -> Double {
        let value = min(max(value, 0), 1)
        return value * value * (3 - 2 * value)
    }

    // MARK: - Drawing

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        self.skin.displayWell(self.bounds, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
        guard let clock = self.clock, clock.status.now != nil else { return }
        let lanes = Self.lanes
        // The picture's x is this view's, so it covers the lanes and the narrow edge left of them.
        let picture = AutomixPicture(clock: clock, width: lanes.maxX, playheadX: Self.playheadX, ahead: self.ahead)
        context.saveGState()
        context.clip(to: self.bounds.insetBy(dx: 2, dy: 2))
        context.clip(to: CGRect(x: lanes.minX, y: 0, width: lanes.width, height: self.bounds.height))
        self.drawBlend(picture, in: context)
        self.drawBeats(picture, in: context)
        self.drawWave(.playing, picture, in: context)
        self.drawWave(.next, picture, in: context)
        self.drawSwap(picture, in: context)
        self.drawPlayhead(clock, in: context)
        self.drawTitle(.playing, clock, in: context)
        self.drawTitle(.next, clock, in: context)
        context.restoreGState()
    }

    private func drawBlend(_ picture: AutomixPicture, in context: CGContext) {
        guard picture.clock.status.plan != nil else { return }
        let lanes = Self.lanes
        let start = picture.x(mixTime: 0)
        let band = CGRect(x: start, y: lanes.minY, width: picture.x(mixTime: picture.clock.mixLength) - start, height: lanes.height)
            .intersection(lanes)
        guard !band.isNull else { return }
        context.setFillColor(NSColor(hex: 0x96AFE1).withAlphaComponent(0.13).cgColor)
        context.fill(band)
        if start > lanes.minX {
            context.setFillColor(self.skin.text.withAlphaComponent(0.75).cgColor)
            context.fill(CGRect(x: start, y: lanes.minY - 1, width: 1, height: lanes.height + 2))
        }
    }

    private func drawBeats(_ picture: AutomixPicture, in context: CGContext) {
        let strength = CGFloat(min(max((16 - self.ahead) / 5, 0), 1))
        for line in picture.beatLines {
            context.setFillColor(NSColor(hex: 0xD2E1FF).withAlphaComponent((line.isBar ? 0.42 : 0.17) * strength).cgColor)
            context.fill(CGRect(x: line.x, y: Self.lanes.minY, width: line.isBar ? 1 : 0.5, height: Self.lanes.height))
        }
    }

    private func drawWave(_ side: Side, _ picture: AutomixPicture, in context: CGContext) {
        let status = picture.clock.status
        guard let deck = side == .playing ? status.now : status.next, let peaks = deck.url.flatMap(self.waveforms.peaks), peaks.level > 0
        else { return }
        var (left, right) = (Self.lanes.minX, Self.lanes.maxX)
        if side == .next {
            guard status.plan != nil else { return }
            left = max(left, picture.x(mixTime: 0))
        } else if status.plan != nil {
            right = min(right, picture.x(mixTime: picture.clock.mixLength))
        }
        guard left < right, let from = picture.clock.fileTime(side, mixTime: picture.mixTime(x: left)),
              let to = picture.clock.fileTime(side, mixTime: picture.mixTime(x: right)), from < to
        else { return }

        // Columns sit at fixed file times, so the shape slides instead of flickering.
        let span = (to - from) / Double((right - left) / Self.columnWidth)
        let first = (from / span).rounded(.down)
        let count = Int((to / span).rounded(.up) - first)
        let full = peaks.slice(from: first * span, to: (first + Double(count)) * span, columns: count)
        let bass = peaks.bassSlice(from: first * span, to: (first + Double(count)) * span, columns: count)
        let entry = side == .playing && self.entry?.trackID == deck.trackID ? self.entry : nil
        let middle = Self.lanes.minY + Self.laneHeight / 2 + (side == .playing ? self.laneShift : 1 + self.laneShift) * Self.laneStep
        let (edges, core) = (CGMutablePath(), CGMutablePath())
        for index in 0 ..< count {
            let time = (first + Double(index)) * span
            let x = left + CGFloat((time - from) / span) * Self.columnWidth
            let mixTime = picture.mixTime(x: x)
            var gain = picture.gain(side, mixTime: mixTime)
            if let entry, time < entry.end {
                gain *= time < entry.start ? 0 : sin((time - entry.start) / (entry.end - entry.start) * .pi / 2)
            }
            guard gain > 0 else { continue }
            var height = min(full[index] / peaks.level, 1)
            let low = min(bass[index] / peaks.level, height)
            let isCut = picture.bassIsCut(side, mixTime: mixTime)
            if isCut {
                height = max(height - low * 0.75, height * 0.12)
            }
            func addColumn(_ value: Float, to path: CGMutablePath) {
                let size = max(CGFloat(Double(value) * gain) * Self.laneHeight, 0.5)
                path.addRect(CGRect(x: x, y: middle - size / 2, width: Self.columnWidth, height: size))
            }
            addColumn(height, to: edges)
            if !isCut {
                addColumn(low, to: core)
            }
        }
        let alpha = side == .next ? max(0, 1 - 5 * self.laneShift) : 1
        self.fill(edges, core, color: self.color(side), alpha: alpha, from: left, to: right, in: context)
    }

    /// What has been played is dimmer than what comes.
    private func fill(
        _ edges: CGPath, _ core: CGPath, color: NSColor, alpha: CGFloat, from left: CGFloat, to right: CGFloat, in context: CGContext
    ) {
        for (start, end, strength) in [(left, Self.playheadX, 0.38 * alpha), (Self.playheadX, right, alpha)] where start < end {
            context.saveGState()
            context.clip(to: CGRect(x: start, y: 0, width: end - start, height: self.bounds.height))
            context.addPath(edges)
            context.setFillColor(color.withAlphaComponent(0.42 * strength).cgColor)
            context.fillPath()
            context.addPath(core)
            context.setFillColor((color.blended(withFraction: 0.12, of: .white) ?? color).withAlphaComponent(strength).cgColor)
            context.fillPath()
            context.restoreGState()
        }
    }

    private func drawSwap(_ picture: AutomixPicture, in context: CGContext) {
        guard case .beatmatched(_, .bassSwap) = picture.clock.status.plan?.kind else { return }
        let lanes = Self.lanes
        let x = picture.x(mixTime: picture.clock.switchTime)
        guard x > lanes.minX, x < lanes.maxX else { return }
        context.setFillColor(Self.swapColor.cgColor)
        for y in stride(from: lanes.minY, to: lanes.maxY, by: 4) {
            context.fill(CGRect(x: x - 0.5, y: y, width: 1.2, height: 2.4))
        }
        guard self.ahead < 200 else { return }
        let label = AmpXLabel(text: "BASS SWAP", color: NSColor(hex: 0x140D00), fontSize: 8, weight: .semibold)
        let width = label.measuredSize(skin: self.skin).width + 6
        let box = CGRect(
            x: min(max(x - width / 2, lanes.minX), lanes.maxX - width), y: lanes.minY + Self.laneHeight - 2.5, width: width, height: 10
        )
        context.fill(box)
        label.draw(x: box.minX + 3, baseline: box.maxY - 2.3, context: context, skin: self.skin)
    }

    private func drawPlayhead(_ clock: MixClock, in context: CGContext) {
        let line = CGRect(x: Self.playheadX - 0.75, y: Self.lanes.minY - 2, width: 1.5, height: Self.lanes.height + 4)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(line)
        // A glow on each beat.
        guard !self.reducesMotion(), !self.isContinuousRenderingPaused, let grid = clock.status.now?.grid,
              let time = clock.fileTime(.playing, mixTime: clock.mixTime)
        else { return }
        let beat = grid.beat(at: time)
        let glow = pow(1 - (beat - floor(beat)), 3) * 0.28
        context.setFillColor(NSColor.white.withAlphaComponent(glow).cgColor)
        context.fill(line.insetBy(dx: -1.75, dy: 0))
    }

    // MARK: - Titles

    private static let titleWidth: CGFloat = 310

    private func drawTitle(_ side: Side, _ clock: MixClock, in context: CGContext) {
        guard let deck = side == .playing ? clock.status.now : clock.status.next else { return }
        let shift = self.laneShift
        let isDim = side == .next && clock.status.phase == .off
        let alpha = side == .next ? max(0, 1 - 1.7 * shift) : 1 - sin(.pi * shift) * 0.75
        let color = (isDim ? self.skin.textDim : self.color(side)).withAlphaComponent(alpha)
        let baseline = 13 + (side == .playing ? shift : 1 + shift) * 103.5
        func text(_ text: String, x: CGFloat, size: CGFloat = 11, color: NSColor, alignment: NSTextAlignment = .left) {
            AmpXLabel(text: text, color: color, fontSize: size, alignment: alignment)
                .draw(x: x, baseline: baseline, context: context, skin: self.skin)
        }
        let isBelow = side == .next || shift >= 0.5
        text(isBelow ? "NEXT" : "NOW", x: 6, size: 9, color: self.skin.textDim.withAlphaComponent(alpha))
        text(self.titles[side] ?? "", x: 35, color: color)
        text(clock.tempo(side).map { String(format: "%.1f", $0) } ?? "---.-", x: 420, color: color, alignment: .right)
        text(deck.camelot ?? "--", x: 447, color: color, alignment: .right)
    }

    private func color(_ side: Side) -> NSColor {
        guard side == .playing else { return Self.nextColor }
        return self.skin.green.blended(withFraction: self.laneShift, of: Self.nextColor) ?? self.skin.green
    }

    private func fitted(_ title: String?) -> String {
        func width(_ text: String) -> CGFloat {
            AmpXLabel(text: text, color: self.skin.green, fontSize: 11).measuredSize(skin: self.skin).width
        }
        guard let title, width(title) > Self.titleWidth else { return title ?? "" }
        var text = title
        while !text.isEmpty, width(text + "…") > Self.titleWidth {
            text.removeLast()
        }
        return text.trimmingCharacters(in: .whitespaces) + "…"
    }
}
