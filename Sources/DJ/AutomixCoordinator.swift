import Combine
import Foundation

/// The surface of `AudioPlayer` Automix drives (a seam for tests).
@MainActor
protocol AutomixDeckControlling: AnyObject {
    var currentTrack: Track? { get }
    var duration: TimeInterval { get }
    var isPlaying: Bool { get }
    var isPaused: Bool { get }
    var isBlending: Bool { get }
    /// Fires after playback started, paused or stopped, or a blend started or ended.
    var automixStateChanges: AnyPublisher<Void, Never> { get }
    var onAutomixTrackChanged: (@MainActor @Sendable (Track) -> Void)? { get set }
    var onTransitionCancelled: (@MainActor @Sendable () -> Void)? { get set }
    func prepareTransition(_ prepared: PreparedTransition, completion: @escaping @MainActor @Sendable (Bool) -> Void)
    func armTransition(token: UUID)
    func cancelTransition()
    func completeTransitionNow() -> Bool
    func setLiveRate(_ rate: Double)
    func liveEffectiveState() -> (fileTime: Double, rate: Double)?
}

extension AudioPlayer: AutomixDeckControlling {
    var automixStateChanges: AnyPublisher<Void, Never> {
        Publishers.Merge3(self.$isPlaying, self.$isPaused, self.$isBlending)
            .map { _ in }
            // `@Published` fires before the value changes.
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }
}

/// Drives the coordinator's ticks: a 250 ms timer in the app, nothing in tests (they call `tick()`).
struct AutomixClock {
    let start: @MainActor (@escaping @MainActor @Sendable () -> Void) -> AnyCancellable?

    static var live: AutomixClock {
        AutomixClock { fire in
            let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
                // A real `Task`, not `MainActor.assumeIsolated` (see AudioPlayer.startTimer).
                Task { @MainActor in fire() }
            }
            // `.common`, so ticks continue while a menu is open or a window is dragged.
            RunLoop.main.add(timer, forMode: .common)
            return AnyCancellable { timer.invalidate() }
        }
    }

    static var manual: AutomixClock {
        AutomixClock { _ in nil }
    }
}

/// Plays the Playlist as a continuous set (DJ mode spec Revision 2 § Delivery 2: Automix): decides what plays next,
/// continues with MIXES WELL when the Playlist runs out, plans each transition and prepares and arms it on the
/// decks at the right moment, eases each track back to its own tempo after a blend, and moves the Playlist at each switch.
@MainActor
final class AutomixCoordinator: ObservableObject {
    /// B is loaded this long before A's mix-out.
    static let prepareLead = 10.0
    /// After this point (seconds before the mix-out) the plan stands; only removing B drops it.
    static let freezeLead = 5.0
    /// B is scheduled this long before the mix-out.
    static let armLead = 1.0

    /// The live deck's local BPM × its rate; nil when unknown. MIXES WELL matches against it.
    @Published private(set) var effectiveTempo: Double?
    /// Sends the incoming track each time a blend switches the live deck to it (Rehearse Transitions).
    let blendSwitched = PassthroughSubject<Track, Never>()
    /// Library rows played since Automix was turned on: never picked again.
    private(set) var playedRowIDs: Set<UUID> = []
    /// What the Automix window shows.
    @Published private(set) var status = AutomixStatus()
    /// Whether the Automix window is open: it shows the tracks also with Automix off.
    var isShown = false
    /// Whether Lights is on: it follows the playing track also with Automix off and its window closed.
    var feedsLights = false

    private struct Context {
        let source: Track
        let row: LibraryRow?
        let track: AutomixTrack

        var trackID: UUID {
            self.source.id
        }

        var deck: AutomixStatus.Deck {
            AutomixStatus.Deck(
                trackID: self.source.id,
                url: self.source.url,
                title: self.source.artist.isEmpty ? self.source.title : "\(self.source.artist) - \(self.source.title)",
                bpm: self.row?.bpm ?? self.track.grid?.localBPM(at: 0),
                camelot: self.row?.camelotKey,
                grid: self.track.grid,
                duration: self.track.duration,
                phrases: self.track.phrases,
                genre: self.row?.genre,
                vocals: self.track.vocals
            )
        }
    }

    /// One planned transition and the tracks it joins.
    private struct Mix {
        let now: Context
        let next: Context
        let plan: MixPlan
        let outgoingRate: Double
        var hasSwitched = false
    }

    /// The live track's way back to its own tempo; `bar` is the one its last step was taken in.
    private struct Easing {
        let ease: TempoEase
        var bar: Int
        var steps = 0
    }

    private enum Phase {
        case idle
        case preparing(token: UUID)
        case prepared(token: UUID, mix: Mix)
        case armed
    }

    let settings: AutomixSettingsStore
    private let playlist: PlaylistManager
    private let deck: AutomixDeckControlling
    private let library: @MainActor () -> AutomixLibrary?
    private var clockCancellable: AnyCancellable?
    private var cancellables: Set<AnyCancellable> = []

    private var live: Context?
    private var next: Context?
    private var phase = Phase.idle
    /// The mix as last planned, whether prepared or not.
    private var planned: MixPlan?
    /// The armed or running mix, kept until its blend ends: the bass swap makes B the live track before that.
    private var running: Mix?
    /// A mix the user asked for with MIX NOW, until it is armed or something cancels it.
    private var manual: (plan: MixPlan, nextTrackID: UUID)?
    private var continuationTriedFor: UUID?
    private var easing: Easing?
    private var isTicking = false
    /// `live` and `next` are from before the library's last change.
    private var isOutdated = false

    init(
        settings: AutomixSettingsStore,
        playlist: PlaylistManager,
        deck: AutomixDeckControlling,
        library: @escaping @MainActor () -> AutomixLibrary?,
        clock: AutomixClock = .live
    ) {
        self.settings = settings
        self.playlist = playlist
        self.deck = deck
        self.library = library

        deck.onAutomixTrackChanged = { [weak self] track in self?.trackChanged(track) }
        deck.onTransitionCancelled = { [weak self] in
            self?.phase = .idle
            self?.manual = nil
            self?.running = nil
        }
        playlist.nextInterceptor = { [weak deck] in deck?.completeTransitionNow() ?? false }
        playlist.playlistChanged
            .sink { [weak self] in self?.continuationTriedFor = nil }
            .store(in: &self.cancellables)
        settings.$settings
            .map(\.enabled)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] enabled in self?.enabledChanged(enabled) }
            .store(in: &self.cancellables)
        settings.$settings
            .dropFirst()
            .sink { [weak self] settings in self?.settingsChanged(settings) }
            .store(in: &self.cancellables)
        deck.automixStateChanges
            .sink { [weak self] in self?.updateStatus() }
            .store(in: &self.cancellables)
        self.clockCancellable = clock.start { [weak self] in
            Task { await self?.tick() }
        }
    }

    /// The library has new mix data: the tracks are looked up again.
    func libraryDataChanged() {
        self.isOutdated = true
    }

    // MARK: - Tick

    func tick() async {
        guard !self.isTicking else { return }
        self.isTicking = true
        defer {
            self.isTicking = false
            self.updateStatus()
        }

        if !self.deck.isPlaying, self.manual != nil {
            self.cancelPending()
        }
        guard self.deck.isPlaying || self.deck.isPaused, let liveTrack = self.deck.currentTrack,
              let state = self.deck.liveEffectiveState()
        else { return }
        await self.refreshTracksIfNeeded()
        guard self.settings.settings.enabled, self.deck.isPlaying else {
            if self.settings.settings.enabled || self.isShown || self.feedsLights {
                await self.loadForDisplay(liveTrack)
            }
            // Turned off while easing: finish it.
            if self.deck.isPlaying, let live = self.live, live.trackID == liveTrack.id, !self.deck.isBlending {
                self.easeTempo(live: live, state: state)
            }
            return
        }
        if self.live?.trackID != liveTrack.id {
            await self.liveTrackStarted(liveTrack)
        }
        guard let live = self.live else { return }
        self.effectiveTempo = self.tempo(of: live, at: state.fileTime, rate: state.rate)
        guard !self.deck.isBlending else { return }

        if self.playlist.nextTrackIndex() == nil {
            await self.continueWithMixesWellIfNeeded(liveTrackID: liveTrack.id)
        }
        await self.planNext(live: live, state: state)

        if case .idle = self.phase {
            self.easeTempo(live: live, state: state)
        }
    }

    // MARK: - Mix now

    /// Whether the next mix can still be moved forward.
    var canMixNow: Bool {
        guard self.settings.settings.enabled, self.deck.isPlaying, !self.deck.isBlending, self.manual == nil,
              let state = self.deck.liveEffectiveState()
        else { return false }
        switch self.phase {
        case .armed: return false
        case let .prepared(_, mix): return self.lead(to: mix.plan, at: state) > Self.freezeLead
        case .idle, .preparing: return self.planned.map { self.lead(to: $0, at: state) > Self.freezeLead } ?? false
        }
    }

    /// Starts the next mix at the playing track's next bar line (Automix window spec § MIX NOW).
    func mixNow() async {
        guard self.canMixNow, let live = self.live, let next = self.next, let state = self.deck.liveEffectiveState(),
              let plan = MixPoints.planNow(
                  outgoing: live.track, incoming: next.track, outgoingRate: state.rate, outgoingPosition: state.fileTime,
                  settings: self.settings.settings
              )
        else { return }
        self.manual = (plan, next.trackID)
        await self.tick()
    }

    /// The manual plan while it is still about this next track and ahead of the playhead. A seek the deck had
    /// nothing to cancel for, or a next track that can't load, leaves one behind: dropped.
    private func manualPlan(for next: Context, at state: (fileTime: Double, rate: Double)) -> MixPlan? {
        guard let manual = self.manual else { return nil }
        if manual.nextTrackID == next.trackID {
            guard case .idle = self.phase else { return manual.plan }
            let lead = self.lead(to: manual.plan, at: state)
            if lead > 0, lead <= Self.prepareLead {
                return manual.plan
            }
        }
        self.manual = nil
        return nil
    }

    private func liveTrackStarted(_ track: Track) async {
        self.cancelPending()
        self.planned = nil
        let context = await self.context(for: track)
        self.live = context
        self.next = nil
        self.easing = nil
        if let rowID = context.row?.id {
            self.playedRowIDs.insert(rowID)
        }
    }

    /// A prepared or running mix keeps the tracks it was planned with.
    private func refreshTracksIfNeeded() async {
        guard self.isOutdated, !self.deck.isBlending, case .idle = self.phase else { return }
        self.isOutdated = false
        self.next = nil
        guard let source = self.live?.source else { return }
        let live = await self.context(for: source)
        if self.live?.trackID == source.id {
            self.live = live
        }
    }

    private func context(for track: Track) async -> Context {
        // The deck's decoded length only stands in for the live track; an incoming 0 lets the library row decide.
        let isLive = track.id == self.deck.currentTrack?.id
        let duration = track.duration > 0 ? track.duration : isLive ? self.deck.duration : 0
        guard let url = track.url, let library = self.library() else {
            return Context(source: track, row: nil, track: .unknown(duration: duration))
        }
        let (row, automix) = await library.track(url: url, duration: duration)
        return Context(source: track, row: row, track: automix)
    }

    private func tempo(of context: Context, at time: Double, rate: Double) -> Double? {
        if let grid = context.track.grid {
            return grid.localBPM(at: time) * rate
        }
        return context.row?.bpm.map { $0 * rate }
    }

    // MARK: - What plays next

    private func continueWithMixesWellIfNeeded(liveTrackID: UUID) async {
        let settings = self.settings.settings
        guard settings.continueWithMixesWell, !self.playlist.repeatEnabled, self.continuationTriedFor != liveTrackID,
              let reference = self.live?.row, let tempo = reference.bpm, let library = self.library()
        else { return }
        self.continuationTriedFor = liveTrackID
        // The pick has to fit the track's own tempo: it eases back there before its mix-out.
        let pool = await library.pool(), features = await library.features()
        // The loads suspend: Automix, the continuation, Repeat or the live track may have changed meanwhile.
        let now = self.settings.settings
        guard now.enabled, now.continueWithMixesWell, !self.playlist.repeatEnabled,
              self.deck.currentTrack?.id == liveTrackID
        else {
            if self.continuationTriedFor == liveTrackID {
                self.continuationTriedFor = nil
            }
            return
        }
        let position = self.deck.liveEffectiveState()?.fileTime ?? 0
        let queued = Set(self.playlist.tracks.compactMap(\.url))
        let removed = self.playlist.removedAutoURLs
        let excluded = self.playedRowIDs.union(pool.filter { removed.contains($0.url) || queued.contains($0.url) }.map(\.id))
        guard self.playlist.nextTrackIndex() == nil,
              let pick = MixesWell.nextPick(
                  reference: reference, tempo: tempo, pool: pool, excluded: excluded, features: features,
                  // At rate 1: the track eases back to its own tempo before its mix-out.
                  clashes: { features.clashes(reference, $0, outgoingRate: 1, position: position, settings: now) }
              )
        else { return }
        // Playlist continuity: a restored AUTO track stays playable through its library root's bookmark.
        await library.registerRoot(of: pick)
        guard self.playlist.nextTrackIndex() == nil, self.deck.currentTrack?.id == liveTrackID else { return }
        self.playlist.appendAutoTrack(pick.makeTrack())
        // The append itself is a playlist change; the pick for this track is done.
        self.continuationTriedFor = liveTrackID
    }

    private func planNext(live: Context, state: (fileTime: Double, rate: Double)) async {
        if case .armed = self.phase {
            return
        }
        guard let index = self.playlist.nextTrackIndex() else {
            self.dropPrepared()
            return
        }
        let nextTrack = self.playlist.tracks[index]
        if self.next?.trackID != nextTrack.id {
            self.next = await self.context(for: nextTrack)
        }
        guard let next = self.next, let plan = self.manualPlan(for: next, at: state) ?? MixPoints.plan(
            outgoing: live.track,
            incoming: next.track,
            outgoingRate: state.rate,
            outgoingPosition: state.fileTime,
            settings: self.settings.settings
        ) else {
            self.dropPrepared()
            return
        }
        self.planned = plan
        let lead = self.lead(to: plan, at: state)
        let mix = Mix(now: live, next: next, plan: plan, outgoingRate: state.rate)

        switch self.phase {
        case let .prepared(token, prepared):
            if prepared.next.trackID != nextTrack.id || prepared.plan != plan {
                let stillQueued = self.playlist.tracks.contains { $0.id == prepared.next.trackID }
                // The freeze and the arm follow the plan B was prepared with, not the replacement.
                let preparedLead = self.lead(to: prepared.plan, at: state)
                guard preparedLead > Self.freezeLead || !stillQueued else {
                    // Frozen: the plan stands while B is still in the Playlist.
                    if preparedLead <= Self.armLead {
                        self.arm(token, prepared)
                    }
                    return
                }
                self.deck.cancelTransition()
                self.phase = .idle
            } else if lead <= Self.armLead {
                self.arm(token, prepared)
                return
            } else {
                return
            }
        case .preparing, .armed:
            return
        case .idle:
            break
        }

        guard lead <= Self.prepareLead else { return }
        let token = UUID()
        self.phase = .preparing(token: token)
        let prepared = PreparedTransition(
            token: token, track: nextTrack, plan: plan, incomingGrid: next.track.grid, outgoingGrid: live.track.grid
        )
        self.deck.prepareTransition(prepared) { [weak self] ok in
            guard let self, case let .preparing(current) = self.phase, current == token else { return }
            self.phase = ok ? .prepared(token: token, mix: mix) : .idle
            // Arm without waiting for the next tick when the prepare finished inside the arm window.
            if ok {
                Task { await self.tick() }
            }
        }
        if case .prepared = self.phase, lead <= Self.armLead {
            self.arm(token, mix)
        }
    }

    /// Seconds of playback until A reaches the plan's mix-out.
    private func lead(to plan: MixPlan, at state: (fileTime: Double, rate: Double)) -> Double {
        (plan.outgoingStart - state.fileTime) / max(state.rate, 0.000_1)
    }

    private func arm(_ token: UUID, _ mix: Mix) {
        self.deck.armTransition(token: token)
        self.phase = .armed
        self.running = mix
        self.manual = nil
    }

    /// Drops a prepared transition when there is no next track any more (B removed) or no plan.
    private func dropPrepared() {
        self.planned = nil
        self.manual = nil
        switch self.phase {
        case .prepared, .preparing:
            self.deck.cancelTransition()
            self.phase = .idle
        case .idle, .armed:
            break
        }
    }

    private func trackChanged(_ track: Track) {
        if let index = self.playlist.tracks.firstIndex(where: { $0.id == track.id }) {
            self.playlist.advanceToIncoming(index: index)
        }
        if let next = self.next, next.trackID == track.id {
            self.live = next
            if let rowID = next.row?.id {
                self.playedRowIDs.insert(rowID)
            }
        }
        self.next = nil
        self.phase = .idle
        self.running?.hasSwitched = true
        self.planned = nil
        self.manual = nil
        self.easing = nil
        self.continuationTriedFor = nil
        self.blendSwitched.send(track)
        self.updateStatus()
    }

    // MARK: - Status

    /// Looks both tracks up without planning or playing anything: Automix is off or playback is paused.
    private func loadForDisplay(_ liveTrack: Track) async {
        if self.live?.trackID != liveTrack.id {
            if self.settings.settings.enabled {
                await self.liveTrackStarted(liveTrack)
            } else {
                self.live = await self.context(for: liveTrack)
            }
        }
        guard !self.deck.isBlending, let index = self.playlist.nextTrackIndex() else { return }
        let nextTrack = self.playlist.tracks[index]
        if self.next?.trackID != nextTrack.id {
            self.next = await self.context(for: nextTrack)
        }
        self.replan(self.settings.settings)
    }

    /// The plan to show while no tick makes one. Preparing it is left to the next tick.
    private func replan(_ settings: AutomixSettings) {
        guard settings.enabled, self.manual == nil, let live = self.live, let next = self.next,
              let state = self.deck.liveEffectiveState()
        else { return }
        self.planned = MixPoints.plan(
            outgoing: live.track, incoming: next.track, outgoingRate: state.rate, outgoingPosition: state.fileTime, settings: settings
        )
    }

    private func settingsChanged(_ settings: AutomixSettings) {
        self.replan(settings)
        self.updateStatus(settings)
    }

    private func updateStatus(_ settings: AutomixSettings? = nil) {
        let status = self.makeStatus(settings ?? self.settings.settings)
        if let status, status != self.status {
            self.status = status
        }
    }

    /// Nil while the tracks are still being looked up: the last status stands until then.
    private func makeStatus(_ settings: AutomixSettings) -> AutomixStatus? {
        if !self.deck.isBlending, !self.isArmed {
            self.running = nil
        }
        var status = AutomixStatus()
        guard let track = self.deck.currentTrack, let state = self.deck.liveEffectiveState(),
              self.deck.isPlaying || self.deck.isPaused
        else { return status }

        if let mix = self.running ?? self.frozenMix(at: state) {
            status.phase = self.deck.isBlending ? .mixing : .planned
            status.now = mix.now.deck
            status.next = mix.next.deck
            status.plan = mix.plan
            status.hasSwitched = mix.hasSwitched
            status.outgoingRate = mix.outgoingRate
            return status
        }
        let live = self.live?.trackID == track.id ? self.live : nil
        let nextID = self.playlist.nextTrackIndex().map { self.playlist.tracks[$0].id }
        let next = self.next?.trackID == nextID ? self.next : nil
        guard settings.enabled else {
            status.phase = .off
            status.now = live?.deck
            status.next = next?.deck
            return status
        }
        guard let live else { return nil }
        status.now = live.deck
        guard nextID != nil else {
            status.phase = .lastTrack(autoAdd: settings.continueWithMixesWell)
            return status
        }
        guard let next else { return nil }
        status.phase = .planned
        status.next = next.deck
        status.plan = self.planned
        status.outgoingRate = state.rate
        if case .idle = self.phase {
            status.easing = self.easing.map { Double($0.steps) / Double($0.ease.bars) }
        }
        status.canMixNow = self.canMixNow
        return status
    }

    private var isArmed: Bool {
        if case .armed = self.phase { true } else { false }
    }

    /// The prepared mix once new choices no longer change it.
    private func frozenMix(at state: (fileTime: Double, rate: Double)) -> Mix? {
        guard case let .prepared(_, mix) = self.phase, self.lead(to: mix.plan, at: state) <= Self.freezeLead,
              self.playlist.tracks.contains(where: { $0.id == mix.next.trackID })
        else { return nil }
        return mix
    }

    // MARK: - Tempo

    /// One step toward the live track's own tempo each time its bar changes, so a seek moves it one step too.
    private func easeTempo(live: Context, state: (fileTime: Double, rate: Double)) {
        guard state.rate != 1, let grid = live.track.grid else {
            self.easing = nil
            return
        }
        let bar = Int(floor(grid.bar(at: state.fileTime)))
        guard var easing = self.easing else {
            let ease = TempoEase(startRate: state.rate, originalBPM: grid.localBPM(at: state.fileTime))
            self.easing = Easing(ease: ease, bar: bar)
            return
        }
        guard bar != easing.bar else { return }
        easing.bar = bar
        easing.steps += 1
        self.easing = easing
        self.deck.setLiveRate(easing.ease.rate(afterBars: easing.steps))
    }

    // MARK: - Settings

    private func enabledChanged(_ enabled: Bool) {
        if enabled {
            self.playedRowIDs = []
            self.live = nil
            return
        }
        self.cancelPending()
    }

    /// Drops a prepared or armed transition; a running blend finishes.
    private func cancelPending() {
        self.manual = nil
        switch self.phase {
        case .prepared, .preparing, .armed:
            if !self.deck.isBlending {
                self.deck.cancelTransition()
            }
            self.phase = .idle
        case .idle:
            break
        }
    }
}
