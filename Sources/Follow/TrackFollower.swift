import Accelerate
import Foundation

/// Finds out from the last seconds of sound which track plays, where it is and how fast it goes (follow rekordbox spec
/// § Behaviour). Pure: call `update` a few times a second.
struct TrackFollower: Sendable {
    struct Place: Equatable, Sendable {
        let trackID: UUID
        /// The track's time at the update's host time.
        var time: Double
        var rate: Double
        /// 1 is the same sound.
        var score: Double

        fileprivate func after(_ seconds: Double) -> Place {
            var place = self
            place.time += seconds * self.rate
            return place
        }
    }

    enum State: Equatable, Sendable {
        /// Silence, and where the track was.
        case paused(Place?)
        /// The place of the pause it resumes from. Nil after 20 s, or when nothing was followed.
        case searching(from: Place?)
        case following(Place)
        /// Goes on at the last speed.
        case holding(Place)
    }

    /// Seconds of sound to compare.
    static let window = 8.0
    static let holdLimit = 20.0
    private static let shortestWindow = 1.5
    /// A quarter of a second under this is silence.
    private static let silence: Float = 0.0001
    private static let rates = Array(stride(from: 0.92, to: 1.0801, by: 0.005))
    /// The first and last frames of a window are partly padding.
    private static let firstFrames = 2, lastFrames = 5

    private struct Follow {
        let track: SoundTrack
        var place: Place?
        var misses = 0
        /// What the last search found, good enough or not.
        var guess: (time: Double, host: Double)?
    }

    /// The sound of one update.
    private struct Heard {
        let power, shape: SoundFeatures
        /// Seconds of it.
        let window: Double
        let host: Double

        /// From the last frame to `host`.
        static let delay = Double(TrackFollower.lastFrames) / SoundFeatures.framesPerSecond
    }

    private var follows: [Follow] = []
    /// The track the state is about, and its last place.
    private var live: Place?
    private var heldSince: Double?
    private var paused: (place: Place, host: Double)?
    /// The host time of the first sound after silence.
    private var soundStart: Double?
    private var lastHost = 0.0
    private var turn = 0

    /// Keeps the places of tracks that stay.
    mutating func setTracks(_ tracks: [SoundTrack]) {
        self.follows = tracks.map { track in self.follows.first { $0.track.id == track.id } ?? Follow(track: track) }
    }

    /// `sound`: up to the last 8 s, ending at host time `host`.
    mutating func update(sound: [Float], host: Double) -> State {
        let elapsed = host - self.lastHost
        self.lastHost = host
        let recent = sound.suffix(Int(0.25 * SoundFeatures.sampleRate))
        guard let first = recent.firstIndex(where: { abs($0) >= Self.silence }) else {
            return self.pause(host, after: elapsed)
        }
        let soundStart = self.soundStart ?? host - Double(recent.endIndex - first) / SoundFeatures.sampleRate
        self.soundStart = soundStart
        for index in self.follows.indices {
            self.follows[index].place = self.follows[index].place?.after(elapsed)
        }
        self.live = self.live?.after(elapsed)
        if let heard = Self.hear(sound, seconds: min(Self.window, host - soundStart), host: host) {
            self.refinePlaces(heard)
            self.search(heard)
            self.dropWeakPlaces()
            self.turn += 1
        }
        return self.state(host, since: soundStart)
    }

    private mutating func pause(_ host: Double, after elapsed: Double) -> State {
        if let live = self.live {
            self.paused = (live, host)
        } else if let paused = self.paused, let soundStart = self.soundStart {
            // It played on from the last pause, too shortly to be found.
            self.paused = (paused.place.after(max(0, host - elapsed - soundStart)), host)
        }
        self.live = nil
        self.heldSince = nil
        self.soundStart = nil
        for index in self.follows.indices {
            self.follows[index] = Follow(track: self.follows[index].track)
        }
        return .paused(self.paused?.place)
    }

    private static func hear(_ sound: [Float], seconds: Double, host: Double) -> Heard? {
        let frames = min(Int(seconds * SoundFeatures.framesPerSecond), sound.count / 120)
        let window = Double(frames) / SoundFeatures.framesPerSecond
        guard window >= self.shortestWindow else { return nil }
        let power = SoundFeatures.power(sound.suffix(frames * 120))
        let whole = power.suffix(frames: power.frames - self.firstFrames).dropLast(frames: self.lastFrames)
        return Heard(power: whole, shape: whole.shape(), window: window, host: host)
    }

    // MARK: - Tracks

    /// Small steps round where each track should be by now.
    private mutating func refinePlaces(_ heard: Heard) {
        for index in self.follows.indices {
            guard var place = self.follows[index].place else { continue }
            let match = self.follows[index].track.refine(heard.shape, near: place.time - Heard.delay * place.rate, rate: place.rate)
            place.score = match.score
            if match.score > 0.3 {
                place.rate = match.rate
                place.time = match.time + Heard.delay * match.rate
                self.follows[index].misses = 0
            } else {
                self.follows[index].misses += 1
            }
            self.follows[index].place = self.follows[index].misses > 12 ? nil : place
        }
    }

    /// Looks through whole tracks: for the ones without a place, and now and then for the others, whose place can be
    /// off by bars.
    private mutating func search(_ heard: Heard) {
        for index in self.follows.indices {
            let follow = self.follows[index]
            if let place = follow.place, !self.turn.isMultiple(of: place.score > 0.85 ? 8 : 3) {
                continue
            }
            let others = self.follows.enumerated().filter { $0.offset != index && $0.element.place != nil }.map(\.element)
            let isHelped = others.contains { ($0.place?.score ?? 0) > 0.45 }
            guard let found = self.bestMatch(follow, heard, without: isHelped ? others : []) else { continue }
            let time = found.time + Heard.delay * found.rate
            let isExpected = follow.guess.map { abs(time - $0.time - (heard.host - $0.host) * found.rate) < 0.1 } ?? false
            self.follows[index].guess = (time, heard.host)

            let isClear = found.score > 0.8 && found.margin > 0.04
            let isRepeated = found.score > 0.65 && heard.window > 3 || found.score > 0.5 && heard.window > 6
                || found.score > 0.3 && isHelped
            guard isClear || isExpected && isRepeated else { continue }
            if let place = follow.place, abs(time - place.time) <= 0.08 || found.score <= place.score + 0.05 {
                continue
            }
            self.follows[index].place = Place(trackID: follow.track.id, time: time, rate: found.rate, score: found.score)
            self.follows[index].misses = 0
        }
    }

    private func bestMatch(_ follow: Follow, _ heard: Heard, without others: [Follow]) -> SoundTrack.Match? {
        var sounds = [heard.power]
        if !others.isEmpty {
            sounds.append(Self.remove(others, from: heard.power))
        }
        let rates = follow.place.map { [$0.rate] } ?? Self.rates
        var best: SoundTrack.Match?
        for sound in sounds {
            // The last 3 s alone, in case the track jumped or came in during the window.
            for shape in [sound.shape()] + (sound.frames > 400 ? [sound.suffix(frames: 300).shape()] : []) {
                if let match = follow.track.search(shape, rates: rates), match.score > best?.score ?? 0 {
                    best = match
                }
            }
        }
        if follow.place == nil, let near = self.matchNearPause(follow.track, heard), near.score > (best?.score ?? 0) - 0.04 {
            return near
        }
        return best
    }

    /// Of several equal parts, the one that goes on from the silence: where it stopped after a pause, or where the
    /// track is by now when the silence is part of it.
    private func matchNearPause(_ track: SoundTrack, _ heard: Heard) -> SoundTrack.Match? {
        guard let paused = self.paused, paused.place.trackID == track.id, let soundStart = self.soundStart else { return nil }
        let place = paused.place, played = heard.host - soundStart - Heard.delay, silent = soundStart - paused.host
        let resumed = place.time + played * place.rate
        let matches = (silent < 10 ? [0, silent] : [0]).map {
            track.refine(heard.shape, near: resumed + $0 * place.rate, rate: place.rate, reach: 50)
        }
        guard let best = matches.max(by: { $0.score < $1.score }), best.score > 0.8 else { return nil }
        return SoundTrack.Match(score: best.score, time: best.time, rate: best.rate, margin: 1)
    }

    /// The sound without those tracks, band by band.
    private static func remove(_ follows: [Follow], from power: SoundFeatures) -> SoundFeatures {
        follows.reduce(power) { left, follow in
            guard let place = follow.place else { return left }
            let first = (place.time - Heard.delay * place.rate) * SoundFeatures.framesPerSecond - Double(power.frames - 1) * place.rate
            let part = follow.track.power.values(
                at: vDSP.ramp(withInitialValue: Float(first), increment: Float(place.rate), count: power.frames)
            )
            return left.changed { band, values in
                let sound = power.bands[band], track = part.bands[band]
                // Where the rest is quiet, the ratio is how loud this track is in the band.
                let ratios = vDSP.divide(sound, vDSP.add(0.001 * vDSP.mean(track) + 1e-12, track))
                let rest = vDSP.subtract(values, vDSP.multiply(SoundFeatures.quantile(0.25, ratios), track))
                return vDSP.maximum(rest, vDSP.multiply(0.03, sound))
            }
        }
    }

    /// Two guesses that can't both be right: the clear one wins.
    private mutating func dropWeakPlaces() {
        guard self.follows.contains(where: { ($0.place?.score ?? 0) > 0.93 }) else { return }
        for index in self.follows.indices where self.follows[index].place.map({ $0.score < 0.3 }) ?? false {
            self.follows[index].place = nil
        }
    }

    // MARK: - State

    private mutating func state(_ host: Double, since soundStart: Double) -> State {
        let places = self.follows.compactMap(\.place)
        let same = places.first { $0.trackID == self.live?.trackID && $0.score >= 0.5 }
        if let place = same ?? places.filter({ $0.score > 0.6 }).max(by: { $0.score < $1.score }) {
            self.live = place
            self.heldSince = nil
            self.paused = nil
            return .following(place)
        }
        if let live = self.live {
            let heldSince = self.heldSince ?? host
            self.heldSince = heldSince
            if host - heldSince < Self.holdLimit {
                return .holding(live)
            }
            self.live = nil
            self.heldSince = nil
        }
        if host - soundStart > Self.holdLimit {
            self.paused = nil
        }
        return .searching(from: self.paused?.place)
    }
}
