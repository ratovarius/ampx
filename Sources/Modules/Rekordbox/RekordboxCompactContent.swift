import AppKit

/// The collapsed Rekordbox window: the FOLLOW key, the countdown and the bar cells.
final class RekordboxCompactContent: AmpXCompactModuleView {
    var source: (follower: RekordboxFollower, lights: LightsController)?

    init(skin: any AmpXSkin) {
        super.init(moduleID: .rekordbox, skin: skin)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
