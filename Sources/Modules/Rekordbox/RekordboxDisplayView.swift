import AppKit
import QuartzCore

/// A part of the Rekordbox window that draws what AmpX hears at the current moment. It only animates while a track moves on.
class RekordboxDisplayView: AmpXContinuousView {
    typealias Source = (follower: RekordboxFollower, lights: LightsController)

    private(set) var readout: RekordboxReadout?
    private(set) var status = RekordboxFollowStatus()
    private var lightsOn = false
    private var lastTick = -Double.infinity
    private var following: Task<Void, Never>?

    override init(skin: any AmpXSkin) {
        super.init(skin: skin)
        self.setContinuousRenderingPaused(true)
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func follow(_ source: Source?) {
        self.following?.cancel()
        guard let (follower, lights) = source else { return }
        self.show(follower.status, lightsOn: lights.isOn, at: CACurrentMediaTime())
        self.following = Task { [weak self] in
            for await (status, isOn) in Observations({ (follower.status, lights.isOn) }) {
                self?.show(status, lightsOn: isOn, at: CACurrentMediaTime())
            }
        }
    }

    func show(_ status: RekordboxFollowStatus, lightsOn: Bool, at host: Double) {
        (self.status, self.lightsOn) = (status, lightsOn)
        self.setContinuousRenderingPaused(status.phase != .following && status.phase != .holding)
        self.update(at: host)
    }

    /// Ten times a second: a whole track in the window's width moves less than that.
    override func tick(at time: TimeInterval) {
        guard time - self.lastTick >= 0.1 else { return }
        self.lastTick = time
        self.update(at: time)
    }

    private func update(at host: Double) {
        let last = self.readout, readout = RekordboxReadout(status: self.status, host: host, lightsOn: self.lightsOn)
        self.readout = readout
        self.redraw(readout, last: last, at: host)
    }

    /// Marks what differs from the picture on screen.
    func redraw(_ readout: RekordboxReadout, last: RekordboxReadout?, at _: Double) {
        if readout != last {
            self.needsDisplay = true
        }
    }

    func color(_ tone: RekordboxReadout.Tone) -> NSColor {
        switch tone {
        case .off: self.skin.textDim
        case .on: self.skin.green
        case .warning: self.skin.orange
        }
    }
}
