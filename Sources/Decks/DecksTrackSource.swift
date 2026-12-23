import Foundation

/// What a deck shows and uses about a track: tempo, key, beatgrid and rekordbox cues.
struct DeckTrackInfo: Equatable, Sendable {
    let bpm: Double?
    let camelotKey: String?
    let grid: MixGrid?
    let cues: [RekordboxCue]
}

/// Where the Practice Decks read track data; a seam for tests.
protocol DecksTrackSource: Sendable {
    func info(for track: Track) async -> DeckTrackInfo
}

/// Library rows first; a track outside the library falls back to its tags, with no grid and no cues.
struct LibraryDecksTrackSource: DecksTrackSource {
    let library: AutomixLibrary
    let store: LibraryStore

    init(library: AutomixLibrary, store: LibraryStore) {
        self.library = library
        self.store = store
    }

    init(engine: LibraryEngine) {
        self.init(library: LibraryEngineAutomixLibrary(engine: engine), store: engine.store)
    }

    func info(for track: Track) async -> DeckTrackInfo {
        guard let url = track.url else { return DeckTrackInfo(bpm: nil, camelotKey: nil, grid: nil, cues: []) }
        let (row, automixTrack) = await self.library.track(url: url, duration: track.duration)
        if let row {
            let cues = await (try? self.store.cues(rowID: row.id)).flatMap(\.self).flatMap(RekordboxCues.unpack) ?? []
            // The grid comes already moved.
            let padding = EncoderPadding.seconds(for: url)
            return DeckTrackInfo(
                bpm: row.bpm,
                camelotKey: row.camelotKey,
                grid: automixTrack.grid,
                cues: cues.map { $0.movedEarlier(by: padding) }
            )
        }
        return await TagDecksTrackSource().info(for: track)
    }
}

/// Tags only: tempo and key from the file, no grid and no cues. Used for tracks outside the library and
/// when no library is set up.
struct TagDecksTrackSource: DecksTrackSource {
    func info(for track: Track) async -> DeckTrackInfo {
        guard let url = track.url else { return DeckTrackInfo(bpm: nil, camelotKey: nil, grid: nil, cues: []) }
        let metadata = await TrackMetadataLoader.load(from: url)
        return DeckTrackInfo(bpm: metadata.bpm, camelotKey: metadata.musicalKey.flatMap(CamelotKey.from), grid: nil, cues: [])
    }
}
