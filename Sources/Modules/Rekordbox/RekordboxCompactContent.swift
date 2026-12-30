import AppKit

/// The collapsed Rekordbox window: the FOLLOW key, the countdown and the bar cells.
final class RekordboxCompactContent: AmpXCompactModuleView {
    var source: RekordboxDisplayView.Source? {
        didSet {
            self.statusView.follow(self.source)
            RekordboxKeys.connect(self.source, follow: self.followKey)
        }
    }

    let followKey: AmpXButton
    let statusView: RekordboxStatusView

    init(skin: any AmpXSkin) {
        self.followKey = AmpXButton(skin: skin)
        self.statusView = RekordboxStatusView(skin: skin, style: .compact)
        super.init(moduleID: .rekordbox, skin: skin)
        self.followKey.configureAutomixKey("FOLLOW", lampX: 6)
        self.followKey.confinesHitTestingToBounds = true
        self.followKey.focusRingInset = 1
        RekordboxKeys.name(self.followKey)
        self.addSubview(self.followKey)
        self.addSubview(self.statusView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var protectedRects: [CGRect] {
        super.protectedRects + [AmpXCompactMetrics.rekordboxFollowKey]
    }

    override func layout() {
        super.layout()
        self.followKey.frame = AmpXCompactMetrics.rekordboxFollowKey
        self.followKey.centerAutomixLabel()
        self.statusView.frame = AmpXCompactMetrics.rekordboxStatus
    }

    /// The display is part of the title bar: it drags the window.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self.statusView ? self : view
    }
}
