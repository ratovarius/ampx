import CoreGraphics
import Foundation

/// Where everything in the Automix window's waveforms goes (its spec § Display). Time runs left to right in seconds of
/// playback from the mix's start, with now at the playhead. Pure.
struct AutomixPicture {
    typealias Side = CrossfadeReason.Side

    /// Seconds shown right of the playhead during a mix.
    private static let closest = 9.0
    private static let withoutPlan = 70.0
    /// Beat lines appear below this many seconds ahead.
    private static let beatsBelow = 16.0

    let clock: MixClock
    let width: CGFloat
    let playheadX: CGFloat
    /// Seconds shown right of the playhead: enough to reach past the start of the next mix.
    let ahead: Double
    // Read for every column.
    private let now: Double
    private let curve: BlendCurve?

    /// `ahead` replaces the usual zoom while the view glides to it.
    init(clock: MixClock, width: CGFloat, playheadX: CGFloat, ahead: Double? = nil) {
        self.clock = clock
        self.width = width
        self.playheadX = playheadX
        self.ahead = ahead ?? Self.ahead(clock)
        self.now = clock.mixTime
        self.curve = clock.status.plan.map(BlendCurve.init)
    }

    static func ahead(_ clock: MixClock) -> Double {
        guard clock.status.plan != nil else { return self.withoutPlan }
        return clock.status.phase == .mixing ? self.closest : max(-clock.mixTime, 0) * 1.25 + self.closest
    }

    // MARK: - Time

    private var pointsPerSecond: Double {
        Double(self.width - self.playheadX) / self.ahead
    }

    func x(mixTime: Double) -> CGFloat {
        self.playheadX + CGFloat((mixTime - self.now) * self.pointsPerSecond)
    }

    func mixTime(x: CGFloat) -> Double {
        self.now + Double(x - self.playheadX) / self.pointsPerSecond
    }

    /// The track's own time at `mixTime`; nil where it doesn't play.
    func fileTime(_ side: Side, mixTime: Double) -> Double? {
        let isPlayed = switch side {
        case .playing: self.clock.status.plan == nil || mixTime <= self.clock.mixLength
        case .next: self.clock.status.plan != nil && mixTime >= 0
        }
        return isPlayed ? self.clock.fileTime(side, mixTime: mixTime) : nil
    }

    // MARK: - Sound

    /// A's file time, which the blend's envelopes follow.
    private func outgoingTime(_ mixTime: Double) -> Double {
        (self.clock.status.plan?.outgoingStart ?? 0) + mixTime * self.clock.status.outgoingRate
    }

    func gain(_ side: Side, mixTime: Double) -> Double {
        guard let curve = self.curve else { return side == .playing ? 1 : 0 }
        let gains = curve.gains(at: curve.progress(atOutgoingTime: self.outgoingTime(mixTime)))
        return Double(side == .playing ? gains.outgoing : gains.incoming)
    }

    func bassIsCut(_ side: Side, mixTime: Double) -> Bool {
        guard let curve = self.curve else { return false }
        let cut = curve.lowCut(atOutgoingTime: self.outgoingTime(mixTime))
        return side == .playing ? cut.outgoing : cut.incoming
    }

    // MARK: - Marks

    /// Where a track's drops and vocals are, as far as it plays and is in view.
    func marks(_ side: Side) -> (drops: [CGFloat], vocals: [ClosedRange<CGFloat>]) {
        let status = self.clock.status
        guard let marks = (side == .playing ? status.now : status.next)?.marks, side == .playing || status.plan != nil,
              let start = self.clock.fileTime(side, mixTime: 0), let second = self.clock.fileTime(side, mixTime: 1)
        else { return ([], []) }
        let left = side == .next ? max(self.x(mixTime: 0), 0) : 0
        let right = side == .playing && status.plan != nil ? min(self.x(mixTime: self.clock.mixLength), self.width) : self.width
        guard left < right else { return ([], []) }
        let x = { (time: Double) in self.x(mixTime: (time - start) / (second - start)) }
        return (
            marks.drops.map(x).filter { (left ... right).contains($0) },
            marks.vocals.compactMap {
                let (from, to) = (max(x($0.start), left), min(x($0.end), right))
                return from < to ? from ... to : nil
            }
        )
    }

    // MARK: - Beats

    /// Beat lines across the view: A's until the mix ends, then B's.
    var beatLines: [(x: CGFloat, isBar: Bool)] {
        guard self.ahead < Self.beatsBelow else { return [] }
        let (start, end) = (self.mixTime(x: 0), self.mixTime(x: self.width))
        guard self.clock.status.plan != nil else { return self.beatLines(.playing, from: start, to: end) }
        let change = min(max(self.clock.mixLength, start), end)
        return self.beatLines(.playing, from: start, to: change) + self.beatLines(.next, from: change, to: end)
    }

    private func beatLines(_ side: Side, from start: Double, to end: Double) -> [(x: CGFloat, isBar: Bool)] {
        guard start < end, let grid = (side == .playing ? self.clock.status.now : self.clock.status.next)?.grid,
              let first = self.clock.fileTime(side, mixTime: start), let last = self.clock.fileTime(side, mixTime: end), first < last
        else { return [] }
        let firstBeat = Int(grid.beat(at: first).rounded(.up))
        let lastBeat = Int(grid.beat(at: last).rounded(.up))
        return (firstBeat ... max(firstBeat, lastBeat)).compactMap { beat in
            let time = grid.time(ofBeat: beat)
            guard time >= first, time < last else { return nil }
            let mixTime = start + (time - first) / (last - first) * (end - start)
            return (self.x(mixTime: mixTime), (beat - grid.firstDownbeat) % 4 == 0)
        }
    }
}
