import Accelerate
import Foundation
import os
import SwiftData

/// What a suggestion is judged by (better mixes spec § Suggestions).
struct MixFeatures: Sendable {
    let sound: [Float]?
    let grid: MixGrid?
    let phrases: RekordboxPhraseAnalysis?
    let vocals: [VocalStretch]?
}

/// The library's features, with sounds made comparable: rekordbox's numbers differ widely in size, so each is scaled to
/// its mean and spread over all tracks.
struct MixFeatureSet: Sendable {
    static let empty = MixFeatureSet(tracks: [:])

    private let tracks: [UUID: MixFeatures]
    /// Of length 1.
    private let directions: [UUID: [Float]]

    init(tracks: [UUID: MixFeatures]) {
        self.tracks = tracks
        let sounds = tracks.compactMapValues(\.sound)
        guard let size = sounds.values.first?.count else {
            self.directions = [:]
            return
        }
        let count = Double(sounds.count)
        let means = (0 ..< size).map { index in sounds.values.reduce(0) { $0 + Double($1[index]) } / count }
        let spreads = (0 ..< size).map { index in
            (sounds.values.reduce(0) { $0 + pow(Double($1[index]) - means[index], 2) } / count).squareRoot()
        }
        self.directions = sounds.mapValues { sound in
            let scaled = sound.indices.map { spreads[$0] > 0 ? (Double(sound[$0]) - means[$0]) / spreads[$0] : 0 }
            let length = scaled.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return scaled.map { length > 0 ? Float($0 / length) : 0 }
        }
    }

    /// 1 for the same sound, −1 for the opposite; nil when either track has none.
    func closeness(_ a: UUID, _ b: UUID) -> Float? {
        guard let first = self.directions[a], let second = self.directions[b] else { return nil }
        return vDSP.dot(first, second)
    }

    /// Whether Automix would mix the two with both singing at once.
    func clashes(
        _ outgoing: LibraryRow,
        _ incoming: LibraryRow,
        outgoingRate: Double,
        position: Double,
        settings: AutomixSettings
    ) -> Bool {
        guard let a = self.track(outgoing), let b = self.track(incoming) else { return false }
        return MixPoints.plan(outgoing: a, incoming: b, outgoingRate: outgoingRate, outgoingPosition: position, settings: settings)?
            .vocals == .overlap
    }

    /// nil when it has no vocals.
    private func track(_ row: LibraryRow) -> AutomixTrack? {
        guard let features = self.tracks[row.id], let vocals = features.vocals, !vocals.isEmpty else { return nil }
        return AutomixTrack(
            duration: row.duration, trackClass: row.trackClass, grid: features.grid, phrases: features.phrases, vocals: vocals
        )
    }
}

/// Keeps the library's features in memory for the suggestions. Reads the store in contexts of its own, when the library
/// opens and after an import; an answer never waits for a reload.
actor MixFeatureIndex {
    private let load: @Sendable () async -> MixFeatureSet?
    private var set: MixFeatureSet?
    private var loading: Task<Void, Never>?
    private var isOutdated = false
    private var listener: Task<Void, Never>?
    private var subscribers: [UUID: AsyncStream<Void>.Continuation] = [:]

    init(container: ModelContainer, changes: AsyncStream<LibraryChange>) {
        self.init(changes: changes) { Self.read(container) }
    }

    /// `load` returns nil when it fails; the features stay as they were.
    init(changes: AsyncStream<LibraryChange>, load: @escaping @Sendable () async -> MixFeatureSet?) {
        self.load = load
        Task { await self.start(changes) }
    }

    private func start(_ changes: AsyncStream<LibraryChange>) {
        self.reload()
        self.listener = Task { [weak self] in
            for await case .mixDataChanged in changes {
                await self?.dataChanged()
            }
        }
    }

    func stop() {
        self.listener?.cancel()
        self.loading?.cancel()
        self.subscribers.values.forEach { $0.finish() }
        self.subscribers = [:]
    }

    func current() async -> MixFeatureSet {
        if self.set == nil {
            self.reload()
            await self.loading?.value
        }
        return self.set ?? .empty
    }

    /// An element each time a load ends: answers can differ from then on.
    func updates() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        self.subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    private func removeSubscriber(_ id: UUID) {
        self.subscribers[id] = nil
    }

    func matches(reference: LibraryRow, tempo: Double, rows: [LibraryRow], settings: AutomixSettings) async -> MixesWellResult {
        await MixesWell.matches(reference: reference, tempo: tempo, rows: rows, features: self.current(), settings: settings)
    }

    private func dataChanged() {
        // A running load may have read the store before the change.
        self.isOutdated = self.loading != nil
        self.reload()
    }

    private func reload() {
        guard self.loading == nil else { return }
        self.loading = Task(priority: .utility) { [load] in
            let set = await load()
            self.finishLoading(set)
        }
    }

    private func finishLoading(_ set: MixFeatureSet?) {
        self.set = set ?? self.set ?? .empty
        self.loading = nil
        if self.isOutdated {
            self.isOutdated = false
            self.reload()
        }
        self.subscribers.values.forEach { $0.yield() }
    }

    private static func read(_ container: ModelContainer) -> MixFeatureSet? {
        do {
            let tracks = try ModelContext(container).fetch(FetchDescriptor<LibraryTrack>(
                predicate: #Predicate { $0.beatGrid != nil || $0.sound != nil }
            ))
            return MixFeatureSet(tracks: Dictionary(uniqueKeysWithValues: tracks.map { track in
                (track.id, MixFeatures(
                    sound: track.sound.flatMap(RekordboxSoundAnalysis.unpackSound),
                    // Without the encoder's padding, which would mean opening every file: under 50 ms doesn't matter here.
                    grid: track.beatGrid.flatMap(RekordboxBeatGrid.unpack).flatMap { MixGrid(segments: $0, duration: track.duration) },
                    phrases: track.phrases.flatMap(RekordboxAnalysisFile.unpack),
                    vocals: track.vocals.flatMap(RekordboxSoundAnalysis.unpackVocals)
                ))
            }))
        } catch {
            Logger(subsystem: "com.ampx.macos", category: "MixFeatures")
                .error("Reading failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
