import Foundation

/// What Automix knows about one track: its length, class, grid and rekordbox phrases.
struct AutomixTrack: Equatable, Sendable {
    let duration: Double
    let trackClass: TrackClass
    let grid: MixGrid?
    let phrases: RekordboxPhraseAnalysis?

    /// A track outside the library, or without data: always a plain crossfade.
    static func unknown(duration: Double) -> AutomixTrack {
        AutomixTrack(duration: duration, trackClass: .noGrid, grid: nil, phrases: nil)
    }
}

/// One transition from the live track A to the next track B. Times are file seconds of the track they belong to.
struct MixPlan: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case beatmatched(rate: Double, transition: TransitionStyle)
        /// Equal-power, no tempo change.
        case crossfade
    }

    let kind: Kind
    /// Where A starts mixing out.
    let outgoingStart: Double
    /// Where B starts playing.
    let incomingStart: Double
    /// Blend length in A's file seconds.
    let length: Double
    /// 0 for a crossfade.
    let blendBars: Int
    /// When the bass changes over and the player and Playlist switch to B.
    let switchTime: Double
}

/// Chooses a transition's mix points (Automix sound spec § Blend, and the DJ mode spec's edge-case table). Pure.
enum MixPoints {
    static let crossfadeLength = 6.0
    static let phraseBars = 16
    /// A transition with less than this left is dropped: the Playlist advances normally.
    static let minimumLength = 1.0

    /// A's content end: rekordbox's phrase end beat, else the end of the grid's last full bar, else the file's end.
    static func contentEnd(_ a: AutomixTrack) -> Double {
        guard let grid = a.grid else { return a.duration }
        if let phrases = a.phrases {
            return min(grid.phraseBeatTime(phrases.endBeat), a.duration)
        }
        return min(grid.time(ofBar: grid.lastFullBar + 1), a.duration)
    }

    static func plan(
        outgoing a: AutomixTrack,
        incoming b: AutomixTrack,
        outgoingRate: Double,
        outgoingPosition: Double,
        settings: AutomixSettings
    ) -> MixPlan? {
        let planned = self.beatmatched(a, b, outgoingRate: outgoingRate, settings: settings) ?? self.crossfade(a, from: nil)
        guard let planned, outgoingPosition > planned.outgoingStart else { return planned }
        return self.crossfade(a, from: outgoingPosition)
    }

    // MARK: - Beatmatched

    private static func beatmatched(_ a: AutomixTrack, _ b: AutomixTrack, outgoingRate: Double, settings: AutomixSettings) -> MixPlan? {
        let mixable: Set<TrackClass> = [.steady, .drifting]
        guard mixable.contains(a.trackClass), mixable.contains(b.trackClass), let gridA = a.grid, let gridB = b.grid else { return nil }
        let endBar = Int(floor(gridA.bar(at: self.contentEnd(a)) + 1e-9))
        guard var outBar = self.mixOutBar(endBar: endBar, blend: settings.blendBars) else { return nil }
        var blend = settings.blendBars

        // B shorter than the blend: a third of B's playing time, in A's bars.
        let aBarSeconds = 240 / (gridA.localBPM(at: gridA.time(ofBar: outBar)) * outgoingRate)
        let incomingRemaining = b.duration - max(0, gridB.time(ofBar: 0))
        if Double(blend) * aBarSeconds > incomingRemaining {
            blend = self.roundedDown(Int(incomingRemaining / aBarSeconds) / 3)
            guard blend >= 4, let shortened = self.mixOutBar(endBar: endBar, blend: blend) else { return nil }
            outBar = shortened
        }

        // B's intro is counted in B's bars, which are not A's in a half- or double-tempo mix.
        let octave = TempoPlan.octaveFactor(
            incoming: gridB.localBPM(at: gridB.time(ofBar: 0)),
            outgoing: gridA.localBPM(at: gridA.time(ofBar: outBar)) * outgoingRate
        )
        var switchBar = blend / 2
        if settings.transition == .bassSwap, octave == 1, let intro = self.introBars(b, grid: gridB), intro >= 4, intro <= blend - 4 {
            switchBar = intro
        }

        let outgoingStart = gridA.time(ofBar: outBar)
        let incomingStart = gridB.time(ofBar: 0)
        guard let rate = TempoPlan.matchRate(
            outgoingEffectiveBPM: gridA.localBPM(at: outgoingStart) * outgoingRate,
            incomingLocalBPM: gridB.localBPM(at: incomingStart)
        ) else { return nil }
        return MixPlan(
            kind: .beatmatched(rate: rate, transition: settings.transition),
            outgoingStart: outgoingStart,
            incomingStart: incomingStart,
            length: gridA.time(ofBar: outBar + blend) - outgoingStart,
            blendBars: blend,
            switchTime: gridA.time(ofBar: outBar + switchBar)
        )
    }

    /// The last 16-bar boundary from which the whole blend fits before A's content end.
    private static func mixOutBar(endBar: Int, blend: Int) -> Int? {
        endBar >= blend ? (endBar - blend) / self.phraseBars * self.phraseBars : nil
    }

    /// Whole bars from B's first downbeat to the end of its leading intro phrases; nil without one.
    private static func introBars(_ b: AutomixTrack, grid: MixGrid) -> Int? {
        guard let analysis = b.phrases else { return nil }
        let phrases = analysis.phrases.sorted { $0.beat < $1.beat }
        guard phrases.first?.kind == .intro else { return nil }
        let end = phrases.first { $0.kind != .intro }?.beat ?? analysis.endBeat
        return Int(floor(grid.bar(at: grid.phraseBeatTime(end)) + 1e-9))
    }

    private static func roundedDown(_ bars: Int) -> Int {
        max(0, bars) / 4 * 4
    }

    // MARK: - Crossfade

    /// A plain crossfade ending at A's content end: 6 s, or from `position` when that is later. Nil under 1 s.
    private static func crossfade(_ a: AutomixTrack, from position: Double?) -> MixPlan? {
        let end = self.contentEnd(a)
        let start = max(end - self.crossfadeLength, position ?? 0, 0)
        let length = end - start
        guard length >= self.minimumLength else { return nil }
        return MixPlan(
            kind: .crossfade,
            outgoingStart: start,
            incomingStart: 0,
            length: length,
            blendBars: 0,
            switchTime: start + length / 2
        )
    }
}
