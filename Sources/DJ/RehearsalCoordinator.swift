import Combine
import Foundation
import os

/// The surface of `AudioPlayer` a rehearsal drives (a seam for tests).
@MainActor
protocol RehearsalDeckControlling: AnyObject {
    var currentTrack: Track? { get }
    var duration: TimeInterval { get }
    var isPlaying: Bool { get }
    func liveEffectiveState() -> (fileTime: Double, rate: Double)?
    func setLiveRate(_ rate: Double)
    func seek(to time: TimeInterval)
    func stop()
}

extension AudioPlayer: RehearsalDeckControlling {}

/// Plays only the transitions of the Playlist (Rehearse Transitions spec): each pair from 30 s before Automix's
/// mix-out to 15 s after its blend, then on to the next pair. Automix plays the blends; this only seeks around them.
@MainActor
final class RehearsalCoordinator: ObservableObject {
    /// The Player's marquee shows this while rehearsing.
    @Published private(set) var caption: String?
    @Published private(set) var isOn = false

    private enum Stage {
        case idle
        /// The pair is set up; Automix plays its blend.
        case pair(incoming: Track, plan: MixPlan)
        /// The blend switched to `live`; at `resumeAt` the next pair starts.
        case tail(live: Track, resumeAt: Double)
    }

    private let settings: AutomixSettingsStore
    private let playlist: PlaylistManager
    private let deck: RehearsalDeckControlling
    private let library: @MainActor () -> AutomixLibrary?
    private var cancellables: Set<AnyCancellable> = []
    private var clockCancellable: AnyCancellable?
    private var stage = Stage.idle
    private var lastLiveID: UUID?
    private var switchedTo: UUID?
    private var isTicking = false
    private let logger = Logger(subsystem: "com.ampx.macos", category: "Rehearsal")

    init(
        settings: AutomixSettingsStore,
        playlist: PlaylistManager,
        deck: RehearsalDeckControlling,
        blendSwitched: AnyPublisher<Track, Never>,
        library: @escaping @MainActor () -> AutomixLibrary?,
        clock: AutomixClock = .live
    ) {
        self.settings = settings
        self.playlist = playlist
        self.deck = deck
        self.library = library
        blendSwitched
            .sink { [weak self] track in self?.switchedTo = track.id }
            .store(in: &self.cancellables)
        self.clockCancellable = clock.start { [weak self] in
            Task { await self?.tick() }
        }
    }

    /// Whether the Playlist has a pair to rehearse.
    var canStart: Bool {
        self.playlist.rehearseMarkedOnly ? self.playlist.hasPairsToPractise : self.playlist.tracks.count > 1
    }

    /// Starts at the current track's pair, or over from the first pair when none is left from there.
    func start() {
        guard !self.isOn else { return }
        self.isOn = true
        self.stage = .idle
        self.lastLiveID = nil
        self.switchedTo = nil
        self.settings.settings.enabled = true
        let current = max(self.playlist.currentIndex, 0)
        if self.canStart, let first = self.firstPairToStartOver(from: current) {
            // The old track plays on until the first one has loaded; it has no pair to rehearse.
            self.lastLiveID = self.deck.currentTrack?.id
            self.playlist.playTrack(at: first)
        } else if !self.deck.isPlaying, !self.playlist.tracks.isEmpty {
            self.playlist.playTrack(at: current)
        }
    }

    /// Leaves Automix and playback as they are.
    func stop() {
        self.isOn = false
        self.stage = .idle
        self.caption = nil
    }

    /// G / R: marks the pair being rehearsed, on its incoming track.
    func mark(_ mark: PairMark) {
        switch self.stage {
        case let .pair(incoming, _):
            self.playlist.setPairMark(mark, forIncoming: incoming)
        case let .tail(live, _):
            self.playlist.setPairMark(mark, forIncoming: live)
        case .idle:
            break
        }
    }

    // MARK: - Tick

    func tick() async {
        guard self.isOn, !self.isTicking else { return }
        self.isTicking = true
        defer { self.isTicking = false }
        guard self.deck.isPlaying, let live = self.deck.currentTrack, let state = self.deck.liveEffectiveState() else { return }

        if live.id != self.lastLiveID {
            self.lastLiveID = live.id
            if self.switchedTo == live.id, case let .pair(incoming, plan) = self.stage, incoming.id == live.id {
                // Automix's blend brought this track in: let it play on to the tail.
                self.switchedTo = nil
                self.stage = .tail(live: live, resumeAt: RehearsalPlan.resumeJump(plan, incomingRate: state.rate))
                return
            }
            self.switchedTo = nil
            // Started any other way (start, Next, Previous, a double-click): rehearse its own pair.
            await self.beginPair(live: live)
            return
        }

        if case let .tail(tailTrack, resumeAt) = self.stage, tailTrack.id == live.id, state.fileTime >= resumeAt {
            await self.beginPair(live: live, endsAfterTail: true)
        }
    }

    /// Sets up the pair (live → next), or with Only Pairs Marked to Practise the next pair marked `•`.
    private func beginPair(live: Track, endsAfterTail: Bool = false) async {
        guard let index = self.playlist.tracks.firstIndex(where: { $0.id == live.id }) else {
            self.finish(stopPlayback: endsAfterTail)
            return
        }
        if self.playlist.rehearseMarkedOnly {
            guard let marked = self.nextMarkedPair(from: index) else {
                self.finish(stopPlayback: endsAfterTail)
                return
            }
            if marked != index {
                self.stage = .idle
                self.playlist.playTrack(at: marked)
                return
            }
        }
        guard let nextIndex = self.nextIndex(after: index) else {
            self.finish(stopPlayback: endsAfterTail)
            return
        }
        let incoming = self.playlist.tracks[nextIndex]
        let library = self.library()
        let outgoingData = await self.data(for: live, library: library, isLive: true)
        let incomingData = await self.data(for: incoming, library: library, isLive: false)
        // The lookups suspend: the rehearsal or the live track may have changed meanwhile.
        guard self.isOn, self.deck.currentTrack?.id == live.id else { return }
        guard let plan = MixPoints.plan(
            outgoing: outgoingData.track, incoming: incomingData.track,
            outgoingRate: 1, outgoingPosition: 0, settings: self.settings.settings
        ) else {
            self.logger.info("No transition for \(live.title, privacy: .public) → \(incoming.title, privacy: .public)")
            self.finish(stopPlayback: endsAfterTail)
            return
        }
        self.stage = .pair(incoming: incoming, plan: plan)
        // By the mix-out Automix has eased the track back to its own tempo; the jump skips that.
        self.deck.setLiveRate(1)
        self.deck.seek(to: RehearsalPlan.leadInStart(plan))
        self.caption = RehearsalPlan.caption(
            index: index + 1, count: max(self.playlist.tracks.count - 1, 1),
            a: RehearsalPlan.Side(
                track: live, key: outgoingData.row?.camelotKey,
                bpm: outgoingData.track.grid?.localBPM(at: plan.outgoingStart) ?? outgoingData.row?.bpm
            ),
            b: RehearsalPlan.Side(
                track: incoming, key: incomingData.row?.camelotKey,
                bpm: incomingData.track.grid?.localBPM(at: plan.incomingStart) ?? incomingData.row?.bpm
            ),
            plan: plan, aGrid: outgoingData.track.grid
        )
    }

    /// The first pair's index, if there is no pair left from `current`.
    private func firstPairToStartOver(from current: Int) -> Int? {
        let markedOnly = self.playlist.rehearseMarkedOnly
        guard (markedOnly ? self.nextMarkedPair(from: current) : self.nextIndex(after: current)) == nil else { return nil }
        let first = markedOnly ? self.nextMarkedPair(from: 0) : 0
        return first == current ? nil : first
    }

    /// The Playlist's next track, unless it is an AUTO pick: a rehearsal ends with the Playlist the user made.
    private func nextIndex(after index: Int) -> Int? {
        guard index == self.playlist.currentIndex else {
            return index + 1 < self.playlist.tracks.count ? index + 1 : nil
        }
        guard let next = self.playlist.nextTrackIndex(), !self.playlist.autoTrackIDs.contains(self.playlist.tracks[next].id) else {
            return nil
        }
        return next
    }

    /// The first index from `index` whose incoming track (the one after it) is marked `.practise`.
    private func nextMarkedPair(from index: Int) -> Int? {
        let tracks = self.playlist.tracks
        guard index + 1 < tracks.count else { return nil }
        return (index ..< tracks.count - 1).first { self.playlist.pairMark(forIncoming: tracks[$0 + 1]) == .practise }
    }

    private func data(for track: Track, library: AutomixLibrary?, isLive: Bool) async -> (row: LibraryRow?, track: AutomixTrack) {
        let duration = track.duration > 0 ? track.duration : isLive ? self.deck.duration : 0
        guard let url = track.url, let library else { return (nil, .unknown(duration: duration)) }
        return await library.track(url: url, duration: duration)
    }

    /// Nothing left to rehearse: after a tail the set ends there; otherwise the track plays on.
    private func finish(stopPlayback: Bool) {
        if stopPlayback {
            self.deck.stop()
        }
        self.stop()
    }
}
