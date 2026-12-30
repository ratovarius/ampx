import Foundation

/// What Automix is doing, published by the coordinator for the Automix window (its spec § How it fits the code).
struct AutomixStatus: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case stopped, off
        case lastTrack(autoAdd: Bool)
        case planned, mixing
    }

    struct Deck: Equatable, Sendable {
        let trackID: UUID
        let url: URL?
        /// `Artist - Title`.
        let title: String
        let bpm: Double?
        let camelot: String?
        let grid: MixGrid?
        let duration: Double
        var phrases: RekordboxPhraseAnalysis?
        var genre: String?
        var vocals: [VocalStretch]?

        var marks: TrackMarks {
            TrackMarks(grid: self.grid, phrases: self.phrases, vocals: self.vocals, duration: self.duration)
        }
    }

    var phase = Phase.stopped
    /// The track on top: A until the blend ends, also after the bass swap made B the live track.
    var now: Deck?
    var next: Deck?
    /// Nil when nothing follows, or when less than a second is left to mix in.
    var plan: MixPlan?
    /// Whether the running mix has made `next` the live track. Their ids can't tell: Repeat can mix a track into itself.
    var hasSwitched = false
    /// The rate A plays at into the mix.
    var outgoingRate = 1.0
    /// 0…1 through the return to the track's own tempo; nil when not easing.
    var easing: Double?
    var canMixNow = false

    var live: Deck? {
        self.hasSwitched ? self.next : self.now
    }
}

/// A status at one moment of playback. The live track is `now`, or `next` once a running mix has switched to it.
struct MixClock: Equatable, Sendable {
    let status: AutomixStatus
    /// The live track's position and rate.
    let fileTime: Double
    let rate: Double

    /// Seconds of playback since the mix started, negative before it. Without a plan, counted from the track's end.
    var mixTime: Double {
        let rate = max(self.rate, 0.000_1)
        guard let plan = self.status.plan else { return (self.fileTime - (self.status.now?.duration ?? 0)) / rate }
        return (self.fileTime - (self.status.hasSwitched ? plan.incomingStart : plan.outgoingStart)) / rate
    }

    /// The mix's length and its bass change, in seconds of playback from its start.
    var mixLength: Double {
        (self.status.plan?.length ?? 0) / self.status.outgoingRate
    }

    var switchTime: Double {
        self.status.plan.map { ($0.switchTime - $0.outgoingStart) / self.status.outgoingRate } ?? 0
    }

    /// The rate each track plays at in the mix, and A before it.
    private func rate(_ side: CrossfadeReason.Side) -> Double {
        if (side == .next) == self.status.hasSwitched {
            return self.rate
        }
        guard side == .next else { return self.status.outgoingRate }
        return if case let .beatmatched(rate, _) = self.status.plan?.kind { rate } else { 1 }
    }

    /// A track's own time at `mixTime`, also where it doesn't play; nil without the track.
    func fileTime(_ side: CrossfadeReason.Side, mixTime: Double) -> Double? {
        guard (side == .playing ? self.status.now : self.status.next) != nil else { return nil }
        if (side == .next) == self.status.hasSwitched {
            return self.fileTime + (mixTime - self.mixTime) * self.rate
        }
        let start = side == .playing ? self.status.plan?.outgoingStart : self.status.plan?.incomingStart
        return start.map { $0 + mixTime * self.rate(side) }
    }

    /// The tempo a track is heard at: the next one's own until the mix starts.
    func tempo(_ side: CrossfadeReason.Side) -> Double? {
        guard let deck = side == .playing ? self.status.now : self.status.next else { return nil }
        let rate = side == .next && self.status.phase != .mixing ? 1 : self.rate(side)
        let time = self.fileTime(side, mixTime: self.mixTime) ?? 0
        return (deck.grid?.localBPM(at: time) ?? deck.bpm).map { $0 * rate }
    }
}
