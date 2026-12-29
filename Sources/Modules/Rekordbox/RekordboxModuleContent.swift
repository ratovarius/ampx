import AppKit

/// The Rekordbox window (follow rekordbox spec): what AmpX hears from rekordbox, where it is and what the lights do.
final class RekordboxModuleContent: AmpXModuleContent {
    /// Set once, before the window shows.
    var source: (follower: RekordboxFollower, lights: LightsController)?

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        self.drawChassis(in: context)
    }
}
