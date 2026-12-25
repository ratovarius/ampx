import Foundation

struct LightsMessage: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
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
    fileprivate static let ticksPerBeat = 24
    fileprivate static let ticksPerBar = 96
    /// Start goes out this long before its clock, so that the two can't swap places.
    private static let startLead = 0.001

    /// The beat clock while it runs. Ticks count 1/24 beats from the live grid's first beat.
    private struct Run: Equatable {
        /// The status whose live track the ticks belong to.
        var status: AutomixStatus
        var nextTick: Int
        /// The host time the last tick was due.
        var lastDue: Double
        /// Lightkey takes the bar only from Start.
        var clocksSinceStart = 0

        /// The run on `new`'s live track: the same one, or the one that took over its beat in a mix. Else nil.
        func following(_ new: AutomixStatus) -> Run? {
            guard let live = new.live else { return nil }
            var run = self
            run.status = new
            let old = self.status
            // The end of a mix puts the live track on top.
            if live.trackID == old.live?.trackID, old.hasSwitched || !new.hasSwitched {
                return run
            }
            guard !old.hasSwitched, old.phase == .mixing || new.phase == .mixing, live.trackID == old.next?.trackID,
                  let plan = old.plan, case .beatmatched = plan.kind, let from = old.now?.grid, let to = live.grid
            else { return nil }
            // By beats, not by time, because the first reading of the new track can be a tick off.
            let lastBeat = Double(self.nextTick - 1) / Double(LightsTimeline.ticksPerBeat)
            let octave = TempoPlan.octaveFactor(
                incoming: to.localBPM(at: plan.incomingStart),
                outgoing: from.localBPM(at: from.time(ofBeat: lastBeat)) * old.outgoingRate
            )
            let beat = to.beat(at: plan.incomingStart) + (lastBeat - from.beat(at: plan.outgoingStart)) / octave
            run.nextTick = Int(floor(beat * Double(LightsTimeline.ticksPerBeat) + 1e-6)) + 1
            return run
        }
    }

    private var run: Run?
    private var lastSent = -Double.infinity
    private var transport = LightsMoment.Transport.stopped

    /// Nothing more to send until another moment comes: stopped and released, or paused.
    var isIdle: Bool {
        self.transport != .playing && self.run == nil
    }

    /// Everything due up to `host + lookahead` and not sent yet, in time order.
    mutating func advance(to host: Double, _ moment: LightsMoment) -> [LightsMessage] {
        var messages: [LightsMessage] = []
        self.transport = moment.transport
        guard moment.transport == .playing, let clock = moment.clock, let grid = clock.status.live?.grid else {
            self.stop(at: host, &messages)
            return messages
        }
        if let run = self.run?.following(clock.status) {
            self.run = run
            let due = moment.host(at: grid.time(ofTick: run.nextTick), clock)
            let next = run.lastDue + (grid.time(ofTick: run.nextTick) - grid.time(ofTick: run.nextTick - 1)) / clock.rate
            if due < host - Self.jump || due > next + Self.jump {
                self.stop(at: host, &messages)
            }
        } else {
            self.stop(at: host, &messages)
        }

        let limit = host + Self.lookahead
        if self.run == nil {
            let earliest = max(host, self.lastSent) + Self.startLead
            let tick = grid.barLine(atOrAfter: clock.fileTime + (earliest - moment.host) * clock.rate)
            guard moment.host(at: grid.time(ofTick: tick), clock) <= limit else { return messages }
            self.run = Run(status: clock.status, nextTick: tick, lastDue: host)
            self.send(.start, at: moment.host(at: grid.time(ofTick: tick), clock) - Self.startLead, &messages)
        }
        while var run = self.run {
            let due = moment.host(at: grid.time(ofTick: run.nextTick), clock)
            guard due <= limit else { break }
            if grid.isBarLine(run.nextTick), !run.clocksSinceStart.isMultiple(of: Self.ticksPerBar) {
                self.send(.start, at: due - Self.startLead, &messages)
                run.clocksSinceStart = 0
            }
            self.send(.clock, at: due, &messages)
            run.clocksSinceStart += 1
            run.nextTick += 1
            run.lastDue = due
            self.run = run
        }
        return messages
    }

    /// Stop if running, then every held note off, now.
    mutating func release(at host: Double) -> [LightsMessage] {
        var messages: [LightsMessage] = []
        self.transport = .stopped
        self.stop(at: host, &messages)
        return messages
    }

    private mutating func stop(at host: Double, _ messages: inout [LightsMessage]) {
        guard self.run != nil else { return }
        self.run = nil
        self.send(.stop, at: host, &messages)
    }

    /// Never before what was already sent.
    private mutating func send(_ kind: LightsMessage.Kind, at host: Double, _ messages: inout [LightsMessage]) {
        self.lastSent = max(self.lastSent, host)
        messages.append(LightsMessage(kind: kind, host: self.lastSent))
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
