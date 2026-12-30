import AVFoundation
import Foundation

/// A deck's position at one host time. Readings jitter by a render cycle, so each new one corrects the last by a tenth.
struct PlaybackAnchor {
    private let time: Double
    private let host: Double

    init(time: Double, host: Double, following last: PlaybackAnchor? = nil, rate: Double = 1) {
        self.host = host
        let expected = last?.time(at: host, rate: rate) ?? time
        // Further off than jitter: a seek.
        self.time = abs(time - expected) < 0.05 ? expected + (time - expected) * 0.1 : time
    }

    func time(at host: Double, rate: Double) -> Double {
        self.time + (host - self.host) * rate
    }
}

/// A transition the coordinator has planned: the incoming track, its mix plan, and both grids for per-bar rate
/// updates (DJ mode spec Revision 2 § Audio graph, Drifting class).
struct PreparedTransition: Sendable {
    let token: UUID
    let track: Track
    let plan: MixPlan
    let incomingGrid: MixGrid?
    let outgoingGrid: MixGrid?
}

/// A transition on the audio queue: prepared (B loaded on the idle deck), armed (B scheduled), blending (A past its
/// mix-out) and switched (B is live).
struct ActiveTransition {
    let prepared: PreparedTransition
    let curve: BlendCurve
    let outgoing: Int
    let incoming: Int
    let duration: Double
    let sampleRate: Double
    let channels: Int
    let bitrate: Int
    var armed = false
    var blending = false
    var switched = false
    var lastBar: Int?
    var carry = RateCarry()
}

// MARK: - Automix transitions

extension AudioPlayer {
    /// Loads B onto the idle deck at fade 0 without scheduling it; `false` if the file does not open, and A plays on.
    func prepareTransition(_ prepared: PreparedTransition, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard let url = prepared.track.url else {
            completion(false)
            return
        }
        let incoming = 1 - self.liveDeckIndex
        self.deckTrackIDs[incoming] = prepared.track.id
        self.deckPreparations[incoming] = prepared.token
        self.deckLevels[incoming] = DeckLevel()
        self.applyPlayerVolume()
        self.readRekordboxLevel(of: prepared.track)
        self.audioQueue.async { [weak self] in
            guard let self, let graph = self.audioGraph else { return }
            self.cancelTransitionOnQueue(notify: false)
            let outgoing = graph.liveDeckIndex
            let incoming = 1 - outgoing
            guard let file = try? AVAudioFile(forReading: url) else {
                self.runOnMainActor { completion(false) }
                return
            }
            let duration = Double(file.length) / file.fileFormat.sampleRate
            let format = AudioFormatInfo.read(from: url, duration: duration)
            let deck = graph.decks[incoming]
            deck.player.stop()
            deck.player.reset()
            deck.reset()
            deck.fade.outputVolume = 0
            self.deckStates[incoming] = DeckPlayback(
                file: file, trackID: prepared.track.id, preparation: prepared.token, segmentStart: prepared.plan.incomingStart
            )
            self.transition = ActiveTransition(
                prepared: prepared,
                curve: BlendCurve(plan: prepared.plan),
                outgoing: outgoing,
                incoming: incoming,
                duration: duration,
                sampleRate: format?.sampleRateHz ?? file.fileFormat.sampleRate,
                channels: format?.channelCount ?? Int(file.fileFormat.channelCount),
                bitrate: format?.bitrateKbps ?? 128
            )
            self.runOnMainActor { completion(true) }

            let token = prepared.token
            Task { [weak self] in
                let replayGain = await ReplayGainReader.read(from: url)
                await MainActor.run { [weak self] in
                    guard let self, self.deckPreparations[incoming] == token else { return }
                    self.deckLevels[incoming].replayGain = replayGain
                    if incoming == self.liveDeckIndex {
                        self.currentReplayGain = replayGain
                    }
                    self.applyPlayerVolume()
                }
            }
        }
    }

    /// Schedules B from its mix-in point to start at the host time where A reaches its mix-out, and starts the
    /// 10 ms blend ticker.
    func armTransition(token: UUID) {
        self.audioQueue.async { [weak self] in
            guard let self, var transition = self.transition, transition.prepared.token == token, !transition.armed,
                  let graph = self.audioGraph, self.deckStates[transition.incoming].file != nil
            else { return }
            let plan = transition.prepared.plan
            let incoming = graph.decks[transition.incoming]

            if case let .beatmatched(rate, _) = plan.kind {
                incoming.setRate(Float(rate))
            }
            incoming.fade.outputVolume = 0
            incoming.setLowCut(transition.curve.lowCut(atOutgoingTime: plan.outgoingStart).incoming)

            self.startIncoming(transition, at: plan.outgoingStart, from: plan.incomingStart)
            transition.armed = true
            self.transition = transition
            if !self.testing_manualBlendTicks {
                self.startBlendTimer()
            }
        }
    }

    /// Drops a prepared or armed transition; a running blend is cut and the live deck returns to full level.
    func cancelTransition() {
        self.audioQueue.async { [weak self] in
            self?.cancelTransitionOnQueue(notify: false)
        }
    }

    /// During a blend: B to full gain, A stopped, the transport switched if it had not yet. `false` outside a blend.
    func completeTransitionNow() -> Bool {
        guard self.isBlending else { return false }
        self.isBlending = false
        self.audioQueue.async { [weak self] in
            self?.finishTransitionOnQueue()
        }
        return true
    }

    /// Sets the live deck's tempo rate (easing back to its own tempo).
    func setLiveRate(_ rate: Double) {
        self.liveRate = AudioDeck.playedRate(rate)
        self.audioQueue.async { [weak self] in
            self?.audioGraph?.liveDeck?.setRate(Float(rate))
        }
    }

    /// The live track's position and rate, for the coordinator.
    func liveEffectiveState() -> (fileTime: Double, rate: Double)? {
        self.currentTrack == nil ? nil : (self.currentTime, self.liveRate)
    }

    /// The live track's position at `hostTime`, for a display drawn between the 100 ms updates of `currentTime`.
    /// Stands still while paused.
    func liveClock(at hostTime: UInt64) -> (fileTime: Double, rate: Double)? {
        guard self.currentTrack != nil else { return nil }
        if let anchor = self.clockAnchor {
            let time = anchor.time(at: AVAudioTime.seconds(forHostTime: hostTime), rate: self.liveRate)
            self.shownTime = time
            return (time, self.liveRate)
        }
        // `currentTime` lags by up to 100 ms: a larger difference is a seek or another track.
        let time = self.shownTime.flatMap { abs($0 - self.currentTime) < 0.15 ? $0 : nil } ?? self.currentTime
        return (time, self.liveRate)
    }

    // MARK: Audio queue

    /// Schedules B to be at `incomingStart` when A reaches `target`: on time when A is still before it, else from
    /// where B would be by now.
    private nonisolated func startIncoming(_ transition: ActiveTransition, at target: Double, from incomingStart: Double) {
        guard let graph = self.audioGraph, let file = self.deckStates[transition.incoming].file else { return }
        let outgoing = graph.decks[transition.outgoing]
        let incoming = graph.decks[transition.incoming]
        let render = outgoing.player.lastRenderTime.flatMap { $0.isHostTimeValid ? $0 : nil }
        let outgoingNow = render.flatMap { self.deckFileTime(transition.outgoing, at: $0) }
        let start = DeckSync.start(
            outgoingNow: outgoingNow ?? target,
            outgoingTarget: target,
            outgoingRate: Double(outgoing.timePitch.rate),
            incomingRate: Double(incoming.timePitch.rate),
            incomingStart: incomingStart
        )
        self.deckStates[transition.incoming].segmentStart = start.incomingStart
        self.deckStates[transition.incoming].schedule += 1
        let schedule = self.deckStates[transition.incoming].schedule
        let token = transition.prepared.token
        let incomingIndex = transition.incoming
        let sampleRate = file.fileFormat.sampleRate
        let startFrame = min(max(AVAudioFramePosition(start.incomingStart * sampleRate), 0), max(file.length - 1, 0))
        incoming.player.scheduleSegment(
            file,
            startingFrame: startFrame,
            frameCount: AVAudioFrameCount(file.length - startFrame),
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            self?.handleIncomingCompletion(token: token, deck: incomingIndex, schedule: schedule)
        }
        if let render, outgoingNow != nil {
            let ticks = start.requestedDelay * Double(AVAudioTime.hostTime(forSeconds: 1))
            incoming.player.play(at: AVAudioTime(hostTime: render.hostTime + UInt64(ticks.rounded())))
        } else {
            incoming.player.play()
        }
    }

    /// Resumes a paused blend. Two players paused and resumed one after the other land in different render cycles
    /// (12 to 21 ms measured), so a beat-matched B restarts from A's clock, about 0.1 s after A.
    nonisolated func resumeBlend(_ transition: ActiveTransition) {
        guard let graph = self.audioGraph else { return }
        let outgoing = graph.decks[transition.outgoing]
        let incoming = graph.decks[transition.incoming]
        outgoing.player.play()
        guard case .beatmatched = transition.prepared.plan.kind, let now = self.deckFileTime(transition.outgoing),
              let gridA = transition.prepared.outgoingGrid, let gridB = transition.prepared.incomingGrid
        else {
            incoming.player.play()
            return
        }
        let rate = Double(outgoing.timePitch.rate)
        let target = now + 0.1 * rate
        let incomingStart = DeckSync.incomingTime(
            atOutgoingTime: target,
            outgoingStart: transition.prepared.plan.outgoingStart,
            incomingStart: transition.prepared.plan.incomingStart,
            outgoingRate: rate,
            outgoingGrid: gridA,
            incomingGrid: gridB
        )
        incoming.player.stop()
        self.startIncoming(transition, at: target, from: incomingStart)
        self.transition?.carry = RateCarry()
    }

    private nonisolated func startBlendTimer() {
        self.blendTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: self.audioQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            guard let self, let transition = self.transition,
                  let time = self.deckFileTime(transition.outgoing) else { return }
            self.blendTick(outgoingTime: time)
        }
        self.blendTimer = timer
        timer.resume()
    }

    private nonisolated func stopBlendTimer() {
        self.blendTimer?.cancel()
        self.blendTimer = nil
    }

    /// A deck's file position from its own sample clock; nil while it is not rendering.
    private nonisolated func deckFileTime(_ index: Int) -> Double? {
        guard let render = self.audioGraph?.decks[index].player.lastRenderTime else { return nil }
        return self.deckFileTime(index, at: render)
    }

    private nonisolated func deckFileTime(_ index: Int, at render: AVAudioTime) -> Double? {
        guard let player = self.audioGraph?.decks[index].player,
              let playerTime = player.playerTime(forNodeTime: render), playerTime.sampleRate > 0
        else { return nil }
        return self.deckStates[index].segmentStart + Double(playerTime.sampleTime) / playerTime.sampleRate
    }

    /// One step of the blend, from A's file time: envelopes, Bass Swap cut, per-bar rate, the switch and the end.
    private nonisolated func blendTick(outgoingTime time: Double) {
        guard var transition = self.transition, transition.armed, let graph = self.audioGraph else { return }
        let plan = transition.prepared.plan
        let curve = transition.curve
        let outgoing = graph.decks[transition.outgoing]
        let incoming = graph.decks[transition.incoming]

        if time >= plan.outgoingStart, !transition.blending {
            transition.blending = true
            self.runOnMainActor(weak: self) { $0.isBlending = true }
        }
        let gains = curve.gains(at: curve.progress(atOutgoingTime: time))
        outgoing.fade.outputVolume = gains.outgoing
        incoming.fade.outputVolume = gains.incoming
        let cut = curve.lowCut(atOutgoingTime: time)
        outgoing.setLowCut(cut.outgoing)
        incoming.setLowCut(cut.incoming)

        if case .beatmatched = plan.kind, transition.blending,
           let gridA = transition.prepared.outgoingGrid, let gridB = transition.prepared.incomingGrid
        {
            let bar = Int(floor(gridA.bar(at: time)))
            if bar != transition.lastBar {
                transition.lastBar = bar
                let incomingTime = self.deckFileTime(transition.incoming) ?? plan.incomingStart
                if let rate = TempoPlan.matchRate(
                    outgoingEffectiveBPM: gridA.localBPM(at: time) * Double(outgoing.timePitch.rate),
                    incomingLocalBPM: gridB.localBPM(at: incomingTime)
                ) {
                    incoming.setRate(Float(transition.carry.next(rate)))
                }
            }
        }
        self.transition = transition

        if !transition.switched, curve.isPastSwitch(atOutgoingTime: time) {
            self.performSwitchOnQueue()
        }
        if curve.progress(atOutgoingTime: time) >= 1 {
            self.finishTransitionOnQueue()
        }
    }

    /// B becomes the live deck: transport, Now Playing and the Playlist follow it, once.
    private nonisolated func performSwitchOnQueue() {
        guard var transition = self.transition, !transition.switched, let graph = self.audioGraph else { return }
        transition.switched = true
        self.transition = transition
        graph.setLiveDeck(transition.incoming)
        // A's scheduled completion is now stale; B's completion acts as the live deck's.
        self.playbackGeneration += 1
        self.liveTransitionGeneration = self.playbackGeneration
        self.liveTransitionToken = transition.prepared.token
        self.shouldAutoAdvance = true
        let incoming = transition.incoming
        let track = transition.prepared.track
        let rate = Double(graph.decks[incoming].timePitch.rate)
        let anchor = self.playbackAnchorSnapshot()
        let time = anchor?.time ?? transition.prepared.plan.incomingStart
        let format = (transition.duration, transition.sampleRate, transition.channels, transition.bitrate)
        let token = transition.prepared.token
        self.runOnMainActor(weak: self) { player in
            guard player.deckPreparations[incoming] == token else {
                // A load landed after this switch on the queue but before here: it owns the transport and plays on
                // the deck that is live now, so only the deck mirror follows.
                if player.liveDeckIndex != incoming {
                    player.liveDeckIndex = incoming
                    player.deckTrackIDs.swapAt(0, 1)
                    player.deckPreparations.swapAt(0, 1)
                    player.deckLevels.swapAt(0, 1)
                    player.applyPlayerVolume()
                }
                return
            }
            player.liveDeckIndex = incoming
            player.liveRate = rate
            player.currentTrack = track
            player.currentReplayGain = player.deckLevels[incoming].replayGain
            player.duration = format.0
            player.currentSampleRate = format.1
            player.currentChannels = format.2
            player.currentBitrate = format.3
            player.currentTime = time
            player.clockAnchor = anchor.map { PlaybackAnchor(time: $0.time, host: $0.host) }
            player.updateNowPlayingInfo()
            player.onAutomixTrackChanged?(track)
        }
    }

    /// Ends the blend: switches if needed, stops A, and leaves B alone at full level.
    private nonisolated func finishTransitionOnQueue() {
        guard let transition = self.transition, let graph = self.audioGraph else { return }
        if !transition.switched {
            self.performSwitchOnQueue()
        }
        let outgoing = graph.decks[transition.outgoing]
        let finished = (self.deckStates[transition.outgoing].trackID, self.deckStates[transition.outgoing].preparation)
        outgoing.player.stop()
        outgoing.player.reset()
        outgoing.reset()
        self.deckStates[transition.outgoing] = DeckPlayback()
        graph.decks[transition.incoming].fade.outputVolume = 1
        graph.decks[transition.incoming].setLowCut(false)
        self.stopBlendTimer()
        self.transition = nil
        let (outgoingIndex, incomingIndex) = (transition.outgoing, transition.incoming)
        let rate = Double(graph.decks[incomingIndex].timePitch.rate)
        let token = transition.prepared.token
        self.runOnMainActor(weak: self) { player in
            player.isBlending = false
            // Per-bar updates may have moved the rate since the switch.
            if player.deckPreparations[incomingIndex] == token {
                player.liveRate = rate
            }
            player.clearDeckSlot(outgoingIndex, ifOwnedBy: finished)
        }
    }

    /// Empties the MainActor slot of a deck the queue just emptied, unless a newer load or prepare already owns it.
    private func clearDeckSlot(_ index: Int, ifOwnedBy owner: (trackID: UUID?, preparation: UUID?)) {
        guard self.deckTrackIDs[index] == owner.trackID, self.deckPreparations[index] == owner.preparation else { return }
        self.deckTrackIDs[index] = nil
        self.deckPreparations[index] = nil
    }

    /// Stops the idle deck and returns the live deck to full level with no cut.
    nonisolated func cancelTransitionOnQueue(notify: Bool) {
        guard self.transition != nil, let graph = self.audioGraph, let live = graph.liveDeck, let idle = graph.idleDeck else { return }
        self.stopBlendTimer()
        self.transition = nil
        let idleIndex = 1 - graph.liveDeckIndex
        let cancelled = (self.deckStates[idleIndex].trackID, self.deckStates[idleIndex].preparation)
        idle.player.stop()
        idle.player.reset()
        idle.reset()
        self.deckStates[idleIndex] = DeckPlayback()
        live.fade.outputVolume = 1
        live.setLowCut(false)
        self.runOnMainActor(weak: self) { player in
            player.isBlending = false
            // A prepare queued right after this cancel may already own the slot, even for the same track.
            player.clearDeckSlot(idleIndex, ifOwnedBy: cancelled)
            if notify {
                player.onTransitionCancelled?()
            }
        }
    }

    /// Pause mid-blend freezes both decks; before the mix-out, an armed transition is dropped and re-planned.
    nonisolated func pauseTransitionOnQueue() {
        guard let transition = self.transition, transition.armed else { return }
        if transition.blending {
            self.audioGraph?.idleDeck?.player.pause()
        } else {
            self.cancelTransitionOnQueue(notify: true)
        }
    }

    /// `schedule`: a resumed blend restarts B, and the segment it dropped is not B ending.
    private nonisolated func handleIncomingCompletion(token: UUID, deck: Int, schedule: Int) {
        self.audioQueue.async { [weak self] in
            guard let self, self.deckStates[deck].schedule == schedule else { return }
            if let transition = self.transition, transition.prepared.token == token, transition.armed,
               !transition.switched
            {
                // B ran out before the switch (a clip shorter than the blend): end the blend now so the
                // Playlist moves to B and on past it, instead of promoting a deck with nothing left to play.
                self.finishTransitionOnQueue()
            }
            guard self.liveTransitionToken == token else { return }
            self.handleTrackCompletion(generation: self.liveTransitionGeneration)
        }
    }

    /// The incoming deck running out: stopping its player drops what is left and fires its real completion.
    func testing_simulateIncomingCompletion() {
        self.audioQueue.async { [weak self] in
            guard let self, let transition = self.transition else { return }
            self.audioGraph?.decks[transition.incoming].player.stop()
        }
    }

    func testing_tick(outgoingFileTime time: Double) {
        self.audioQueue.async { [weak self] in
            self?.blendTick(outgoingTime: time)
        }
    }
}
