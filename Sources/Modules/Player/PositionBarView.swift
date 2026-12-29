import AppKit

/// The playing track's waveform as the position slider. Display-link ticks pull what it shows from the player, the
/// waveforms and the marks.
final class PositionBarView: AmpXContinuousView {
    weak var audioPlayer: AudioPlayer?
    var waveforms: WaveformStore?
    var marks: PlayingTrackMarks?
    var onChange: ((TimeInterval) -> Void)?

    private(set) var waveform = PlayerWaveform()
    private let palettes: PlayerWaveformPaletteStore
    private let slider: AmpXSlider
    private var url: URL?
    private var isVisible = false
    private var showsReference = false

    init(skin: any AmpXSkin, palettes: PlayerWaveformPaletteStore = PlayerWaveformPaletteStore()) {
        self.palettes = palettes
        self.slider = AmpXSlider(skin: skin)
        super.init(skin: skin)
        self.waveform.palette = palettes.load()
        self.slider.range = 0 ... 1
        self.slider.artwork = .drawn { [weak self] context, fraction in self?.drawWaveform(in: context, fraction: fraction) }
        self.slider.trackSize = CGSize(
            width: AmpXMetrics.playerPosition.width - 2 * PlayerWaveform.inset, height: AmpXMetrics.playerPosition.height
        )
        self.slider.thumbSize = .zero
        self.slider.accessibilityTitle = "Position"
        self.slider.toolTip = "Click or drag: move in the track. Yellow triangles: drops. Right-click: colors."
        self.slider.accessibilityValueFormatter = { [weak self] fraction in
            AmpXTimeFormatting.format((self?.waveform.duration ?? 0) * fraction)
        }
        self.slider.onChange = { [weak self] fraction in
            guard let self else { return }
            self.onChange?(self.waveform.duration * fraction)
        }
        self.slider.clickValue = { [weak self] point in
            guard let self, let drop = self.waveform.drop(at: point, in: self.slider.bounds) else { return nil }
            return drop / self.waveform.duration
        }
        self.slider.setAccessibilityCustomActions(PlayerWaveformPalette.allCases.map { palette in
            NSAccessibilityCustomAction(name: "Waveform: \(palette.title)") { [weak self] in
                self?.choose(palette)
                return true
            }
        })
        self.updateMenu()
        addSubview(self.slider)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        self.slider.frame = bounds
    }

    override func layout() {
        super.layout()
        self.slider.frame = bounds
    }

    // MARK: - Following playback

    override func setEffectivelyVisible(_ value: Bool) {
        super.setEffectivelyVisible(value)
        self.isVisible = value
        self.updateWaveforms()
    }

    override func tick(at _: TimeInterval) {
        guard let audioPlayer else { return }
        let url = audioPlayer.currentTrack?.url
        self.follow(url, marks: url.flatMap { self.marks?.marks(for: $0) })
        self.updatePlayback(current: audioPlayer.playbackClock.currentTime, duration: audioPlayer.duration)
    }

    /// `marks` is nil while they are being looked up.
    func follow(_ url: URL?, marks: TrackMarks?) {
        guard !self.showsReference else { return }
        let isNew = url != self.url
        if isNew {
            self.url = url
            self.updateWaveforms()
        }
        let peaks = url.flatMap { self.waveforms?.peaks(for: $0) }
        if isNew || (peaks == nil) != (self.waveform.peaks == nil) {
            self.waveform.peaks = peaks
            self.slider.needsDisplay = true
        }
        if self.waveform.marks != marks ?? .empty {
            self.waveform.marks = marks ?? .empty
            self.slider.needsDisplay = true
        }
    }

    func updatePlayback(current: TimeInterval, duration: TimeInterval) {
        guard !self.showsReference else { return }
        if self.waveform.duration != duration {
            self.waveform.duration = duration
            self.slider.needsDisplay = true
        }
        let fraction = duration > 0 ? current / duration : 0
        // A redraw only for a step the white line can show.
        guard self.pixel(fraction) != self.pixel(self.slider.value) else { return }
        self.slider.setValue(fraction, sendChange: false)
    }

    private func pixel(_ fraction: Double) -> Int {
        Int((fraction * Double(self.slider.trackRect.width * self.scale)).rounded())
    }

    private var scale: CGFloat {
        self.window?.backingScaleFactor ?? 2
    }

    private func updateWaveforms() {
        self.waveforms?.keep(self.url.map { [$0] } ?? [], for: .player, isVisible: self.isVisible)
    }

    /// Display-only content for Help and reference captures: it stops following playback.
    func showReference(_ waveform: PlayerWaveform?, fraction: Double) {
        self.showsReference = true
        self.waveform = waveform ?? PlayerWaveform()
        self.slider.displayValueOverride = fraction
    }

    private func drawWaveform(in context: CGContext, fraction: Double) {
        self.waveform.draw(in: self.slider.bounds, fraction: fraction, skin: self.skin, context: context, scale: self.scale)
    }

    // MARK: - Colors

    func choose(_ palette: PlayerWaveformPalette) {
        self.waveform.palette = palette
        self.palettes.save(palette)
        self.updateMenu()
        self.slider.needsDisplay = true
    }

    private func updateMenu() {
        let menu = NSMenu()
        for palette in PlayerWaveformPalette.allCases {
            let item = NSMenuItem(title: palette.title, action: #selector(self.choosePalette(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = palette
            item.state = palette == self.waveform.palette ? .on : .off
            menu.addItem(item)
        }
        self.slider.menu = menu
    }

    @objc private func choosePalette(_ sender: NSMenuItem) {
        if let palette = sender.representedObject as? PlayerWaveformPalette {
            self.choose(palette)
        }
    }
}
