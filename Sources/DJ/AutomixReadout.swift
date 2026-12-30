import Foundation

/// The Automix window's status text (its spec § Display). Pure.
struct AutomixReadout: Equatable, Sendable {
    enum Lamp: Equatable, Sendable {
        case off, on, warning
    }

    private(set) var label = ""
    /// Seconds to count down; nil shows nothing.
    private(set) var seconds: Int?
    private(set) var line = ""
    private(set) var detail = ""
    /// One per bar of the blend.
    private(set) var cells = 16
    private(set) var filled = 0.0
    /// The cell the bass changes at, for a Bass Swap.
    private(set) var swapCell: Int?
    private(set) var lamp = Lamp.off
    private(set) var lampText = ""
    /// The cells before the next track takes over.
    var leadCells: Int {
        self.isEasing ? self.cells : self.swapCell ?? self.cells / 2
    }

    private var isEasing = false
    /// Whether `detail` says why the mix isn't beat-matched, or that its vocals overlap.
    private(set) var isWarning = false

    init(clock: MixClock) {
        let status = clock.status
        self.label = "TRACK ENDS IN"
        self.seconds = (status.now?.duration ?? 0) > 0 ? Self.countdown(-clock.mixTime) : nil
        switch status.phase {
        case .stopped:
            self.label = ""
            self.seconds = nil
            self.line = "NOTHING PLAYING"
        case .off:
            self.line = "AUTOMIX IS OFF"
            self.detail = "TRACKS PLAY ONE AFTER ANOTHER"
            self.lampText = "NOT MIXING"
        case let .lastTrack(autoAdd):
            self.line = "LAST TRACK"
            self.detail = autoAdd ? "NOTHING TO ADD" : "AUTO-ADD IS OFF"
        case .planned, .mixing:
            guard let plan = status.plan else {
                self.line = "TOO LATE TO MIX"
                return
            }
            self.setMix(plan, clock: clock)
        }
    }

    private mutating func setMix(_ plan: MixPlan, clock: MixClock) {
        let isMixing = clock.status.phase == .mixing
        let progress = isMixing && clock.mixLength > 0 ? min(max(clock.mixTime / clock.mixLength, 0), 1) : 0
        self.label = isMixing ? "MIX ENDS IN" : "MIX IN"
        self.seconds = Self.countdown(isMixing ? clock.mixLength - clock.mixTime : -clock.mixTime)

        switch plan.kind {
        case .crossfade:
            self.lamp = .warning
            self.lampText = "CROSSFADE"
            self.line = "\(Int(clock.mixLength.rounded()))-SECOND CROSSFADE"
            self.detail = plan.reason.map(Self.text) ?? ""
            self.isWarning = true
        case let .beatmatched(rate, transition):
            self.lamp = .on
            self.lampText = "BEATMATCHED"
            self.cells = plan.blendBars
            if transition == .bassSwap {
                self.swapCell = Int((clock.switchTime / clock.mixLength * Double(plan.blendBars)).rounded())
                if isMixing, clock.mixTime < clock.switchTime {
                    self.label = "BASS SWAP IN"
                    self.seconds = Self.countdown(clock.switchTime - clock.mixTime)
                }
            }
            if isMixing {
                let bar = min(Int(progress * Double(plan.blendBars) + 1e-9) + 1, plan.blendBars)
                self.line = "MIXING · BAR \(bar) OF \(plan.blendBars)"
                self.detail = clock.status.next?.bpm.map { "TEMPO MATCHED \(Self.bpm($0)) → \(Self.bpm($0 * rate))" } ?? ""
            } else {
                self.line = "\(plan.blendBars) BARS · \(transition == .bassSwap ? "BASS SWAP" : "CROSSFADE")"
                let tempo = "NEXT TEMPO \(Self.percent((rate - 1) * 100))"
                self.detail = Self.key(clock.status).map { "\($0) · \(tempo)" } ?? tempo
            }
        }
        switch plan.vocals {
        case .overlap:
            self.detail = "VOCALS OVERLAP"
            self.isWarning = true
        case let .moved(bars) where !isMixing:
            self.detail = "MOVED \(bars) BARS EARLIER: VOCALS"
        case let .shortened(bars) where !isMixing:
            self.detail = "SHORTENED TO \(bars) BARS: VOCALS"
        case .moved, .shortened, nil:
            break
        }
        self.filled = progress * Double(self.cells)
        self.setEasing(clock)
    }

    private mutating func setEasing(_ clock: MixClock) {
        guard clock.status.phase == .planned, let easing = clock.status.easing, let grid = clock.status.now?.grid else { return }
        let bpm = grid.localBPM(at: clock.fileTime)
        self.line = "BACK TO ITS OWN TEMPO"
        self.detail = String(format: "%.2f → %.2f BPM", bpm * clock.rate, bpm)
        self.isWarning = false
        self.cells = 16
        self.filled = easing * 16
        self.isEasing = true
        self.swapCell = nil
    }

    /// With `filled` in steps a display can show, so equal readouts look equal.
    var rounded: AutomixReadout {
        var copy = self
        copy.filled = (self.filled * 24).rounded() / 24
        return copy
    }

    // MARK: - Text

    private static func countdown(_ seconds: Double) -> Int {
        max(0, Int((seconds - 1e-6).rounded(.up)))
    }

    private static func bpm(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private static func percent(_ value: Double) -> String {
        let digits = String(format: "%.1f%%", abs(value))
        guard digits != "0.0%" else { return "±\(digits)" }
        return (value > 0 ? "+" : "\u{2212}") + digits
    }

    private static func key(_ status: AutomixStatus) -> String? {
        guard let now = status.now?.camelot, let next = status.next?.camelot else { return nil }
        return switch MixesWell.keyRelation(now, next) {
        case .same: "SAME KEY"
        case .plusOne: "KEY +1"
        case .minusOne: "KEY \u{2212}1"
        case .relative: "RELATIVE KEY"
        case nil: "\(now) → \(next)"
        }
    }

    private static func text(_ reason: CrossfadeReason) -> String {
        func track(_ side: CrossfadeReason.Side) -> String {
            side == .playing ? "THIS TRACK" : "NEXT TRACK"
        }
        return switch reason {
        case let .notInLibrary(side): "\(track(side)) IS NOT IN THE LIBRARY"
        case let .missing(side): "\(track(side)) IS MARKED MISSING"
        case let .djSet(side): "\(track(side)) IS A DJ SET"
        case let .noGrid(side): "\(track(side)) HAS NO BEAT GRID"
        case let .changesTempo(side): "\(track(side)) CHANGES TEMPO"
        case let .tooShort(side): "\(track(side)) IS TOO SHORT"
        case let .tempoTooFar(percent): "TEMPO TOO FAR: \(self.percent(percent))"
        case let .tooLate(bars): "TOO LATE FOR \(bars) BARS"
        }
    }
}
