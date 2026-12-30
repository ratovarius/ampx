import Foundation

/// What AmpX hears from rekordbox. The lights and the Rekordbox window both read this one state.
struct RekordboxFollowStatus: Equatable, Sendable {
    /// A status comes four times a second. After this long without one, the lights stop as in a pause.
    private static let goodFor = 3.0

    enum Phase: Equatable, Sendable {
        /// `closed`: rekordbox isn't running. `paused`: silence.
        case off, closed, paused, searching, following, holding
    }

    enum Problem: Equatable, Sendable {
        case noFolder, noDatabase
        /// Not a sound since AmpX started to listen: nothing plays, or macOS doesn't allow it. The two look the same.
        case noSound
        /// The playing track has no file or no beat grid.
        case noData
    }

    var phase = Phase.off
    var problem: Problem?
    /// rekordbox's, such as "6.8.8".
    var version: String?
    /// The live track. While searching after a pause, the paused one.
    var now: AutomixStatus.Deck?
    /// The other track, the one loaded last.
    var also: AutomixStatus.Deck?
    var loaded = 0
    /// The look when `now` was last followed, for a hold or a pause. Nil while following.
    var frozenLook: LightsLook?
    /// `now`'s time and rate at `host`.
    var fileTime = 0.0
    var rate = 1.0
    var host = 0.0

    /// Goes on at `rate` while following or holding, else stands still.
    func time(at host: Double) -> Double {
        self.phase == .following || self.phase == .holding ? self.fileTime + (host - self.host) * self.rate : self.fileTime
    }

    /// Nil when there is nothing to follow: the player decides.
    func moment(at host: Double) -> LightsMoment? {
        switch (self.phase, self.now) {
        case (.off, _), (.closed, _), (.paused, nil), (.following, nil), (.holding, nil):
            nil
        case (.paused, _?), (.searching, _?):
            LightsMoment(transport: .paused, clock: nil, host: host)
        case (.searching, nil):
            // The look of a track without a grid is Home.
            self.playing(Self.unknown, at: host)
        case let (.following, now?), let (.holding, now?):
            self.playing(now, at: host)
        }
    }

    private func playing(_ deck: AutomixStatus.Deck, at host: Double) -> LightsMoment {
        var status = AutomixStatus()
        status.phase = .planned
        status.now = deck
        let clock = MixClock(status: status, fileTime: self.time(at: host), rate: self.rate)
        return LightsMoment(
            transport: .playing, clock: clock, host: host, holds: self.phase == .holding, goodUntil: self.host + Self.goodFor
        )
    }

    private static let unknown = AutomixStatus.Deck(
        trackID: UUID(), url: nil, title: "", bpm: nil, camelot: nil, grid: nil, duration: 0
    )
}
