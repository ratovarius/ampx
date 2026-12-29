import Foundation

/// What Automix reads from the library: a track's grid, phrases and class, and the continuation pool.
protocol AutomixLibrary: Sendable {
    /// `.unknown` when the file is not in the library or its row is unavailable.
    func track(url: URL, duration: Double) async -> (row: LibraryRow?, track: AutomixTrack)
    /// Every available row.
    func pool() async -> [LibraryRow]
    /// How the library's tracks sound, for the pick.
    func features() async -> MixFeatureSet
    /// Saves the bookmark of the row's library root, so the Playlist can restore a track picked from it.
    func registerRoot(of row: LibraryRow) async
}

/// `AutomixLibrary` over the library engine's index and store.
struct LibraryEngineAutomixLibrary: AutomixLibrary {
    let index: LibraryIndex
    let store: LibraryStore
    let bookmarkStore: SecurityScopedBookmarkStore?
    let mixFeatures: MixFeatureIndex?

    init(
        index: LibraryIndex,
        store: LibraryStore,
        bookmarkStore: SecurityScopedBookmarkStore? = nil,
        mixFeatures: MixFeatureIndex? = nil
    ) {
        self.index = index
        self.store = store
        self.bookmarkStore = bookmarkStore
        self.mixFeatures = mixFeatures
    }

    init(engine: LibraryEngine) {
        self.init(index: engine.index, store: engine.store, bookmarkStore: engine.bookmarkStore, mixFeatures: engine.mixFeatures)
    }

    func track(url: URL, duration: Double) async -> (row: LibraryRow?, track: AutomixTrack) {
        let length = duration > 0 ? duration : 0
        guard let row = try? await self.index.row(url: url) else {
            return (nil, .unknown(duration: length))
        }
        guard row.isAvailable else {
            return (nil, .unknown(duration: length, source: .missing))
        }
        let total = length > 0 ? length : row.duration
        let data = try? await self.store.mixData(rowID: row.id)
        let grid = data?.beatGrid.flatMap(RekordboxBeatGrid.unpack).flatMap {
            MixGrid(segments: $0, duration: total, shift: EncoderPadding.seconds(for: url))
        }
        let phrases = data?.phrases.flatMap(RekordboxAnalysisFile.unpack)
        let vocals = data?.vocals.flatMap(RekordboxSoundAnalysis.unpackVocals)
        return (row, AutomixTrack(duration: total, trackClass: row.trackClass, grid: grid, phrases: phrases, vocals: vocals))
    }

    /// How loud rekordbox plays the file; nil when it isn't in the library or has no level.
    func level(url: URL) async -> RekordboxLevel? {
        guard let row = try? await self.index.row(url: url) else { return nil }
        return try? await self.store.mixData(rowID: row.id)?.level
    }

    func pool() async -> [LibraryRow] {
        await ((try? self.index.everyRow()) ?? []).filter(\.isAvailable)
    }

    func features() async -> MixFeatureSet {
        await self.mixFeatures?.current() ?? .empty
    }

    func registerRoot(of row: LibraryRow) async {
        guard let bookmarkStore = self.bookmarkStore,
              let url = await (try? self.store.roots())?.first(where: { $0.id == row.rootID })?.url
        else { return }
        bookmarkStore.saveBookmark(for: url)
    }
}
