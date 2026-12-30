import AppKit
import Combine

/// The Automix window (Automix window spec): Automix's settings as keys, and what it is doing.
final class AutomixModuleContent: AmpXModuleContent {
    /// Set once, before the window shows.
    var coordinator: AutomixCoordinator? {
        didSet {
            self.bind()
            self.waveformView.follow(self.coordinator)
            self.statusView.follow(self.coordinator)
        }
    }

    let waveformView: AutomixWaveformView
    let statusView: AutomixStatusView
    let setupView: AutomixSetupView
    var onAddLibraryFolder: (() -> Void)?

    let onKey: AmpXButton
    /// 8, 16 and 32 bars.
    let blendKeys: [AmpXButton]
    let bassSwapKey: AmpXButton
    let crossfadeKey: AmpXButton
    let autoAddKey: AmpXButton
    let mixNowKey: AmpXButton
    private var cancellables = Set<AnyCancellable>()
    private var rekordboxCancellable: AnyCancellable?
    /// Nil until the library has answered.
    private var hasRekordboxData: Bool?
    private var phase = AutomixStatus.Phase.stopped

    init(
        skin: any AmpXSkin, audioPlayer: AudioPlayer, waveforms: WaveformStore = WaveformStore(),
        palettes: AutomixWaveformPaletteStore = AutomixWaveformPaletteStore()
    ) {
        self.waveformView = AutomixWaveformView(skin: skin, audioPlayer: audioPlayer, waveforms: waveforms, palettes: palettes)
        self.statusView = AutomixStatusView(skin: skin, audioPlayer: audioPlayer, style: .full)
        self.setupView = AutomixSetupView(skin: skin)
        self.onKey = AmpXButton(skin: skin)
        self.blendKeys = AutomixSettings.blendChoices.map { _ in AmpXButton(skin: skin) }
        self.bassSwapKey = AmpXButton(skin: skin)
        self.crossfadeKey = AmpXButton(skin: skin)
        self.autoAddKey = AmpXButton(skin: skin)
        self.mixNowKey = AmpXButton(skin: skin)
        super.init(skin: skin)
        self.waveformView.onSeek = { [weak audioPlayer] in audioPlayer?.seek(to: $0) }
        self.waveformView.frame = AmpXMetrics.automixWaveforms
        self.statusView.frame = AmpXMetrics.automixStatus
        self.addSubview(self.waveformView)
        self.addSubview(self.statusView)
        self.setupView.frame = AmpXMetrics.automixWaveforms
        self.setupView.isHidden = true
        self.setupView.addFolderKey.action = { [weak self] in self?.onAddLibraryFolder?() }
        self.addSubview(self.setupView)
        self.configureKeys()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Keys

    private func configureKeys() {
        typealias Metrics = AmpXMetrics
        self.add(self.onKey, "ON", at: Metrics.automixOnKey, title: "Automix on", tip: "Turn Automix on or off", lampX: 9) {
            $0.enabled.toggle()
        }
        for ((key, bars), frame) in zip(zip(self.blendKeys, AutomixSettings.blendChoices), Metrics.automixBlendKeys) {
            self.add(key, "\(bars)", at: frame, title: "Blend over \(bars) bars", tip: "Blend tracks over \(bars) bars") {
                $0.blendBars = bars
            }
        }
        self.add(
            self.bassSwapKey, "BASS SWAP", at: Metrics.automixBassSwapKey, title: "Bass Swap",
            tip: "Only one track's bass plays at a time; it changes over at a bar line"
        ) { $0.transition = .bassSwap }
        self.add(
            self.crossfadeKey, "CROSSFADE", at: Metrics.automixCrossfadeKey, title: "Crossfade",
            tip: "Fade between the tracks, bass included"
        ) { $0.transition = .crossfade }
        self.add(
            self.autoAddKey, "AUTO-ADD", at: Metrics.automixAutoAddKey, title: "Auto-add",
            tip: "Add a track that mixes well when the Playlist ends", lampX: 13
        ) { $0.continueWithMixesWell.toggle() }

        self.add(self.mixNowKey, "MIX NOW", at: Metrics.automixMixNowKey, title: "Mix now", tip: "Start the next mix at the next bar")
        self.mixNowKey.isToggle = false
        self.mixNowKey.showsActiveFace = false
        self.mixNowKey.isEnabled = false
        self.mixNowKey.action = { [weak self] in
            guard let coordinator = self?.coordinator else { return }
            Task { await coordinator.mixNow() }
        }
    }

    /// A key with a lamp is a switch; one without stays pressed while it is the chosen one.
    private func add(
        _ key: AmpXButton, _ label: String, at frame: CGRect, title: String, tip: String, lampX: CGFloat? = nil,
        change: ((inout AutomixSettings) -> Void)? = nil
    ) {
        key.frame = frame
        key.configureAutomixKey(label, lampX: lampX)
        key.centerAutomixLabel()
        key.accessibilityTitle = title
        key.toolTip = tip
        if let change {
            key.action = { [weak self] in
                guard let settings = self?.coordinator?.settings else { return }
                change(&settings.settings)
            }
        }
        self.addSubview(key)
    }

    // MARK: - State

    /// Follows whether the library reads rekordbox's data; without it, the setup steps show while nothing is mixed.
    func follow(rekordboxData: AnyPublisher<Bool?, Never>) {
        self.rekordboxCancellable = rekordboxData.sink { [weak self] in
            self?.hasRekordboxData = $0
            self?.updateSetup()
        }
    }

    private func updateSetup() {
        let isIdle = self.phase == .stopped || self.phase == .off
        let showsSetup = self.hasRekordboxData == false && isIdle
        self.setupView.isHidden = !showsSetup
        self.waveformView.isHidden = showsSetup
    }

    private func bind() {
        self.cancellables = []
        guard let coordinator = self.coordinator else { return }
        coordinator.settings.$settings
            .sink { [weak self] settings in self?.show(settings) }
            .store(in: &self.cancellables)
        coordinator.$status
            .map(\.canMixNow)
            .removeDuplicates()
            .sink { [weak self] in self?.mixNowKey.isEnabled = $0 }
            .store(in: &self.cancellables)
        coordinator.$status
            .map(\.phase)
            .removeDuplicates()
            .sink { [weak self] in
                self?.phase = $0
                self?.updateSetup()
            }
            .store(in: &self.cancellables)
    }

    /// Internal for Help, which shows its own settings.
    func show(_ settings: AutomixSettings) {
        self.onKey.isActive = settings.enabled
        for (key, bars) in zip(self.blendKeys, AutomixSettings.blendChoices) {
            key.isActive = settings.blendBars == bars
        }
        self.bassSwapKey.isActive = settings.transition == .bassSwap
        self.crossfadeKey.isActive = settings.transition == .crossfade
        self.autoAddKey.isActive = settings.continueWithMixesWell
    }

    // MARK: - Drawing

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        self.drawChassis(in: context)
        AmpXLabel(text: "BARS", color: skin.textDim, fontSize: 10, weight: .regular)
            .draw(x: 165, baseline: 52.5 - AmpXMetrics.headerHeight, context: context, skin: skin)
    }
}

extension AmpXButton {
    /// With `lampX` a switch with a lamp there; without it a choice that stays pressed.
    func configureAutomixKey(_ label: String, lampX: CGFloat?) {
        self.label = label
        self.labelFontSize = AmpXMetrics.automixKeyFontSize
        self.isToggle = true
        if let lampX {
            self.showsActiveIndicator = true
            self.indicatorRect = CGRect(origin: CGPoint(x: lampX, y: 0), size: AmpXMetrics.keyLampSize)
        } else {
            self.showsActiveFace = true
        }
    }

    /// Centers a switch's lamp and label in the key's height, once it has its frame.
    func centerAutomixLabel() {
        guard let lamp = self.indicatorRect else { return }
        self.indicatorRect = CGRect(x: lamp.minX, y: (self.bounds.height - lamp.height) / 2, width: lamp.width, height: lamp.height)
        self.labelBaselineOrigin = CGPoint(x: lamp.maxX + 7.5, y: (self.bounds.height + self.labelFont.capHeight) / 2)
    }
}
