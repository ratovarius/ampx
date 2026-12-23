import AVFoundation
import Foundation
import Observation
import os

/// The Practice Decks' state, joining the deck models, the mixer and the console engine (Practice Decks spec).
@MainActor
@Observable
final class DecksController {
    struct DeckState {
        var track: Track?
        var info: DeckTrackInfo?
        var transport: DeckTransport?
        var tempo = DeckTempo()
        var position: Double = 0
        var duration: Double = 0
        var isPlaying = false
        var peaks: WaveformPeaks?
        var sync = false
    }

    private(set) var decks = [DeckState(), DeckState()]
    var mixer = DecksMixer() {
        didSet { self.engine.apply(self.mixer) }
    }

    var browse = DecksBrowse()
    var shiftHeld = false
    var quantize = true {
        didSet {
            for index in self.decks.indices {
                self.decks[index].transport?.quantize = self.quantize
            }
        }
    }

    private(set) var meterLevels: (Float, Float) = (0, 0)

    @ObservationIgnored private let playlist: PlaylistManager
    @ObservationIgnored private let source: DecksTrackSource
    @ObservationIgnored let engine: DecksAudioEngine
    @ObservationIgnored private var pendingLoads: [Int: Task<Void, Never>] = [:]
    /// Clock ticks left before a mouse bend ends, by deck.
    @ObservationIgnored private var bendTicks: [Int: Int] = [:]
    /// Beats the synced deck should stay behind the other: 0 once BEAT SYNC lined them up, or where a jog nudge or a
    /// jump left them. Nil until the next clock tick measures it.
    @ObservationIgnored private var syncOffset: Double?
    /// Seconds of track per jog turn: SHIFT search, and paused (one turn of a 33⅓ rpm record).
    private static let searchPerTurn = 20.0
    private static let nudgePerTurn = 1.8
    /// A held jog key moves a paused deck 0.25 s of track per second at the 30 Hz clock.
    private static let creepPerTick = 0.25 / 30
    @ObservationIgnored private let logger = Logger(subsystem: "com.ampx.macos", category: "Decks")

    init(playlist: PlaylistManager, source: DecksTrackSource, engine: DecksAudioEngine) {
        self.playlist = playlist
        self.source = source
        self.engine = engine
        self.browse.playlistChanged(count: playlist.tracks.count)
        engine.apply(self.mixer)
    }

    func pendingLoad(_ deck: Int) -> Task<Void, Never>? {
        self.pendingLoads[deck]
    }

    // MARK: - Loading

    /// LOAD: refused while the deck plays, as with rekordbox's Load Lock.
    func load(deck: Int) {
        guard !self.decks[deck].isPlaying, let row = self.browse.highlighted, row < self.playlist.tracks.count else { return }
        self.load(self.playlist.tracks[row], deck: deck)
    }

    func loadHighlightedIntoIdleDeck() {
        let deck = self.decks[0].isPlaying && !self.decks[1].isPlaying ? 1 : 0
        self.load(deck: deck)
    }

    private func load(_ track: Track, deck: Int) {
        guard let url = track.url else { return }
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            self.logger.error("Could not open \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return
        }
        self.pendingLoads[deck]?.cancel()
        self.engine.load(file, deck: deck)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        // TEMPO and BEAT SYNC stay as they are, like the hardware's controls.
        let old = self.decks[deck]
        self.decks[deck] = DeckState(track: track, tempo: old.tempo, duration: duration, sync: old.sync)
        self.setBend(0, deck: deck)
        self.pendingLoads[deck] = Task { [source] in
            let info = await source.info(for: track)
            guard !Task.isCancelled, self.decks[deck].track?.id == track.id else { return }
            let transport = DeckTransport(grid: info.grid, duration: duration, cues: info.cues, quantize: self.quantize)
            self.decks[deck].info = info
            self.rowInfo[track.id] = info
            self.decks[deck].transport = transport
            if info.grid == nil {
                self.setSync(false, deck: 0)
                self.setSync(false, deck: 1)
            }
            self.engine.seek(deck: deck, to: transport.cuePoint, play: false)
            self.decks[deck].position = transport.cuePoint
            let peaks = try? await WaveformPeaks.compute(url: url)
            guard self.decks[deck].track?.id == track.id else { return }
            self.decks[deck].peaks = peaks
            self.pendingLoads[deck] = nil
        }
    }

    // MARK: - Transport

    func cueDown(deck: Int) {
        guard var transport = self.decks[deck].transport else { return }
        let commands = self.shiftHeld
            ? transport.shiftCue()
            : transport.cueDown(position: self.currentPosition(deck), isPlaying: self.decks[deck].isPlaying)
        self.decks[deck].transport = transport
        self.run(commands, deck: deck)
    }

    func cueUp(deck: Int) {
        guard var transport = self.decks[deck].transport else { return }
        let commands = transport.cueUp()
        self.decks[deck].transport = transport
        self.run(commands, deck: deck)
    }

    func playPressed(deck: Int) {
        guard var transport = self.decks[deck].transport else { return }
        let commands = transport.playPressed(isPlaying: self.decks[deck].isPlaying)
        self.decks[deck].transport = transport
        if commands == [.play], self.decks[deck].sync, self.decks[1 - deck].isPlaying {
            self.decks[deck].isPlaying = true
            self.alignPhase(deck)
        } else {
            self.run(commands, deck: deck)
        }
    }

    func pad(_ pad: Int, deck: Int) {
        guard var transport = self.decks[deck].transport else { return }
        if self.shiftHeld {
            transport.shiftPadPressed(pad)
            self.decks[deck].transport = transport
            return
        }
        let commands = transport.padPressed(pad, position: self.currentPosition(deck), isPlaying: self.decks[deck].isPlaying)
        self.decks[deck].transport = transport
        self.run(commands, deck: deck, keepingTime: transport.quantize && transport.grid != nil)
    }

    func seek(deck: Int, to time: Double) {
        self.seek(deck: deck, to: time, keepingTime: false)
    }

    private func seek(deck: Int, to time: Double, keepingTime: Bool) {
        guard self.decks[deck].track != nil else { return }
        self.engine.seek(deck: deck, to: time, play: self.decks[deck].isPlaying, keepingTime: keepingTime)
        self.decks[deck].position = self.engine.position(deck: deck) ?? time
        self.syncOffset = nil
    }

    func search(deck: Int, by seconds: Double) {
        self.seek(deck: deck, to: self.currentPosition(deck) + seconds)
    }

    func pauseAll() {
        for deck in self.decks.indices where self.decks[deck].isPlaying {
            self.run([.pause], deck: deck)
        }
    }

    /// `keepingTime`: a jump of a playing deck stays on the beat.
    private func run(_ commands: [DeckCommand], deck: Int, keepingTime: Bool = false) {
        for command in commands {
            switch command {
            case .play:
                self.engine.play(deck: deck)
                self.decks[deck].isPlaying = true
            case .pause:
                self.engine.pause(deck: deck)
                self.decks[deck].isPlaying = false
            case let .seek(time):
                let staysOnBeat = keepingTime && self.decks[deck].isPlaying
                self.engine.seek(deck: deck, to: time, play: self.decks[deck].isPlaying, keepingTime: staysOnBeat)
                if !staysOnBeat {
                    self.syncOffset = nil
                }
            }
        }
        self.decks[deck].position = self.engine.position(deck: deck) ?? self.decks[deck].position
    }

    private func currentPosition(_ deck: Int) -> Double {
        self.engine.position(deck: deck) ?? self.decks[deck].position
    }

    // MARK: - Tempo

    func syncPressed(deck: Int) {
        if self.shiftHeld {
            self.decks[deck].tempo.range = self.decks[deck].tempo.range.next
            self.pushRate(deck)
            return
        }
        if self.decks[deck].sync {
            self.setSync(false, deck: deck)
            return
        }
        guard self.decks.allSatisfy({ $0.info?.grid != nil }) else { return }
        self.setSync(false, deck: 1 - deck)
        self.setSync(true, deck: deck)
        self.updateSyncRate(deck)
        if self.decks.allSatisfy(\.isPlaying) {
            self.alignPhase(deck)
        }
    }

    /// Moves the playing deck, by at most half a beat, onto the other deck's beat.
    private func alignPhase(_ deck: Int) {
        let leader = 1 - deck
        guard let followerGrid = self.decks[deck].info?.grid, let leaderGrid = self.decks[leader].info?.grid else { return }
        let offset = BeatSync.phaseOffset(
            followerGrid: followerGrid,
            followerTime: self.currentPosition(deck),
            leaderGrid: leaderGrid,
            leaderTime: self.currentPosition(leader)
        )
        self.seek(deck: deck, to: self.currentPosition(deck) + offset, keepingTime: true)
        self.syncOffset = 0
    }

    func setTempoSlider(_ value: Double, deck: Int) {
        guard !self.decks[deck].sync else { return }
        self.decks[deck].tempo.moveSlider(to: value)
        self.pushRate(deck)
    }

    func stepTempo(_ points: Double, deck: Int) {
        guard !self.decks[deck].sync else { return }
        self.decks[deck].tempo.step(points)
        self.pushRate(deck)
    }

    func setBend(_ bend: Double, deck: Int) {
        self.bendTicks[deck] = nil
        self.decks[deck].tempo.bend = bend
        self.pushRate(deck)
    }

    /// The mouse on the jog wheel, with Vinyl mode off. SHIFT: fast search. Paused: moves the track slowly, to find
    /// the first beat by hand. Playing: bends the pitch by the turn rate.
    func jogTurn(deck: Int, turns: Double, elapsed: Double) {
        if self.shiftHeld {
            self.search(deck: deck, by: turns * Self.searchPerTurn)
        } else if self.decks[deck].isPlaying {
            self.setBend(min(max(turns / elapsed * 0.1, -0.2), 0.2), deck: deck)
            self.bendTicks[deck] = 3
        } else {
            self.search(deck: deck, by: turns * Self.nudgePerTurn)
        }
    }

    /// The tempo the deck plays at now, without the jog's bend.
    func effectiveBPM(deck: Int) -> Double? {
        let state = self.decks[deck]
        guard let bpm = state.info?.grid?.localBPM(at: state.position) ?? state.info?.bpm else { return nil }
        return bpm * (1 + state.tempo.percent / 100)
    }

    private func setSync(_ on: Bool, deck: Int) {
        self.decks[deck].sync = on
        if !on {
            self.decks[deck].tempo.cancelSync()
            self.pushRate(deck)
        }
    }

    private func updateSyncRate(_ deck: Int) {
        let leader = 1 - deck
        guard self.decks[deck].sync,
              let rate = BeatSync.rate(
                  followerGrid: self.decks[deck].info?.grid,
                  followerTime: self.decks[deck].position,
                  leaderGrid: self.decks[leader].info?.grid,
                  leaderTime: self.decks[leader].position,
                  leaderRate: self.decks[leader].tempo.rate
              )
        else { return }
        self.decks[deck].tempo.syncRate = rate
        self.decks[deck].tempo.syncTrim = self.syncTrim(deck)
        self.pushRate(deck)
    }

    /// The time-pitch unit rounds its rate, so matched tempos alone drift apart by up to 1 ms per second.
    private func syncTrim(_ deck: Int) -> Double {
        let follower = self.decks[deck]
        let leader = self.decks[1 - deck]
        guard follower.isPlaying, leader.isPlaying, follower.tempo.bend == 0, leader.tempo.bend == 0,
              let followerGrid = follower.info?.grid, let leaderGrid = leader.info?.grid
        else {
            self.syncOffset = nil
            return 0
        }
        let behind = leaderGrid.beat(at: leader.position) - followerGrid.beat(at: follower.position)
        guard let syncOffset = self.syncOffset else {
            self.syncOffset = behind
            return 0
        }
        return BeatSync.trim(beatsBehind: behind - syncOffset, bpm: followerGrid.localBPM(at: follower.position))
    }

    private func pushRate(_ deck: Int) {
        self.engine.setRate(self.decks[deck].tempo.rate, deck: deck)
    }

    // MARK: - Clock

    func tick() {
        self.tickJog()
        for deck in self.decks.indices where self.decks[deck].track != nil {
            let position = self.currentPosition(deck)
            self.decks[deck].position = position
            if self.decks[deck].isPlaying, position >= self.decks[deck].duration {
                self.engine.pause(deck: deck)
                self.decks[deck].isPlaying = false
            }
        }
        for deck in self.decks.indices {
            self.updateSyncRate(deck)
        }
        self.meterLevels = self.engine.meterLevels
    }

    /// Ends a mouse bend once the wheel stops, and creeps a paused deck while a jog key is held.
    private func tickJog() {
        for deck in self.decks.indices {
            if let ticks = self.bendTicks[deck] {
                self.bendTicks[deck] = ticks - 1
                if ticks == 1 {
                    self.setBend(0, deck: deck)
                }
            } else if !self.decks[deck].isPlaying, self.decks[deck].tempo.bend != 0 {
                self.search(deck: deck, by: self.decks[deck].tempo.bend > 0 ? Self.creepPerTick : -Self.creepPerTick)
            }
        }
    }

    var playlistCount: Int {
        self.playlist.tracks.count
    }

    var playlistTracks: [Track] {
        self.playlist.tracks
    }

    /// BPM and key of Playlist rows BROWSE has shown, by track.
    private(set) var rowInfo: [UUID: DeckTrackInfo] = [:]
    @ObservationIgnored private(set) var pendingRowInfo: Task<Void, Never>?

    /// Fetches row info for the tracks not yet cached or being fetched.
    func requestRowInfo(_ tracks: [Track]) {
        let wanted = tracks.filter { self.rowInfo[$0.id] == nil && !self.requestedRows.contains($0.id) }
        guard !wanted.isEmpty else { return }
        self.requestedRows.formUnion(wanted.map(\.id))
        let previous = self.pendingRowInfo
        self.rowInfoGeneration += 1
        let generation = self.rowInfoGeneration
        self.pendingRowInfo = Task { [source] in
            await previous?.value
            for track in wanted {
                self.rowInfo[track.id] = await source.info(for: track)
            }
            if self.rowInfoGeneration == generation {
                self.pendingRowInfo = nil
            }
        }
    }

    @ObservationIgnored private var requestedRows: Set<UUID> = []
    @ObservationIgnored private var rowInfoGeneration = 0

    func playlistChanged() {
        self.browse.playlistChanged(count: self.playlist.tracks.count)
    }

    func shutDown() {
        for task in self.pendingLoads.values {
            task.cancel()
        }
        self.pendingLoads = [:]
        self.engine.stop()
    }
}
