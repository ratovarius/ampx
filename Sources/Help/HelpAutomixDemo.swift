import Foundation

/// A mix from Night Drive into Skyline, for Help. `clock` is what the real Automix window would show.
struct HelpAutomixDemo {
    /// Bars shown before the mix and after it.
    private static let lead = 4.0
    /// A blend's length on screen, however many bars it has.
    private static let blendSeconds = 11.0

    var bars = 16 {
        didSet { self.position = -2 }
    }

    var transition = TransitionStyle.bassSwap
    /// In bars from the start of the mix.
    private(set) var position = -3.0

    private var length: Double {
        Double(self.bars)
    }

    var fraction: Double {
        (self.position + Self.lead) / (self.length + 2 * Self.lead)
    }

    mutating func advance(by seconds: Double) {
        self.position += seconds * self.length / Self.blendSeconds
        if self.position > self.length + Self.lead {
            self.position = -Self.lead
        }
    }

    mutating func move(to fraction: Double) {
        self.position = fraction * (self.length + 2 * Self.lead) - Self.lead
    }

    /// Without motion: a moment with both tracks playing, and from there a quarter of the blend at a time.
    mutating func moveIntoBlend() {
        self.position = self.length * 0.3
    }

    mutating func step() {
        self.position = self.position >= self.length ? -2 : self.position + self.length / 4
    }

    @MainActor
    var clock: MixClock {
        var status = AutomixStatus()
        guard self.position >= self.length else {
            status.phase = self.position < 0 ? .planned : .mixing
            status.now = HelpSamples.nightDrive
            status.next = HelpSamples.skyline
            status.plan = HelpSamples.mix(bars: self.bars, transition: self.transition)
            return MixClock(status: status, fileTime: HelpSamples.mixStart + self.position * HelpSamples.bar, rate: 1)
        }
        let easing = (self.position - self.length) / Self.lead
        status.phase = .planned
        status.now = HelpSamples.skyline
        status.next = HelpSamples.staticBloom
        status.plan = HelpSamples.mix(bars: self.bars, transition: self.transition)
        status.easing = easing
        let skylineBar = 240 / 128.0
        return MixClock(status: status, fileTime: self.position * skylineBar, rate: (127 + easing) / 128)
    }

    var caption: (title: String, text: String) {
        let (title, text) = self.moment
        return switch self.bars {
        case 8: (title, "\(text) 8 bars: a quick change, about 15 seconds.")
        case 32: (title, "\(text) 32 bars: a long, slow blend, about a minute.")
        default: (title, text)
        }
    }

    private var moment: (title: String, text: String) {
        let change = self.length / 2
        return switch self.position {
        case ..<0: (
                "Night Drive is playing",
                "Automix has picked the moment to leave it, near the end and at the start of a phrase. "
                    + "The next track is already set to the same speed."
            )
        case self.length...: (
                "The mix is done",
                "Only Skyline is left, and it eases back to its own speed. Automix then looks for the next mix."
            )
        case _ where self.transition == .crossfade: (
                "Both tracks fade together",
                "One gets quieter while the other gets louder, bass included. Simple, but two basses can sound muddy."
            )
        case ..<(change - 0.5): (
                "The next track slips in without its bass",
                "Its beats land on top of the ones you hear. The first track still has the bass, so it stays clean."
            )
        case ..<(change + 0.5): (
                "The bass changes over",
                "At a bar line, the bass leaves the first track and enters the next one. You hear the energy change, not a gap."
            )
        default: (
                "The first track fades out",
                "Skyline has the bass now, and Night Drive leaves quietly."
            )
        }
    }
}
