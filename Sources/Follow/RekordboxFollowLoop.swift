import AVFoundation
import os
import QuartzCore

private let followLogger = Logger(subsystem: "com.ampx.macos", category: "Follow")

/// rekordbox, as far as AmpX can see and hear it.
protocol RekordboxInput: Sendable {
    /// Nil when rekordbox isn't running.
    func version() async -> String?
    func openFiles() async throws -> [RekordboxOpenFile]
    /// The last 8 s, and the host time just after them. Starts listening if needed, and again when the output changed.
    func latest() async throws -> (samples: [Float], host: Double)?
    func stop() async
}

/// Turns rekordbox's open files and sound into a status, four times a second, off the main actor.
actor RekordboxFollowLoop {
    private static let interval = Duration.milliseconds(250)
    private static let maximumTracks = 4
    /// Sound older than this has stopped arriving.
    private static let staleAfter = 0.5
    private static let noSoundAfter = 10.0
    private static let noDataAfter = 5.0

    private struct File {
        let file: RekordboxOpenFile
        /// Kept when the track is dropped, so its id stays.
        var deck: AutomixStatus.Deck?
        var track: SoundTrack?
        /// Too long, or not readable.
        var isUnusable = false
    }

    private enum Reading {
        case track(AutomixStatus.Deck, SoundTrack)
        case unusable
        case failed(RekordboxTrackLookup.Failure)
        case cancelled
    }

    private let input: any RekordboxInput
    private let lookup: RekordboxTrackLookup

    private var version: String?
    /// In the order rekordbox opened them.
    private var files: [File] = []
    private var follower = TrackFollower()
    private var loading: Task<Void, Never>?
    private var nextCheck = -Double.infinity
    private var lookupProblem: RekordboxFollowStatus.Problem?
    /// The track followed last, and its look then.
    private var live: (deck: AutomixStatus.Deck, look: LightsLook)?
    /// For the files the window shows, which reads their waveform.
    private var shown: [UUID: RekordboxFileAccess] = [:]
    private var listeningSince: Double?
    private var hasHeard = false
    private var soundSince: Double?
    private var logged = "", loggedFailure = ""

    init(input: any RekordboxInput, lookup: RekordboxTrackLookup) {
        self.input = input
        self.lookup = lookup
    }

    var isLoading: Bool {
        self.loading != nil
    }

    var loadedPaths: [String] {
        self.files.filter { $0.track != nil }.map(\.file.path)
    }

    /// Until the task is cancelled. Then rekordbox isn't listened to any more.
    func run(_ publish: @MainActor (RekordboxFollowStatus) -> Void) async {
        let clock = ContinuousClock()
        var next = clock.now
        while !Task.isCancelled {
            await publish(self.step(at: CACurrentMediaTime()))
            next = max(next + Self.interval, clock.now)
            try? await Task.sleep(until: next, clock: clock)
        }
        await self.close()
    }

    func step(at host: Double) async -> RekordboxFollowStatus {
        if host >= self.nextCheck {
            self.nextCheck = host + 1
            await self.check()
        }
        guard let version = self.version else { return RekordboxFollowStatus(phase: .closed) }
        let sound = await self.sound(at: host)
        let state = self.follower.update(sound: sound.samples, host: sound.host)
        var status = self.status(state, at: sound.host)
        status.version = version
        self.log(status, state)
        return status
    }

    /// Nothing has arrived, or no more: that is silence.
    private func sound(at host: Double) async -> (samples: [Float], host: Double) {
        do {
            guard let latest = try await self.input.latest(), host - latest.host < Self.staleAfter else { return ([], host) }
            self.loggedFailure = ""
            return latest
        } catch {
            let failure = "\(error)"
            if failure != self.loggedFailure {
                self.loggedFailure = failure
                followLogger.error("No sound: \(failure, privacy: .public)")
            }
            return ([], host)
        }
    }

    private func close() async {
        self.loading?.cancel()
        await self.loading?.value
        self.version = nil
        self.files = []
        self.follower = TrackFollower()
        self.nextCheck = -.infinity
        self.lookupProblem = nil
        self.live = nil
        self.shown = [:]
        self.listeningSince = nil
        self.hasHeard = false
        self.soundSince = nil
        await self.input.stop()
    }

    /// Each change of phase, track, look or problem.
    private func log(_ status: RekordboxFollowStatus, _ state: TrackFollower.State) {
        let look = status.now.map { LightsScene(deck: $0, beat: $0.grid?.beat(at: status.fileTime) ?? 0).look }
        let shown = status.frozenLook ?? look
        let names = [shown.map { "\($0)" }, status.problem.map { "\($0)" }, status.now.map { String($0.trackID.uuidString.prefix(4)) }]
        let change = "\(status.phase) " + names.compactMap(\.self).joined(separator: " ")
        guard change != self.logged else { return }
        self.logged = change
        followLogger.notice("\(change, privacy: .public)")
        if case let .following(place) = state {
            followLogger.notice("at \(place.time, format: .fixed(precision: 2)) × \(place.rate) score \(place.score)")
        }
    }

    // MARK: - Files

    private func check() async {
        guard let version = await self.input.version() else {
            if self.version != nil {
                await self.close()
            }
            return
        }
        self.version = version
        if let open = try? await self.input.openFiles() {
            let known = Set(self.files.map(\.file.path)), paths = Set(open.map(\.path))
            self.files.removeAll { !paths.contains($0.file.path) }
            self.files += open.filter { !known.contains($0.path) }.map { File(file: $0) }
        }
        self.updateTracks()
    }

    /// The newest files, and always the live one.
    private var wanted: Set<String> {
        let usable = self.files.filter { !$0.isUnusable }
        let live = usable.first { $0.deck != nil && $0.deck?.trackID == self.live?.deck.trackID }?.file.path
        let others = usable.map(\.file.path).filter { $0 != live }
        return Set(others.suffix(Self.maximumTracks - (live == nil ? 0 : 1)) + [live].compactMap(\.self))
    }

    /// Drops the tracks that are no longer wanted and reads the next one that is, the newest first.
    private func updateTracks() {
        let wanted = self.wanted
        for index in self.files.indices where !wanted.contains(self.files[index].file.path) {
            self.files[index].track = nil
        }
        self.follower.setTracks(self.files.compactMap(\.track))
        guard self.loading == nil,
              let next = self.files.last(where: { $0.track == nil && wanted.contains($0.file.path) })
        else { return }
        let lookup = self.lookup
        self.loading = Task {
            let reading = await Self.read(next.file, deck: next.deck, lookup)
            self.finish(next.file.path, reading)
        }
    }

    private func finish(_ path: String, _ reading: Reading) {
        self.loading = nil
        guard let index = self.files.firstIndex(where: { $0.file.path == path }) else { return self.updateTracks() }
        switch reading {
        case let .track(deck, track):
            self.lookupProblem = nil
            self.files[index].deck = deck
            self.files[index].track = track
        case .unusable:
            self.files[index].isUnusable = true
        case let .failed(failure):
            // The next check tries again: access can be given at any time.
            self.lookupProblem = failure == .noFolder ? .noFolder : .noDatabase
            return
        case .cancelled:
            return
        }
        self.updateTracks()
    }

    @concurrent
    private static func read(
        _ file: RekordboxOpenFile, deck: AutomixStatus.Deck?, _ lookup: RekordboxTrackLookup
    ) async -> Reading {
        guard let access = RekordboxFileAccess(file), let audio = try? AVAudioFile(forReading: access.url) else { return .unusable }
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        guard duration > 0, duration <= SoundTrack.maximumDuration else { return .unusable }
        do {
            let deck = if let deck { deck } else { try await lookup.deck(path: file.path, url: access.url, duration: duration) }
            return try await .track(deck, SoundTrack(id: deck.trackID, samples: SoundTrack.samples(of: access.url)))
        } catch let failure as RekordboxTrackLookup.Failure {
            return .failed(failure)
        } catch {
            return error is CancellationError ? .cancelled : .unusable
        }
    }

    // MARK: - Status

    private func status(_ state: TrackFollower.State, at host: Double) -> RekordboxFollowStatus {
        var status = RekordboxFollowStatus(loaded: self.files.count, host: host)
        let place: TrackFollower.Place?
        switch state {
        case let .paused(last): (status.phase, place) = (.paused, last)
        case let .searching(last): (status.phase, place) = (.searching, last)
        case let .following(current):
            (status.phase, place) = (.following, current)
            if let deck = self.files.compactMap(\.deck).first(where: { $0.trackID == current.trackID }) {
                let beat = deck.grid?.beat(at: current.time) ?? 0
                self.live = (deck, LightsScene(deck: deck, beat: beat).look)
            }
        case let .holding(current): (status.phase, place) = (.holding, current)
        }
        if let place, let live = self.live, live.deck.trackID == place.trackID {
            status.now = live.deck
            status.fileTime = place.time
            status.rate = place.rate
            status.frozenLook = status.phase == .following ? nil : live.look
        }
        status.also = self.files.compactMap(\.deck).last { $0.trackID != status.now?.trackID }
        status.problem = self.problem(status, at: host)
        self.updateShown([status.now, status.also].compactMap(\.self?.trackID))
        return status
    }

    private func problem(_ status: RekordboxFollowStatus, at host: Double) -> RekordboxFollowStatus.Problem? {
        let listeningSince = self.listeningSince ?? host
        self.listeningSince = listeningSince
        let isSilent = status.phase == .paused
        self.hasHeard = self.hasHeard || !isSilent
        self.soundSince = isSilent ? nil : self.soundSince ?? host
        // Another track's, while one is followed.
        if status.now == nil, let problem = self.lookupProblem {
            return problem
        }
        if !self.hasHeard {
            return host - listeningSince >= Self.noSoundAfter ? .noSound : nil
        }
        if status.phase == .searching, status.now == nil {
            let hasNothing = self.loading == nil && self.files.allSatisfy { $0.track == nil }
            return hasNothing && host - (self.soundSince ?? host) >= Self.noDataAfter ? .noData : nil
        }
        return status.now.map { $0.grid == nil } == true ? .noData : nil
    }

    private func updateShown(_ ids: [UUID]) {
        self.shown = ids.reduce(into: [:]) { result, id in
            result[id] = self.shown[id] ?? self.files.first { $0.deck?.trackID == id }.flatMap { RekordboxFileAccess($0.file) }
        }
    }
}

/// Reads one of rekordbox's files while it lives, also where the sandbox has no access.
private final class RekordboxFileAccess: Sendable {
    let url: URL
    private let isScoped: Bool

    init?(_ file: RekordboxOpenFile) {
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: file.bookmark, options: .withoutImplicitStartAccessing, bookmarkDataIsStale: &isStale
        ) else { return nil }
        self.url = url
        self.isScoped = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if self.isScoped {
            self.url.stopAccessingSecurityScopedResource()
        }
    }
}
