import Foundation

struct LightsMessage: Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        case clock, start, stop
        case noteOn(UInt8), noteOff(UInt8)
    }

    let kind: Kind
    /// Host time in seconds.
    let host: Double
}

/// The player's state at one host time.
struct LightsMoment: Equatable, Sendable {
    enum Transport: Equatable, Sendable {
        case stopped, paused, playing
    }

    let transport: Transport
    /// Nil while a new track is looked up or the player's clock is not known yet.
    let clock: MixClock?
    let host: Double
    /// The place is a guess, so the look must not change and nothing may strobe. The beat goes on.
    var holds = false
    /// From then on nobody knows whether it still plays.
    var goodUntil = Double.infinity

    /// The host time at which the live track reaches `fileTime`.
    fileprivate func host(at fileTime: Double, _ clock: MixClock) -> Double {
        self.host + (fileTime - clock.fileTime) / max(clock.rate, 0.000_1)
    }
}

/// Turns what the player does into timed MIDI messages (Lights spec § The MIDI contract). Pure: call `advance` every
/// few milliseconds and send what it returns.
struct LightsTimeline: Sendable {
    /// How far ahead messages go out. What was sent can't be taken back.
    static let lookahead = 0.02
    /// A clock further off than this is a seek, another track or a sleep; less is absorbed.
    static let jump = 0.1
    /// Notes stay held this long after a stop, so that a track change without a mix doesn't go dark.
    static let stopGrace = 0.5
    private static let shortNote = 0.05
    fileprivate static let ticksPerBeat = 24
    fileprivate static let ticksPerBar = 96
    /// Start goes out this long before its clock, so that the two can't swap places.
    private static let startLead = 0.001

    /// The beat clock while it runs. Ticks count 1/24 beats from the live grid's first beat.
    private struct Run: Equatable {
        /// The status whose live track the ticks belong to.
        var status: AutomixStatus
        /// The mix that is running or just ended, until its next track takes over. Next ends a mix before that.
        var mix: AutomixStatus?
        var nextTick: Int
        /// The host time the last tick was due.
        var lastDue: Double
        /// Lightkey takes the bar only from Start. Nil before the first one.
        var clocksSinceStart: Int?
        /// The planned switch, while the player is already on the next track: the last scene stays until then.
        var switchTick: Int?

        /// The run on `new`'s live track: the same one, or the one that took over its beat in a mix. Else nil.
        func following(_ new: AutomixStatus) -> Run? {
            guard let live = new.live else { return nil }
            var run = self
            run.status = new
            if new.phase == .mixing, !new.hasSwitched {
                run.mix = new
            }
            let old = self.status
            // The end of a mix puts the live track on top.
            if live.trackID == old.live?.trackID, old.hasSwitched || !new.hasSwitched {
                return run
            }
            // By beats, not by time, because the first reading of the new track can be a tick off.
            guard !old.hasSwitched, let mix = self.mix, live.trackID == mix.next?.trackID,
                  let beat = mix.nextBeat(at: Double(self.nextTick - 1) / Double(LightsTimeline.ticksPerBeat))
            else { return nil }
            run.mix = nil
            run.nextTick = Int(floor(beat * Double(LightsTimeline.ticksPerBeat) + 1e-6)) + 1
            // The player switches when it renders the bar line, a moment before it is due. Further off, it was Next.
            if let plan = mix.plan, let grid = mix.now?.grid, let beat = mix.nextBeat(at: grid.beat(at: plan.switchTime)) {
                let tick = Int(ceil(beat * Double(LightsTimeline.ticksPerBeat) - 1e-6))
                run.switchTick = (0 ... LightsTimeline.ticksPerBeat).contains(tick - run.nextTick) ? tick : nil
            }
            return run
        }
    }

    private enum BassSwap {
        case none, ahead, sent
    }

    private var run: Run?
    /// What the held notes show.
    private var scene: LightsScene?
    private var holdsMix = false
    /// Of the running mix.
    private var bassSwap = BassSwap.none
    /// The short notes that are on, and when they end.
    private var ending: [(note: UInt8, host: Double)] = []
    /// Held in a pause: Stop only halts what Lightkey moves, not what the heads turn by themselves.
    private var pauseNotes: [UInt8] = []
    private var stoppedAt: Double?
    private var lastSent = -Double.infinity
    private var transport = LightsMoment.Transport.stopped
    private var holds = false

    /// Nothing more to send until another moment comes: stopped and released, or paused.
    var isIdle: Bool {
        self.transport != .playing && self.run == nil && self.ending.isEmpty && (self.transport == .paused || self.isDark)
    }

    /// Everything due up to `host + lookahead` and not sent yet, in time order.
    mutating func advance(to host: Double, _ moment: LightsMoment) -> [LightsMessage] {
        let isOld = moment.transport == .playing && host >= moment.goodUntil
        let moment = isOld ? LightsMoment(transport: .paused, clock: nil, host: host) : moment
        var messages: [LightsMessage] = []
        let limit = host + Self.lookahead
        self.transport = moment.transport
        self.holds = moment.holds
        self.play(moment, at: host, until: limit, &messages)
        self.holdStill(moment.transport == .paused, at: host, &messages)
        if moment.transport == .stopped {
            let stoppedAt = self.stoppedAt ?? host
            self.stoppedAt = stoppedAt
            if stoppedAt + Self.stopGrace <= limit {
                self.goDark(at: stoppedAt + Self.stopGrace, &messages)
            }
        } else {
            self.stoppedAt = nil
        }
        self.endShortNotes(until: limit, &messages)
        return messages
    }

    /// Stop if running, then every held note off, now.
    mutating func release(at host: Double) -> [LightsMessage] {
        var messages: [LightsMessage] = []
        self.transport = .stopped
        self.stop(at: host, &messages)
        self.holdStill(false, at: host, &messages)
        self.goDark(at: host, &messages)
        for note in self.ending {
            self.append(.noteOff(note.note), at: host, &messages)
        }
        self.ending = []
        return messages
    }

    // MARK: - Playing

    private mutating func play(
        _ moment: LightsMoment, at host: Double, until limit: Double, _ messages: inout [LightsMessage]
    ) {
        guard moment.transport == .playing, let clock = moment.clock, let live = clock.status.live else {
            self.stop(at: host, &messages)
            return
        }
        self.followMix(clock.status, at: host, &messages)
        guard let grid = live.grid else {
            self.stop(at: host, &messages)
            self.show(LightsScene(deck: live, beat: 0), at: host, &messages)
            return
        }
        if let run = self.run?.following(clock.status) {
            if self.run?.mix != nil, run.mix == nil, run.switchTick == nil {
                self.swapBass(at: host, &messages)
            }
            self.run = run
            let due = moment.host(at: grid.time(ofTick: run.nextTick), clock)
            let next = run.lastDue + (grid.time(ofTick: run.nextTick) - grid.time(ofTick: run.nextTick - 1)) / clock.rate
            if due < host - Self.jump || due > next + Self.jump {
                self.stop(at: host, &messages)
            }
        } else {
            self.stop(at: host, &messages)
        }

        if self.run == nil {
            let fileTime = clock.fileTime + (host - moment.host) * clock.rate
            // Lightkey's accents only fall on the beat when their note does, so they wait for the clock.
            var scene = LightsScene(deck: live, beat: grid.beat(at: fileTime))
            scene.accent = nil
            self.show(scene, at: host, &messages)
            let earliest = max(host, self.lastSent) + Self.startLead
            let tick = grid.barLine(atOrAfter: clock.fileTime + (earliest - moment.host) * clock.rate)
            guard moment.host(at: grid.time(ofTick: tick), clock) <= limit else { return }
            self.run = Run(status: clock.status, nextTick: tick, lastDue: host)
        }
        while var run = self.run {
            let due = moment.host(at: grid.time(ofTick: run.nextTick), clock)
            guard due <= limit else { break }
            let isBarLine = grid.isBarLine(run.nextTick)
            let isNew = run.clocksSinceStart == nil
            let starts = isBarLine && run.clocksSinceStart.map { !$0.isMultiple(of: Self.ticksPerBar) } ?? true
            if starts {
                self.send(.start, at: due - Self.startLead, &messages)
                run.clocksSinceStart = 0
            }
            self.send(.clock, at: due, &messages)
            if let tick = run.switchTick, run.nextTick >= tick {
                run.switchTick = nil
                self.swapBass(at: due, &messages)
            }
            let changed = run.switchTick == nil && self.showSection(at: run.nextTick, clock.status, live, grid, due, &messages)
            if isNew, !changed {
                self.restartDrop(at: due, &messages)
            }
            if starts || changed && isBarLine {
                self.sendShort(LightsNote.downbeat, at: due, &messages)
            }
            run.clocksSinceStart = (run.clocksSinceStart ?? 0) + 1
            run.nextTick += 1
            run.lastDue = due
            self.run = run
        }
    }

    /// The scene at a tick, and the bass swap when it falls there. From the switch on, also before the player reports
    /// it, the scene is the next track's. True when the look changed.
    private mutating func showSection(
        at tick: Int, _ status: AutomixStatus, _ live: AutomixStatus.Deck, _ grid: MixGrid, _ host: Double,
        _ messages: inout [LightsMessage]
    ) -> Bool {
        let beat = Double(tick) / Double(Self.ticksPerBeat)
        guard !status.hasSwitched, status.phase == .mixing, let plan = status.plan, let next = status.next,
              grid.time(ofTick: tick) >= plan.switchTime - 1e-6, let nextBeat = status.nextBeat(at: beat)
        else { return self.show(LightsScene(deck: live, beat: beat), at: host, &messages) }
        self.swapBass(at: host, &messages)
        return self.show(LightsScene(deck: next, beat: nextBeat), at: host, &messages)
    }

    private mutating func followMix(_ status: AutomixStatus, at host: Double, _ messages: inout [LightsMessage]) {
        let isMixing = status.phase == .mixing
        if isMixing != self.holdsMix {
            self.holdsMix = isMixing
            self.send(isMixing ? .noteOn(LightsNote.mix) : .noteOff(LightsNote.mix), at: host, &messages)
        }
        // Until the run is on the next track and past the planned switch, it is the run that swaps.
        let isAhead = self.run.map { $0.mix != nil || $0.switchTick != nil } ?? false
        if status.hasSwitched {
            if !isAhead {
                self.swapBass(at: host, &messages)
            }
        } else if !isMixing, !isAhead {
            self.bassSwap = .none
        } else if isMixing, self.bassSwap == .none, case .beatmatched(_, .bassSwap) = status.plan?.kind {
            self.bassSwap = .ahead
        }
    }

    private mutating func swapBass(at host: Double, _ messages: inout [LightsMessage]) {
        guard self.bassSwap == .ahead else { return }
        self.bassSwap = .sent
        self.sendShort(LightsNote.bassSwap, at: host, &messages)
    }

    // MARK: - Messages

    /// The new notes go on before the old ones go off. A hold keeps the look. True when the look changed.
    @discardableResult
    private mutating func show(_ scene: LightsScene, at host: Double, _ messages: inout [LightsMessage]) -> Bool {
        var scene = scene
        if self.holds {
            scene = self.scene ?? scene
            scene.accent = nil
        }
        guard scene != self.scene else { return false }
        let old = self.scene
        for note in scene.notes where old?.notes.contains(note) != true {
            self.send(.noteOn(note), at: host, &messages)
        }
        for note in old?.notes ?? [] where !scene.notes.contains(note) {
            self.send(.noteOff(note), at: host, &messages)
        }
        self.scene = scene
        return scene.look != old?.look
    }

    /// Lightkey's steps go on from where they stood before Start, and a drop's swings only land on the beat from step 1.
    /// The other looks don't depend on it, and fade in, which would show.
    private mutating func restartDrop(at host: Double, _ messages: inout [LightsMessage]) {
        guard let look = self.scene?.look, look == .drop || look == .dropB else { return }
        self.send(.noteOff(look.rawValue), at: host, &messages)
        self.send(.noteOn(look.rawValue), at: host, &messages)
    }

    private var isDark: Bool {
        self.scene == nil && !self.holdsMix
    }

    private mutating func goDark(at host: Double, _ messages: inout [LightsMessage]) {
        for note in self.scene?.notes ?? [] {
            self.send(.noteOff(note), at: host, &messages)
        }
        if self.holdsMix {
            self.send(.noteOff(LightsNote.mix), at: host, &messages)
        }
        self.scene = nil
        self.holdsMix = false
        self.bassSwap = .none
    }

    /// The accents strobe, and Lightkey's steps stand still without the clock: they can't stay on.
    private mutating func stop(at host: Double, _ messages: inout [LightsMessage]) {
        guard self.run != nil else { return }
        self.run = nil
        if var scene = self.scene {
            scene.accent = nil
            self.show(scene, at: host, &messages)
        }
        self.send(.stop, at: host, &messages)
    }

    private mutating func holdStill(_ isPaused: Bool, at host: Double, _ messages: inout [LightsMessage]) {
        let old = self.pauseNotes
        self.pauseNotes = switch isPaused ? self.scene?.look : nil {
        case nil: []
        case .dropB: [LightsNote.paused, LightsNote.pausedDropB]
        default: [LightsNote.paused]
        }
        for note in self.pauseNotes where !old.contains(note) {
            self.send(.noteOn(note), at: host, &messages)
        }
        for note in old where !self.pauseNotes.contains(note) {
            self.send(.noteOff(note), at: host, &messages)
        }
    }

    private mutating func sendShort(_ note: UInt8, at host: Double, _ messages: inout [LightsMessage]) {
        self.send(.noteOn(note), at: host, &messages)
        self.ending.append((note, self.lastSent + Self.shortNote))
    }

    private mutating func endShortNotes(until host: Double, _ messages: inout [LightsMessage]) {
        while let note = self.ending.first, note.host <= host {
            self.ending.removeFirst()
            self.append(.noteOff(note.note), at: note.host, &messages)
        }
    }

    private mutating func send(_ kind: LightsMessage.Kind, at host: Double, _ messages: inout [LightsMessage]) {
        self.endShortNotes(until: host, &messages)
        self.append(kind, at: host, &messages)
    }

    /// Never before what was already sent.
    private mutating func append(_ kind: LightsMessage.Kind, at host: Double, _ messages: inout [LightsMessage]) {
        self.lastSent = max(self.lastSent, host)
        messages.append(LightsMessage(kind: kind, host: self.lastSent))
    }
}

private extension AutomixStatus {
    /// The next track's beat while the playing one is at `beat` of its own, in a beat-matched mix.
    func nextBeat(at beat: Double) -> Double? {
        guard let plan = self.plan, case .beatmatched = plan.kind, let from = self.now?.grid, let to = self.next?.grid
        else { return nil }
        let octave = TempoPlan.octaveFactor(
            incoming: to.localBPM(at: plan.incomingStart), outgoing: from.localBPM(at: from.time(ofBeat: beat)) * self.outgoingRate
        )
        return to.beat(at: plan.incomingStart) + (beat - from.beat(at: plan.outgoingStart)) / octave
    }
}

private extension MixGrid {
    func time(ofTick tick: Int) -> Double {
        self.time(ofBeat: Double(tick) / Double(LightsTimeline.ticksPerBeat))
    }

    func isBarLine(_ tick: Int) -> Bool {
        (tick - self.firstDownbeat * LightsTimeline.ticksPerBeat).isMultiple(of: LightsTimeline.ticksPerBar)
    }

    /// The tick of the first bar line at or after `time`.
    func barLine(atOrAfter time: Double) -> Int {
        self.firstDownbeat * LightsTimeline.ticksPerBeat + Int(ceil(self.bar(at: time) - 1e-9)) * LightsTimeline.ticksPerBar
    }
}
