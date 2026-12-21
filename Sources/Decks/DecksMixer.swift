import Foundation

/// CFX as rekordbox's default FILTER: off at the centre, low-pass to the left, high-pass to the right.
enum FilterSetting: Equatable, Sendable {
    case off, lowPass(Float), highPass(Float)
}

/// One mixer channel's knobs and fader. Knobs are 0…1 with 0.5 at the centre; CFX is −1…1.
struct ChannelStrip: Equatable, Sendable {
    var trim = 0.5
    var hi = 0.5
    var mid = 0.5
    var low = 0.5
    var cfx = 0.0
    var fader = 0.0
    var cue = false
}

/// The FLX4 mixer section's state and its curves (Practice Decks spec § Mixer; curves pinned in the plan). Pure.
struct DecksMixer: Equatable, Sendable {
    var channels = [ChannelStrip(), ChannelStrip()]
    /// 0 is hard left (deck 1), 1 hard right (deck 2).
    var crossfader = 0.5
    var masterLevel = 0.8
    var masterCue = false
    /// 0 is CUE only, 1 is master (MST) only.
    var headphonesMix = 0.5
    var headphonesLevel = 0.7

    /// −∞ … +9 dB, unity at the centre.
    static func trimGain(_ t: Double) -> Float {
        if t <= 0.5 {
            return Float((t / 0.5) * (t / 0.5))
        }
        return Float(pow(10, 9 * (t - 0.5) / 0.5 / 20))
    }

    /// −26 … +6 dB, 0 at the centre.
    static func eqDecibels(_ t: Double) -> Float {
        t < 0.5 ? Float(-26 * (1 - t / 0.5)) : Float(6 * (t - 0.5) / 0.5)
    }

    static func filter(_ c: Double) -> FilterSetting {
        if abs(c) <= 0.02 {
            return .off
        }
        if c < 0 {
            return .lowPass(Self.tenths(20000 * pow(100.0 / 20000, -c)))
        }
        return .highPass(Self.tenths(20 * pow(10000.0 / 20, c)))
    }

    func channelGain(_ index: Int) -> Float {
        let fader = self.channels[index].fader
        let angle = self.crossfader * .pi / 2
        let crossfade = index == 0 ? cos(angle) : sin(angle)
        return Float(fader * fader * crossfade)
    }

    var headphoneGains: (cue: Float, master: Float) {
        (Float(min(1, 2 * (1 - self.headphonesMix))), Float(min(1, 2 * self.headphonesMix)))
    }

    /// LOAD is refused while that deck plays and its channel is audible.
    func loadAllowed(deck: Int, isPlaying: Bool) -> Bool {
        !isPlaying || self.channelGain(deck) <= 0.001
    }

    private static func tenths(_ hz: Double) -> Float {
        Float((hz * 10).rounded() / 10)
    }
}
