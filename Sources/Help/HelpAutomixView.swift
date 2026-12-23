import AppKit

/// How Automix works: the real window playing a made-up mix, whose length and transition can be changed.
final class HelpAutomixView: HelpChapterView {
    private static let stageWell = CGRect(x: 0, y: 0, width: 770, height: 434)
    private static let infoWell = CGRect(x: 0, y: 482, width: 770, height: 104)

    private(set) var demo = HelpAutomixDemo()
    let automix: AutomixModuleContent
    let playKey: AmpXButton
    let slider: AmpXSlider
    let title: HelpText
    let text: HelpText
    let ticker: HelpTicker
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var isPlaying = true
    private var isStill = false

    init(samples: HelpSamples) {
        let skin = samples.skin
        self.automix = samples.automix()
        self.playKey = .help("PAUSE", skin: skin)
        self.slider = AmpXSlider(skin: skin)
        self.title = HelpText(skin: skin, size: 16, weight: .semibold, color: skin.green)
        self.text = HelpText(skin: skin)
        self.ticker = HelpTicker(skin: skin)
        super.init(skin: skin)
        let choices = self.automix.blendKeys + [self.automix.bassSwapKey, self.automix.crossfadeKey]
        let stage = HelpStageView(module: samples.window(.automix, showing: self.automix), scale: 1.55, clickable: choices)
        stage.frame.origin = CGPoint(
            x: ((770 - stage.frame.width) / 2).rounded(), y: ((Self.stageWell.height - stage.frame.height) / 2).rounded()
        )
        self.configureKeys()
        self.ticker.frame = Self.stageWell
        self.ticker.onTick = { [weak self] in self?.advance(by: $0) }
        for view in [self.ticker, stage, self.playKey, self.slider, self.title, self.text] as [NSView] {
            self.addSubview(view)
        }
        self.refresh()
    }

    private func configureKeys() {
        for (key, bars) in zip(self.automix.blendKeys, AutomixSettings.blendChoices) {
            key.action = { [weak self] in self?.change { $0.bars = bars } }
        }
        self.automix.bassSwapKey.action = { [weak self] in self?.change { $0.transition = .bassSwap } }
        self.automix.crossfadeKey.action = { [weak self] in self?.change { $0.transition = .crossfade } }

        self.playKey.frame = CGRect(x: 0, y: 444, width: 84, height: 28)
        self.playKey.action = { [weak self] in self?.playOrStep() }
        self.slider.frame = CGRect(x: 94, y: 446, width: 676, height: 24)
        self.slider.artwork = .seek
        self.slider.trackSize = CGSize(width: 670, height: 12)
        self.slider.thumbSize = CGSize(width: 43, height: 20)
        self.slider.accessibilityTitle = "Moment in the mix"
        self.slider.accessibilityValueFormatter = { "\(Int(($0 * 100).rounded()))%" }
        self.slider.onChange = { [weak self] value in
            guard let self else { return }
            self.isPlaying = false
            self.demo.move(to: value)
            self.refresh()
        }
    }

    override func begin() {
        super.begin()
        self.isStill = self.reducesMotion()
        self.automix.waveformView.reducesMotion = self.reducesMotion
        self.automix.waveformView.setEffectivelyVisible(true)
        if self.isStill {
            self.demo.moveIntoBlend()
        }
        self.ticker.setEffectivelyVisible(true)
        self.refresh()
    }

    override func end() {
        super.end()
        self.ticker.setEffectivelyVisible(false)
        self.automix.waveformView.setEffectivelyVisible(false)
    }

    private func change(_ change: (inout HelpAutomixDemo) -> Void) {
        change(&self.demo)
        if self.isStill {
            self.demo.moveIntoBlend()
        }
        self.refresh()
    }

    private func playOrStep() {
        if self.isStill {
            self.demo.step()
        } else {
            self.isPlaying.toggle()
        }
        self.refresh()
    }

    private func advance(by seconds: TimeInterval) {
        self.demo.advance(by: seconds)
        self.refresh()
    }

    private func refresh() {
        let isMoving = self.isPlaying && !self.isStill
        self.ticker.setContinuousRenderingPaused(!isMoving)
        self.playKey.label = self.isStill ? "NEXT STEP" : self.isPlaying ? "PAUSE" : "PLAY"

        var settings = AutomixSettings()
        settings.enabled = true
        settings.blendBars = self.demo.bars
        settings.transition = self.demo.transition
        self.automix.show(settings)
        // It follows the user's own music otherwise.
        self.automix.waveformView.setContinuousRenderingPaused(!isMoving)
        let now = CACurrentMediaTime()
        self.automix.waveformView.show(self.demo.clock, at: now)
        self.automix.statusView.show(self.demo.clock, at: now)
        self.slider.value = self.demo.fraction

        let caption = self.demo.caption
        if caption.title != self.title.stringValue || caption.text != self.text.stringValue {
            self.title.show(caption.title)
            self.title.place(x: 14, y: Self.infoWell.minY + 10, width: 740)
            self.text.show(caption.text)
            self.text.place(x: 14, y: Self.infoWell.minY + 36, width: 600)
        }
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        self.window?.firstResponder === self.slider && self.slider.handleArrowKey(event)
    }

    override var focusViews: [NSView] {
        self.automix.blendKeys + [self.automix.bassSwapKey, self.automix.crossfadeKey, self.playKey, self.slider]
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for well in [Self.stageWell, Self.infoWell] {
            self.skin.displayWell(well, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
        }
    }
}

/// Reports the time between frames while it runs; it draws nothing.
final class HelpTicker: AmpXContinuousView {
    var onTick: ((TimeInterval) -> Void)?
    private var last: TimeInterval?

    override func setContinuousRenderingPaused(_ paused: Bool) {
        super.setContinuousRenderingPaused(paused)
        if paused {
            self.last = nil
        }
    }

    override func tick(at time: TimeInterval) {
        let elapsed = self.last.map { min(time - $0, 0.1) } ?? 0
        self.last = time
        self.onTick?(elapsed)
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }
}
