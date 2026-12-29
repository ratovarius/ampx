import Foundation

/// What rekordbox knows about a file it has open: title, key, genre, beats and sections. Read only.
actor RekordboxTrackLookup {
    enum Failure: Error {
        /// AmpX may not read rekordbox's folder.
        case noFolder
        /// This build has no key, or the database can't be read.
        case noDatabase
    }

    private let folder: @Sendable () -> URL?
    private let database: @Sendable (URL) -> RekordboxDatabase?
    /// By NFC path.
    private var tracks: [String: RekordboxDatabaseDetails] = [:]

    init(folder: @escaping @Sendable () -> URL?, database: @escaping @Sendable (URL) -> RekordboxDatabase?) {
        self.folder = folder
        self.database = database
    }

    /// Always a deck. `grid` is nil when rekordbox has no beats for the file, or doesn't know it.
    func deck(path: String, url: URL, duration: Double) throws(Failure) -> AutomixStatus.Deck {
        guard let folder = self.folder() else { throw .noFolder }
        let isScoped = folder.startAccessingSecurityScopedResource()
        defer {
            if isScoped {
                folder.stopAccessingSecurityScopedResource()
            }
        }
        if let known = self.tracks[path], let analysis = Self.analysis(known, folder), !analysis.beats.isEmpty {
            return Self.deck(known, analysis, url: url, duration: duration)
        }
        // New in rekordbox, or perhaps analysed since the last read.
        guard let read = try? self.database(folder)?.readTracks() else { throw .noDatabase }
        self.tracks = Dictionary(read.map { ($0.path.precomposedStringWithCanonicalMapping, $0) }) { _, last in last }
        let track = self.tracks[path]
        return Self.deck(track, track.flatMap { Self.analysis($0, folder) }, url: url, duration: duration)
    }

    private static func analysis(
        _ track: RekordboxDatabaseDetails, _ folder: URL
    ) -> (beats: [RekordboxBeat], phrases: RekordboxPhraseAnalysis?)? {
        guard let path = track.analysisPath else { return nil }
        let file = folder.appendingPathComponent("share", isDirectory: true).appendingPathComponent(path)
        guard let beats = (try? Data(contentsOf: file)).flatMap(RekordboxAnalysisFile.beatGrid(dat:)) else { return nil }
        let sections = try? Data(contentsOf: file.deletingPathExtension().appendingPathExtension("EXT"))
        return (beats, sections.flatMap(RekordboxAnalysisFile.phrases(ext:)))
    }

    private static func deck(
        _ track: RekordboxDatabaseDetails?, _ analysis: (beats: [RekordboxBeat], phrases: RekordboxPhraseAnalysis?)?,
        url: URL, duration: Double
    ) -> AutomixStatus.Deck {
        let grid = analysis.flatMap { MixGrid(segments: $0.beats, duration: duration, shift: EncoderPadding.seconds(for: url)) }
        let title = track?.title ?? url.deletingPathExtension().lastPathComponent
        let artist = track?.artist ?? ""
        return AutomixStatus.Deck(
            trackID: UUID(), url: url, title: artist.isEmpty ? title : "\(artist) - \(title)",
            bpm: track?.bpm ?? grid?.localBPM(at: 0), camelot: track?.tonality.flatMap(CamelotKey.from(musicalKey:)),
            grid: grid, duration: duration, phrases: analysis?.phrases, genre: track?.genre
        )
    }
}
