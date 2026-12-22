import AppKit
import Combine

/// The collapsed Automix window: the ON key, the countdown and the bar cells.
final class AutomixCompactContent: AmpXCompactModuleView {
    var coordinator: AutomixCoordinator? {
        didSet {
            self.statusView.follow(self.coordinator)
            self.settingsSubscription = self.coordinator?.settings.$settings.sink { [weak onKey] in onKey?.isActive = $0.enabled }
        }
    }

    let onKey: AmpXButton
    let statusView: AutomixStatusView
    private var settingsSubscription: AnyCancellable?

    init(skin: any AmpXSkin, audioPlayer: AudioPlayer) {
        self.onKey = AmpXButton(skin: skin)
        self.statusView = AutomixStatusView(skin: skin, audioPlayer: audioPlayer, style: .compact)
        super.init(moduleID: .automix, skin: skin)
        self.onKey.configureAutomixKey("ON", lampX: 6)
        self.onKey.accessibilityTitle = "Automix on"
        self.onKey.toolTip = "Turn Automix on or off"
        self.onKey.confinesHitTestingToBounds = true
        self.onKey.focusRingInset = 1
        self.onKey.action = { [weak self] in self?.coordinator?.settings.settings.enabled.toggle() }
        self.addSubview(self.onKey)
        self.addSubview(self.statusView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var protectedRects: [CGRect] {
        super.protectedRects + [AmpXCompactMetrics.automixOnKey]
    }

    override func layout() {
        super.layout()
        self.onKey.frame = AmpXCompactMetrics.automixOnKey
        self.onKey.centerAutomixLabel()
        self.statusView.frame = AmpXCompactMetrics.automixStatus
    }

    /// The display is part of the title bar: it drags the window.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self.statusView ? self : view
    }
}
