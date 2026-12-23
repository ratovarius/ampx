import Foundation

/// The TEMPO slider's range; SHIFT + BEAT SYNC cycles it (WIDE is left out).
enum TempoRange: Double, CaseIterable, Sendable {
    case six = 0.06, ten = 0.10, sixteen = 0.16

    var next: TempoRange {
        switch self {
        case .six: .ten
        case .ten: .sixteen
        case .sixteen: .six
        }
    }
}

/// A deck's speed: the TEMPO slider, the jog wheel's bend and BEAT SYNC. Pure.
struct DeckTempo: Equatable, Sendable {
    var range: TempoRange = .ten
    /// −1 at the top (minus) … +1 at the bottom (plus), as printed on the FLX4.
    var slider: Double = 0
    /// The jog wheel's temporary bend, as a fraction: +0.03 is 3% faster.
    var bend: Double = 0
    /// Set while BEAT SYNC is on; overrides the slider.
    var syncRate: Double?
    /// BEAT SYNC's small correction that keeps the beats together, as a fraction. Not shown on screen.
    var syncTrim: Double = 0
    /// The tempo BEAT SYNC left behind, held until the slider moves.
    private(set) var heldRate: Double?

    var rate: Double {
        self.baseRate * (1 + self.bend) * (1 + self.syncTrim)
    }

    /// The tempo change shown on screen, without the bend.
    var percent: Double {
        (self.baseRate - 1) * 100
    }

    private var baseRate: Double {
        self.syncRate ?? self.heldRate ?? (1 + self.slider * self.range.rawValue)
    }

    mutating func moveSlider(to value: Double) {
        self.slider = min(max(value, -1), 1)
        self.heldRate = nil
    }

    /// Keyboard TEMPO: moves the slider by `percentPoints` of tempo, from the tempo now playing.
    mutating func step(_ percentPoints: Double) {
        let start = self.heldRate.map { ($0 - 1) / self.range.rawValue } ?? self.slider
        self.moveSlider(to: start + percentPoints / 100 / self.range.rawValue)
    }

    mutating func cancelSync() {
        guard let syncRate = self.syncRate else { return }
        self.heldRate = syncRate
        self.syncRate = nil
        self.syncTrim = 0
    }
}

/// BEAT SYNC maths over two rekordbox beatgrids. Pure.
enum BeatSync {
    static func rate(followerGrid: MixGrid?, followerTime: Double, leaderGrid: MixGrid?, leaderTime: Double, leaderRate: Double) -> Double? {
        guard let followerGrid, let leaderGrid else { return nil }
        let followerBPM = followerGrid.localBPM(at: followerTime)
        guard followerBPM > 0 else { return nil }
        return leaderGrid.localBPM(at: leaderTime) * leaderRate / followerBPM
    }

    static func phaseOffset(followerGrid: MixGrid, followerTime: Double, leaderGrid: MixGrid, leaderTime: Double) -> Double {
        let beats = self.nearest(leaderGrid.beat(at: leaderTime) - followerGrid.beat(at: followerTime))
        return beats * 60 / followerGrid.localBPM(at: followerTime)
    }

    /// The speed-up that brings a deck `beatsBehind` back in about half a second, at most 1%, too little to hear.
    static func trim(beatsBehind: Double, bpm: Double) -> Double {
        min(max(self.nearest(beatsBehind) * 60 / bpm * 2, -0.01), 0.01)
    }

    /// A distance in beats without its whole beats: above −0.5, up to 0.5.
    private static func nearest(_ beats: Double) -> Double {
        beats - (beats - 0.5).rounded(.up)
    }
}
