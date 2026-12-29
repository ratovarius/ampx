import Foundation

/// What a mix's vocals did to its plan (better mixes spec § Vocal clashes).
enum MixVocals: Equatable, Sendable {
    /// Starts this many bars earlier than usual.
    case moved(bars: Int)
    /// Lasts only this many bars.
    case shortened(bars: Int)
    /// Both tracks sing, and no other place was better.
    case overlap
}

enum VocalClash {
    /// Seconds of both tracks singing that still sound fine.
    static let limit = 4.0

    static func isClash(_ plan: MixPlan, outgoing: AutomixTrack, incoming: AutomixTrack, outgoingRate: Double) -> Bool {
        self.seconds(plan, outgoing: outgoing, incoming: incoming, outgoingRate: outgoingRate) > self.limit + 1e-6
    }

    /// How long both tracks sing during the blend, as heard. 0 without data.
    static func seconds(_ plan: MixPlan, outgoing: AutomixTrack, incoming: AutomixTrack, outgoingRate: Double) -> Double {
        guard case let .beatmatched(rate, _) = plan.kind, let outgoingVocals = outgoing.vocals, let incomingVocals = incoming.vocals
        else { return 0 }
        /// The incoming track's time on the outgoing one's.
        func placed(_ time: Double) -> Double {
            plan.outgoingStart + (time - plan.incomingStart) * outgoingRate / rate
        }
        let end = plan.outgoingStart + plan.length
        var total = 0.0
        for a in outgoingVocals {
            for b in incomingVocals {
                let overlap = min(a.end, placed(b.end), end) - max(a.start, placed(b.start), plan.outgoingStart)
                total += max(0, overlap)
            }
        }
        return total / outgoingRate
    }
}
