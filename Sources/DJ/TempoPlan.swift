import Foundation

/// Tempo matching (DJ mode spec Revision 2 § Tempo). Pure.
enum TempoPlan {
    /// Beyond this rate change, a transition is a plain crossfade.
    static let clamp = 0.06

    /// The factor in {½, 1, 2} that brings `incoming` nearest `outgoing`: a half- or double-tempo track's beats line
    /// up one for two.
    static func octaveFactor(incoming: Double, outgoing: Double) -> Double {
        [1.0, 2.0, 0.5].min { abs(incoming * $0 - outgoing) < abs(incoming * $1 - outgoing) } ?? 1
    }

    /// The incoming deck's rate, or nil when it falls outside the clamp.
    static func matchRate(outgoingEffectiveBPM: Double, incomingLocalBPM: Double) -> Double? {
        guard outgoingEffectiveBPM > 0, incomingLocalBPM > 0 else { return nil }
        let normalised = incomingLocalBPM * self.octaveFactor(incoming: incomingLocalBPM, outgoing: outgoingEffectiveBPM)
        let rate = outgoingEffectiveBPM / normalised
        return abs(rate - 1) <= self.clamp + 1e-12 ? rate : nil
    }
}

/// Keeps B on A's beats although a deck plays rates in steps: each bar's rounding is made up in the next, which
/// holds the decks within about 2 ms. Pure.
struct RateCarry: Equatable, Sendable {
    private var owed = 0.0

    /// The rate to play for the next bar.
    mutating func next(_ rate: Double) -> Double {
        let played = AudioDeck.playedRate(rate + self.owed)
        self.owed += rate - played
        return played
    }
}

/// A track's return to its own tempo after a blend: equal steps, one per bar, over about 60 s (Automix sound spec
/// § Tempo). Pure.
struct TempoEase: Equatable, Sendable {
    private static let seconds = 60.0

    private let startRate: Double
    private let bars: Int

    init(startRate: Double, originalBPM: Double) {
        self.startRate = startRate
        self.bars = max(1, Int((Self.seconds * originalBPM / 240).rounded()))
    }

    func rate(afterBars bars: Int) -> Double {
        bars < self.bars ? self.startRate + (1 - self.startRate) * Double(bars) / Double(self.bars) : 1
    }
}
