import Combine
import Foundation
import Observation
import os

private let ratingLogger = Logger(subsystem: "com.ampx.macos", category: "Ratings")

/// Every track's stars, for the windows (track ratings spec § How it fits). A click shows at once, then goes to the
/// library row, or to `OutsideRatingStore` for a file no Library folder holds.
@MainActor
@Observable
final class TrackRatings {
    private struct Row: Equatable {
        let id: UUID
        var stars: Int
    }

    private struct Click {
        let number: Int
        let stars: Int
    }

    /// Called whenever a rating may look different.
    @ObservationIgnored var onChange: [() -> Void] = []

    /// Library rows by path key; nil until the library has been read.
    private var library: [String: Row]?
    private var outsideStars: [String: Int] = [:]
    /// Clicks on their way to a store.
    private var pending: [String: Click] = [:]

    @ObservationIgnored private let controller: LibraryController?
    @ObservationIgnored private let outside: OutsideRatingStore
    @ObservationIgnored private var keys: [URL: String] = [:]
    @ObservationIgnored private var clickCount = 0
    /// Finished library writes; a refresh that started before one is out of date.
    @ObservationIgnored private var writeCount = 0
    /// Files rated outside the library this session. A scan may already have read one when it was clicked.
    @ObservationIgnored private var ratedOutside: [String: URL] = [:]
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var follower: Task<Void, Never>?
    @ObservationIgnored private var stateSubscription: AnyCancellable?

    init(controller: LibraryController?, outside: OutsideRatingStore) {
        self.controller = controller
        self.outside = outside
        self.enqueue { ratings in
            ratings.outsideStars = await outside.all()
            ratings.notify()
        }
        self.stateSubscription = controller?.$state.sink { [weak self] state in
            if state == .ready {
                self?.follow()
            }
        }
    }

    // MARK: - For the windows

    /// 0 is unrated.
    func stars(for url: URL?) -> Int {
        guard let url, url.isFileURL else { return 0 }
        let key = self.key(url)
        return self.pending[key]?.stars ?? self.library?[key]?.stars ?? self.outsideStars[key] ?? 0
    }

    /// False until the library has been read.
    func isInLibrary(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        return self.library?[self.key(url)] != nil
    }

    /// 0 clears the rating.
    func rate(_ stars: Int, urls: [URL]) {
        let files = Dictionary(urls.filter(\.isFileURL).map { (self.key($0), $0) }, uniquingKeysWith: { first, _ in first })
        guard !files.isEmpty else { return }
        self.clickCount += 1
        let click = Click(number: self.clickCount, stars: stars)
        for key in files.keys {
            self.pending[key] = click
        }
        self.notify()
        self.enqueue { await $0.store(click, files) }
    }

    /// Returns once every click is stored and in its file; library files are left to `LibraryEngine.stop()`.
    func finish() async {
        await self.lastWrite?.value
        await self.outside.flush()
    }

    /// One key per file, however its path is spelled.
    nonisolated static func pathKey(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping
    }

    // MARK: - Storing

    /// Runs `work` after everything queued before it, so the last click wins.
    private func enqueue(_ work: @escaping @MainActor (TrackRatings) async -> Void) {
        let previous = self.lastWrite
        self.lastWrite = Task {
            await previous?.value
            await work(self)
        }
    }

    private func store(_ click: Click, _ files: [String: URL]) async {
        let engine = await self.controller?.openedEngine()
        if let engine, self.library == nil {
            await self.refresh(engine)
        }
        let rows = files.keys.compactMap { key in self.library?[key].map { (key, $0.id) } }
        if let engine, !rows.isEmpty {
            let ids = Set(rows.map(\.1))
            do {
                try await engine.store.setRating(click.stars, rowIDs: ids)
                engine.tagWriter.requestRatingWrite(rowIDs: ids)
                for (key, _) in rows {
                    self.library?[key]?.stars = click.stars
                }
            } catch {
                ratingLogger.error("Storing a rating failed: \(error.localizedDescription, privacy: .public)")
            }
            self.writeCount += 1
        }
        for (key, url) in files where self.library?[key] == nil {
            await self.outside.set(click.stars, for: url)
            self.outsideStars[key] = click.stars == 0 ? nil : click.stars
            self.ratedOutside[key] = url
        }
        for key in files.keys where self.pending[key]?.number == click.number {
            self.pending[key] = nil
        }
        self.notify()
    }

    // MARK: - Following the library

    private func follow() {
        guard let engine = self.controller?.engine else { return }
        self.follower?.cancel()
        self.follower = Task { [weak self] in
            let versions = await engine.index.versions()
            await self?.refresh(engine)
            for await _ in versions {
                await self?.refresh(engine)
            }
        }
    }

    private func refresh(_ engine: LibraryEngine) async {
        while !Task.isCancelled {
            let writeCount = self.writeCount
            // The index says which files are in the library; the store has the ratings as of now.
            guard let rows = try? await engine.index.everyRow(), let ratings = try? await engine.store.ratings() else { return }
            let library = await Self.keyed(rows, ratings)
            guard writeCount == self.writeCount else { continue }
            guard library != self.library else { return }
            self.library = library
            self.notify()
            self.rateFilesThatJoined()
            return
        }
    }

    private func rateFilesThatJoined() {
        for (key, url) in self.ratedOutside {
            guard let row = self.library?[key] else { continue }
            self.ratedOutside[key] = nil
            let stars = self.outsideStars[key] ?? 0
            if row.stars != stars {
                self.rate(stars, urls: [url])
            }
        }
    }

    private nonisolated static func keyed(_ rows: [LibraryRow], _ ratings: [UUID: Int]) async -> [String: Row] {
        Dictionary(rows.map { (self.pathKey($0.url), Row(id: $0.id, stars: ratings[$0.id] ?? 0)) }, uniquingKeysWith: { first, _ in first })
    }

    private func key(_ url: URL) -> String {
        if let key = self.keys[url] {
            return key
        }
        let key = Self.pathKey(url)
        self.keys[url] = key
        return key
    }

    private func notify() {
        self.onChange.forEach { $0() }
    }
}
