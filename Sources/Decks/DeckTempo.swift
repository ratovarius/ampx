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

    var rate: Double {
        self.baseRate * (1 + self.bend)
    }

    /// The tempo change shown on screen, without the bend.
    var percent: Double {
        (self.baseRate - 1) * 100
    }

    private var baseRate: Double {
        self.syncRate ?? (1 + self.slider * self.range.rawValue)
    }

    /// Keyboard TEMPO: moves the slider by `percentPoints` of tempo.
    mutating func step(_ percentPoints: Double) {
        self.slider = min(max(self.slider + percentPoints / 100 / self.range.rawValue, -1), 1)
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
        let leaderPhase = Self.fraction(leaderGrid.beat(at: leaderTime))
        let followerPhase = Self.fraction(followerGrid.beat(at: followerTime))
        var delta = leaderPhase - followerPhase
        if delta > 0.5 { delta -= 1 }
        if delta <= -0.5 { delta += 1 }
        return delta * 60 / followerGrid.localBPM(at: followerTime)
    }

    private static func fraction(_ beat: Double) -> Double {
        beat - beat.rounded(.down)
    }
}
