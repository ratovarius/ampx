import Foundation

/// Where a rehearsal jumps around one of Automix's transitions, and what it shows (Rehearse Transitions spec). Pure.
enum RehearsalPlan {
    /// Playback heard before the mix-out.
    static let leadIn = 30.0
    /// Playback heard after the blend ends.
    static let tail = 15.0

    /// Where A starts playing: 30 s of playback before the mix-out, at A's rate.
    static func leadInStart(_ plan: MixPlan, outgoingRate: Double) -> Double {
        max(0, plan.outgoingStart - self.leadIn * outgoingRate)
    }

    /// B's file time 15 s of playback after the blend ends.
    static func resumeJump(_ plan: MixPlan, outgoingRate: Double, incomingRate: Double) -> Double {
        plan.incomingStart + (plan.length / max(outgoingRate, 0.000_1)) * incomingRate + self.tail * incomingRate
    }

    /// `3/19  A → B  out bar 113 · 8A → 9A (+1) · 124.0 → 125.5 (+1.2%) · Intro/Outro 32 bars`; parts without data
    /// are left out, and a track without a grid shows the mix-out as a time.
    static func caption(
        index: Int, count: Int, a: Track, b: Track, plan: MixPlan, method: MixPointMethod,
        aGrid: MixGrid?, aKey: String?, bKey: String?, aBPM: Double?, bBPM: Double?
    ) -> String {
        var parts: [String] = []
        if let aGrid {
            parts.append("out bar \(Int(floor(aGrid.bar(at: plan.outgoingStart) + 1e-6)) + 1)")
        } else {
            let seconds = Int(plan.outgoingStart.rounded(.down))
            parts.append(String(format: "out %d:%02d", seconds / 60, seconds % 60))
        }
        if let aKey, let bKey {
            let relation = MixesWell.keyRelation(aKey, bKey).map { " (\($0.tag))" } ?? ""
            parts.append("\(aKey) → \(bKey)\(relation)")
        }
        if let aBPM, let bBPM, aBPM > 0 {
            parts.append(String(format: "%.1f → %.1f (%+.1f%%)", aBPM, bBPM, (bBPM / aBPM - 1) * 100))
        }
        switch plan.kind {
        case .crossfade:
            parts.append(String(format: "Crossfade %g s", MixPoints.crossfadeLength))
        case .beatmatched:
            parts.append("\(method == .introOutro ? "Intro/Outro" : "Last Phrase") \(plan.blendBars) bars")
        }
        return "\(index)/\(count)  \(a.title) → \(b.title)  " + parts.joined(separator: " · ")
    }
}
