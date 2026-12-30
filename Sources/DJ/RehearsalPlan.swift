import Foundation

/// Where a rehearsal jumps around one of Automix's transitions, and what it shows (Rehearse Transitions spec). Pure.
enum RehearsalPlan {
    /// Playback heard before the mix-out.
    static let leadIn = 30.0
    /// Playback heard after the blend ends.
    static let tail = 15.0

    /// Where A starts playing: 30 s before the mix-out. A plays at its own tempo.
    static func leadInStart(_ plan: MixPlan) -> Double {
        max(0, plan.outgoingStart - self.leadIn)
    }

    /// B's file time 15 s of playback after the blend ends.
    static func resumeJump(_ plan: MixPlan, incomingRate: Double) -> Double {
        plan.incomingStart + (plan.length + self.tail) * incomingRate
    }

    /// One track of the pair, as the caption shows it.
    struct Side {
        let track: Track
        let key: String?
        let bpm: Double?
    }

    /// `3/19  A → B  out bar 113 · 8A → 9A (+1) · 124.0 → 125.5 (+1.2%) · Bass Swap 32 bars`; parts without data
    /// are left out, and a track without a grid shows the mix-out as a time.
    static func caption(
        index: Int, count: Int, a: Side, b: Side, plan: MixPlan, aGrid: MixGrid?
    ) -> String {
        var parts: [String] = []
        if let aGrid {
            parts.append("out bar \(Int(floor(aGrid.bar(at: plan.outgoingStart) + 1e-6)) + 1)")
        } else {
            let seconds = Int(plan.outgoingStart.rounded(.down))
            parts.append(String(format: "out %d:%02d", seconds / 60, seconds % 60))
        }
        if let aKey = a.key, let bKey = b.key {
            let relation = MixesWell.keyRelation(aKey, bKey).map { " (\($0.tag))" } ?? ""
            parts.append("\(aKey) → \(bKey)\(relation)")
        }
        if let aBPM = a.bpm, let bBPM = b.bpm, aBPM > 0 {
            parts.append(String(format: "%.1f → %.1f (%+.1f%%)", aBPM, bBPM, (bBPM / aBPM - 1) * 100))
        }
        switch plan.kind {
        case .crossfade:
            parts.append(String(format: "Crossfade %g s", MixPoints.crossfadeLength))
        case let .beatmatched(_, transition):
            parts.append("\(AmpXMenuCatalog.AutomixOption.title(transition)) \(plan.blendBars) bars")
        }
        return "\(index)/\(count)  \(a.track.title) → \(b.track.title)  " + parts.joined(separator: " · ")
    }
}
