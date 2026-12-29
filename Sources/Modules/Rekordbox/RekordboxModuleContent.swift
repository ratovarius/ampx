import AppKit

/// The Rekordbox window (follow rekordbox spec): what AmpX hears from rekordbox, where it is and what the lights do.
final class RekordboxModuleContent: AmpXModuleContent {
    /// Set once, before the window shows.
    var source: RekordboxDisplayView.Source? {
        didSet {
            self.trackView.follow(self.source)
            self.statusView.follow(self.source)
            RekordboxKeys.connect(self.source, follow: self.followKey, lights: self.lightsKey)
        }
    }

    let followKey: AmpXButton
    let lightsKey: AmpXButton
    let trackView: RekordboxTrackView
    let statusView: RekordboxStatusView

    init(skin: any AmpXSkin, waveforms: WaveformStore = WaveformStore()) {
        self.followKey = AmpXButton(skin: skin)
        self.lightsKey = AmpXButton(skin: skin)
        self.trackView = RekordboxTrackView(skin: skin, waveforms: waveforms)
        self.statusView = RekordboxStatusView(skin: skin, style: .full)
        super.init(skin: skin)
        self.trackView.frame = AmpXMetrics.rekordboxTrack
        self.statusView.frame = AmpXMetrics.rekordboxStatus
        self.trackView.onInput = { [weak self] in self?.needsDisplay = true }
        self.addSubview(self.trackView)
        self.addSubview(self.statusView)
        for (key, label, frame) in [
            (self.followKey, "FOLLOW", AmpXMetrics.rekordboxFollowKey), (self.lightsKey, "LIGHTS", AmpXMetrics.rekordboxLightsKey),
        ] {
            key.frame = frame
            key.configureAutomixKey(label, lampX: 10)
            key.centerAutomixLabel()
            self.addSubview(key)
        }
        RekordboxKeys.name(self.followKey)
        self.lightsKey.accessibilityTitle = "Lights"
        self.lightsKey.toolTip = "Turn the lights on or off"
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        self.drawChassis(in: context)
        let place = AmpXMetrics.rekordboxInput
        AmpXLabel(text: self.trackView.readout?.input ?? "", color: skin.textDim, fontSize: 10.5, alignment: .right)
            .draw(x: place.x, baseline: place.y, context: context, skin: skin)
    }
}

/// Playback ▸ Follow rekordbox and Playback ▸ Lights as keys, which show what the menu changes too.
@MainActor
enum RekordboxKeys {
    static func connect(_ source: RekordboxDisplayView.Source?, follow followKey: AmpXButton, lights lightsKey: AmpXButton? = nil) {
        guard let (follower, lights) = source else { return }
        followKey.action = { [weak follower] in follower?.toggle() }
        lightsKey?.action = { [weak lights] in lights?.toggle() }
        Task { [weak followKey, weak lightsKey] in
            for await (follows, isLit) in Observations({ (follower.isOn, lights.isOn) }) {
                followKey?.isActive = follows
                lightsKey?.isActive = isLit
            }
        }
    }

    static func name(_ key: AmpXButton) {
        key.accessibilityTitle = "Follow rekordbox"
        key.toolTip = "Listen to what rekordbox plays"
    }
}
