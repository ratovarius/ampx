import Foundation

/// What Automix knows about one track: its length, class, grid and rekordbox phrases.
struct AutomixTrack: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case library
        /// In the library, but its file or folder can't be reached.
        case missing
        case outside
    }

    let duration: Double
    let trackClass: TrackClass
    let grid: MixGrid?
    let phrases: RekordboxPhraseAnalysis?
    var source = Source.library

    /// A track outside the library, or without data: always a plain crossfade.
    static func unknown(duration: Double, source: Source = .outside) -> AutomixTrack {
        AutomixTrack(duration: duration, trackClass: .noGrid, grid: nil, phrases: nil, source: source)
    }
}

/// Why a mix is a plain crossfade (Automix window spec § Display).
enum CrossfadeReason: Error, Equatable, Sendable {
    enum Side: Equatable, Sendable {
        case playing, next
    }

    case notInLibrary(Side), missing(Side), djSet(Side), noGrid(Side), changesTempo(Side), tooShort(Side)
    /// The next track's tempo against the playing one's, in percent.
    case tempoTooFar(percent: Double)
    case tooLate(bars: Int)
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
    /// Set exactly for a plain crossfade.
    var reason: CrossfadeReason?
}

/// Chooses a transition's mix points (Automix sound spec § Blend, and the DJ mode spec's edge-case table). Pure.
enum MixPoints {
    static let crossfadeLength = 6.0
    static let phraseBars = 16
    /// A transition with less than this left is dropped: the Playlist advances normally.
    static let minimumLength = 1.0
    /// Seconds of playback before a mix that starts now, to load the next track in.
    static let nowLead = 2.0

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
        let planned: MixPlan?
        let reason: CrossfadeReason
        do {
            let plan = try self.beatmatched(a, b, outgoingRate: outgoingRate, settings: settings)
            planned = plan
            reason = .tooLate(bars: plan.blendBars)
        } catch {
            planned = self.crossfade(a, from: nil, reason: error)
            reason = error
        }
        guard let planned, outgoingPosition > planned.outgoingStart else { return planned }
        return self.crossfade(a, from: outgoingPosition, reason: reason)
    }

    /// A mix that starts as soon as it can: at A's first bar line at least `nowLead` away, else as a plain crossfade
    /// (Automix window spec § MIX NOW).
    static func planNow(
        outgoing a: AutomixTrack,
        incoming b: AutomixTrack,
        outgoingRate: Double,
        outgoingPosition: Double,
        settings: AutomixSettings
    ) -> MixPlan? {
        let earliest = outgoingPosition + self.nowLead * outgoingRate
        do {
            return try self.beatmatched(a, b, outgoingRate: outgoingRate, settings: settings, earliest: earliest)
        } catch {
            return self.crossfade(a, start: earliest, reason: error)
        }
    }

    // MARK: - Beatmatched

    /// The track's grid, or why it can't be beat-matched.
    private static func grid(_ track: AutomixTrack, _ side: CrossfadeReason.Side) throws(CrossfadeReason) -> MixGrid {
        switch track.source {
        case .outside: throw .notInLibrary(side)
        case .missing: throw .missing(side)
        case .library: break
        }
        switch track.trackClass {
        case .set: throw .djSet(side)
        case .changing: throw .changesTempo(side)
        case .noGrid: throw .noGrid(side)
        case .steady, .drifting: break
        }
        guard let grid = track.grid else { throw .noGrid(side) }
        return grid
    }

    private static func beatmatched(
        _ a: AutomixTrack, _ b: AutomixTrack, outgoingRate: Double, settings: AutomixSettings, earliest: Double? = nil
    ) throws(CrossfadeReason) -> MixPlan {
        let gridA = try self.grid(a, .playing)
        let gridB = try self.grid(b, .next)
        let endBar = Int(floor(gridA.bar(at: self.contentEnd(a)) + 1e-9))
        var outBar: Int
        var blend = settings.blendBars
        if let earliest {
            outBar = Int(ceil(gridA.bar(at: earliest) - 1e-9))
            // The chosen blend, or the longest shorter one that still fits.
            guard let fitting = AutomixSettings.blendChoices.last(where: { $0 <= blend && outBar + $0 <= endBar }) else {
                throw .tooLate(bars: AutomixSettings.blendChoices[0])
            }
            blend = fitting
        } else {
            guard let bar = self.mixOutBar(endBar: endBar, blend: blend) else { throw .tooShort(.playing) }
            outBar = bar
        }

        // B shorter than the blend: a third of B's playing time, in A's bars.
        let aBarSeconds = 240 / (gridA.localBPM(at: gridA.time(ofBar: outBar)) * outgoingRate)
        let incomingRemaining = b.duration - max(0, gridB.time(ofBar: 0))
        if Double(blend) * aBarSeconds > incomingRemaining {
            blend = self.roundedDown(Int(incomingRemaining / aBarSeconds) / 3)
            guard blend >= 4 else { throw .tooShort(.next) }
            if earliest == nil {
                outBar = self.mixOutBar(endBar: endBar, blend: blend) ?? outBar
            }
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
        let outgoingBPM = gridA.localBPM(at: outgoingStart) * outgoingRate
        let incomingBPM = gridB.localBPM(at: incomingStart)
        guard let rate = TempoPlan.matchRate(outgoingEffectiveBPM: outgoingBPM, incomingLocalBPM: incomingBPM) else {
            let normalised = incomingBPM * TempoPlan.octaveFactor(incoming: incomingBPM, outgoing: outgoingBPM)
            throw .tempoTooFar(percent: (normalised / outgoingBPM - 1) * 100)
        }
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
    private static func crossfade(_ a: AutomixTrack, from position: Double?, reason: CrossfadeReason) -> MixPlan? {
        let start = max(self.contentEnd(a) - self.crossfadeLength, position ?? 0, 0)
        return self.crossfade(a, start: start, reason: reason)
    }

    /// A plain crossfade from `start`: 6 s, or what is left before A's content end. Nil under 1 s.
    private static func crossfade(_ a: AutomixTrack, start: Double, reason: CrossfadeReason) -> MixPlan? {
        let length = min(self.crossfadeLength, self.contentEnd(a) - start)
        guard length >= self.minimumLength else { return nil }
        return MixPlan(
            kind: .crossfade,
            outgoingStart: start,
            incomingStart: 0,
            length: length,
            blendBars: 0,
            switchTime: start + length / 2,
            reason: reason
        )
    }
}
