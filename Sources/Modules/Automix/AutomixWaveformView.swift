import AppKit

/// The playing track above and the next one below, moving left past the playhead, with what the mix does to each.
final class AutomixWaveformView: AutomixDisplayView {
    typealias Side = CrossfadeReason.Side

    private static let lanes = CGRect(x: 3, y: 18, width: 448, height: 87)
    /// The lanes and the ends of the playhead: what changes while a mix just runs.
    private static let moving = lanes.insetBy(dx: 0, dy: -2)
    private static let laneHeight: CGFloat = 41
    private static let laneStep: CGFloat = 46
    private static let vocalLine: CGFloat = 39.5
    private static let playheadX: CGFloat = 95
    /// From a lane's top, where a click can take a triangle.
    private static let dropHeight: CGFloat = 8

    let waveforms: WaveformStore
    /// A click, as a moment of the playing track.
    var onSeek: ((TimeInterval) -> Void)?
    private(set) var palette: AutomixWaveformPalette
    private let palettes: AutomixWaveformPaletteStore
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private(set) var clock: MixClock?
    /// Seconds shown right of the playhead.
    private(set) var ahead = 0.0
    /// 1 when a mix has just ended and its next track still sits in the lower lane, 0 once that has moved up.
    private(set) var laneShift: CGFloat = 0
    /// How the playing track came in, for the fade behind the playhead.
    private var entry: (trackID: UUID, start: Double, end: Double, cut: Double)?
    private var glide: (from: Double, start: TimeInterval)?
    private var laneMoveStart: TimeInterval?
    private var isVisible = false
    private var titles: [Side: String] = [:]
    private(set) var drawn: Drawn?

    /// What the picture on screen was drawn from.
    struct Drawn: Equatable {
        /// What the titles show.
        struct Titles: Equatable {
            let status: AutomixStatus
            let laneShift: CGFloat
            let tempos: [String]
        }

        let titles: Titles
        let mixTime: Double
        let ahead: Double
        let glow: CGFloat
    }

    init(
        skin: any AmpXSkin, audioPlayer: AudioPlayer, waveforms: WaveformStore,
        palettes: AutomixWaveformPaletteStore = AutomixWaveformPaletteStore()
    ) {
        self.waveforms = waveforms
        self.palettes = palettes
        self.palette = palettes.load()
        super.init(skin: skin, audioPlayer: audioPlayer)
        waveforms.onChange = { [weak self] in self?.needsDisplay = true }
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.image)
        self.setAccessibilityLabel("Automix waveforms")
        self.setAccessibilityCustomActions(AutomixWaveformPalette.allCases.map { palette in
            NSAccessibilityCustomAction(name: "Waveforms: \(palette.title)") { [weak self] in
                self?.choose(palette)
                return self != nil
            }
        })
        self.updateMenu()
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
        self.redraw(Drawn(
            titles: .init(status: clock.status, laneShift: self.laneShift, tempos: [self.tempo(.playing, clock), self.tempo(.next, clock)]),
            mixTime: clock.mixTime, ahead: self.ahead, glow: self.glow(clock)
        ))
    }

    /// Far from a mix most frames look the same, and in one mostly the lanes change: drawing only that halves the cost.
    private func redraw(_ next: Drawn) {
        guard let drawn = self.drawn, drawn.titles == next.titles else {
            self.drawn = next
            self.needsDisplay = true
            return
        }
        let pixels = Double((Self.lanes.maxX - Self.playheadX) * (self.window?.backingScaleFactor ?? 2))
        guard abs(next.mixTime - drawn.mixTime) / next.ahead * pixels >= 1
            || abs(next.ahead - drawn.ahead) / next.ahead * pixels >= 1
            || abs(next.glow - drawn.glow) > 0.03
        else { return }
        self.drawn = next
        self.setNeedsDisplay(Self.moving)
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
            if last.status.phase == .mixing, clock.status.phase != .mixing, let next = last.status.next,
               next.trackID == clock.status.now?.trackID
            {
                self.laneMoveStart = time
                let start = last.status.plan?.incomingStart ?? 0
                // Next or a seek can end the mix early: from there on the track plays at full level.
                self.entry = (
                    next.trackID, start, last.fileTime(.next, mixTime: last.mixLength) ?? start,
                    last.fileTime(.next, mixTime: last.mixTime) ?? start
                )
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

    // MARK: - Clicks

    override func mouseDown(with event: NSEvent) {
        let point = self.convert(event.locationInWindow, from: nil)
        // While the next track moves up, its lane isn't settled.
        guard self.laneShift == 0, Self.lanes.contains(point), let clock = self.clock else { return }
        let lane = point.y - Self.lanes.minY
        let side: Side = lane < Self.laneStep ? .playing : .next
        if let time = self.picture(clock).clickTime(side, x: point.x, isOnDrops: lane <= Self.dropHeight) {
            self.onSeek?(time)
        }
    }

    /// The picture's x is this view's, so it covers the lanes and the narrow edge left of them.
    private func picture(_ clock: MixClock) -> AutomixPicture {
        AutomixPicture(clock: clock, width: Self.lanes.maxX, playheadX: Self.playheadX, ahead: self.ahead)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        self.skin.displayWell(self.bounds, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
        guard let clock = self.clock, clock.status.now != nil else { return }
        let lanes = Self.lanes
        let picture = self.picture(clock)
        context.saveGState()
        context.clip(to: self.bounds.insetBy(dx: 2, dy: 2))
        context.clip(to: CGRect(x: lanes.minX, y: 0, width: lanes.width, height: self.bounds.height))
        self.drawBlend(picture, in: context)
        self.drawBeats(picture, in: context)
        var bitmap = WaveformBitmap(frame: lanes, scale: self.window?.backingScaleFactor ?? 2)
        self.drawWave(.playing, picture, in: &bitmap)
        self.drawWave(.next, picture, in: &bitmap)
        bitmap.draw(in: context)
        self.drawMarks(.playing, picture, in: context)
        self.drawMarks(.next, picture, in: context)
        self.drawSwap(picture, in: context)
        self.drawPlayhead(clock, in: context)
        if !Self.moving.contains(dirtyRect) {
            self.drawTitle(.playing, clock, in: context)
            self.drawTitle(.next, clock, in: context)
        }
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

    /// The middle of a track's lane, from the lanes' top, and how visible the track is while the lanes move up.
    private func lane(_ side: Side) -> (middle: CGFloat, alpha: CGFloat) {
        let index = side == .playing ? self.laneShift : 1 + self.laneShift
        return (Self.laneHeight / 2 + index * Self.laneStep, side == .next ? max(0, 1 - 5 * self.laneShift) : 1)
    }

    private func drawMarks(_ side: Side, _ picture: AutomixPicture, in context: CGContext) {
        let marks = picture.marks(side)
        let (middle, alpha) = self.lane(side)
        let top = Self.lanes.minY + middle - Self.laneHeight / 2
        for span in marks.vocals {
            WaveformMark.drawVocals(span, y: top + Self.vocalLine, color: self.skin.text.withAlphaComponent(alpha), in: context)
        }
        // The lower lane's triangles stay clear of the BASS SWAP label between the lanes.
        let labelGap = 3 * (top - Self.lanes.minY) / Self.laneStep
        for x in marks.drops {
            WaveformMark.drawDrop(x: x, top: top + labelGap, alpha: alpha, in: context)
        }
    }

    private func drawWave(_ side: Side, _ picture: AutomixPicture, in bitmap: inout WaveformBitmap) {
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

        // Columns sit at fixed file times, so the shape slides instead of flickering, and on whole pixels.
        let span = (to - from) / Double((right - left) * bitmap.scale)
        let first = (from / span).rounded(.down)
        let count = Int((to / span).rounded(.up) - first)
        let firstColumn = Int((Double((left - Self.lanes.minX) * bitmap.scale) + first - from / span).rounded())
        let columns = peaks.columns(from: first * span, to: (first + Double(count)) * span, count: count)
        let (middle, alpha) = self.lane(side)
        // What has been played is dimmer than what comes.
        let (past, coming) = (self.paint(side, strength: 0.38 * alpha), self.paint(side, strength: alpha))
        for index in 0 ..< count {
            let time = (first + Double(index)) * span
            let x = left + CGFloat((time - from) / span) / bitmap.scale
            let mixTime = picture.mixTime(x: x)
            let gain = picture.gain(side, mixTime: mixTime) * (side == .playing ? self.fadeIn(of: deck, at: time) : 1)
            guard gain > 0 else { continue }
            let heights = columns[index].heights(bassIsCut: picture.bassIsCut(side, mixTime: mixTime))
            bitmap.fill(
                column: firstColumn + index, with: heights, middle: middle, half: CGFloat(gain) * Self.laneHeight / 2,
                paint: x < Self.playheadX ? past : coming
            )
        }
    }

    /// How loud the mix that brought `deck` in had made it at `time`.
    func fadeIn(of deck: AutomixStatus.Deck?, at time: Double) -> Double {
        guard let entry = self.entry, entry.trackID == deck?.trackID, time < min(entry.end, entry.cut) else { return 1 }
        return time < entry.start ? 0 : sin((time - entry.start) / (entry.end - entry.start) * .pi / 2)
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
        context.setFillColor(NSColor.white.withAlphaComponent(self.glow(clock)).cgColor)
        context.fill(line.insetBy(dx: -1.75, dy: 0))
    }

    /// The playhead lights up on each beat.
    private func glow(_ clock: MixClock) -> CGFloat {
        guard !self.reducesMotion(), !self.isContinuousRenderingPaused, let grid = clock.status.now?.grid,
              let time = clock.fileTime(.playing, mixTime: clock.mixTime)
        else { return 0 }
        let beat = grid.beat(at: time)
        return pow(1 - (beat - floor(beat)), 3) * 0.28
    }

    // MARK: - Colors

    private func paint(_ side: Side, strength: CGFloat) -> WaveformPaint {
        switch self.palette {
        case .shades: .shades(of: self.color(side), strength: strength)
        case .bands: .bands(strength: strength)
        }
    }

    func choose(_ palette: AutomixWaveformPalette) {
        self.palette = palette
        self.palettes.save(palette)
        self.updateMenu()
        self.needsDisplay = true
    }

    private func updateMenu() {
        let menu = NSMenu()
        for palette in AutomixWaveformPalette.allCases {
            let item = NSMenuItem(title: palette.title, action: #selector(self.choosePalette(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = palette
            item.state = palette == self.palette ? .on : .off
            menu.addItem(item)
        }
        self.menu = menu
    }

    @objc private func choosePalette(_ sender: NSMenuItem) {
        if let palette = sender.representedObject as? AutomixWaveformPalette {
            self.choose(palette)
        }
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
        text(self.tempo(side, clock), x: 420, color: color, alignment: .right)
        text(deck.camelot ?? "--", x: 447, color: color, alignment: .right)
    }

    private func tempo(_ side: Side, _ clock: MixClock) -> String {
        clock.tempo(side).map { String(format: "%.1f", $0) } ?? "---.-"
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
