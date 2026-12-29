import Foundation

/// What an export would hold, read from rekordbox's database and analysis files (direct sync spec).
actor RekordboxDirectCollection {
    private let folder: @Sendable () -> URL?
    private let database: @Sendable (URL) -> RekordboxDatabase
    /// By file path. A file that didn't decode is not kept: rekordbox may still be writing it.
    private var grids: [String: (stamp: RekordboxFileStamp, beats: [RekordboxBeat])] = [:]

    init(folder: @escaping @Sendable () -> URL?, database: @escaping @Sendable (URL) -> RekordboxDatabase) {
        self.folder = folder
        self.database = database
    }

    func read() throws -> RekordboxCollection {
        guard let folder = self.folder() else { throw RekordboxDatabaseError.cannotOpen("no folder") }
        let isScoped = folder.startAccessingSecurityScopedResource()
        defer {
            if isScoped {
                folder.stopAccessingSecurityScopedResource()
            }
        }
        let all = try self.database(folder).readTracks()
        // A streamed track has no file.
        let files = all.filter { $0.path.hasPrefix("/") }
        let share = folder.appendingPathComponent("share", isDirectory: true)
        return RekordboxCollection(
            productVersion: nil,
            tracks: files.map { self.track($0, grid: $0.analysisPath.flatMap { self.grid(share.appendingPathComponent($0)) }) },
            droppedWithoutLocation: all.count - files.count
        )
    }

    private func track(_ details: RekordboxDatabaseDetails, grid: [RekordboxBeat]?) -> RekordboxTrack {
        RekordboxTrack(
            path: RekordboxCollectionParser.standardized(details.path), size: details.size, duration: details.duration,
            bpm: details.bpm, tonality: details.tonality, rating: details.rating, playCount: details.playCount,
            label: details.label, remixer: details.remixer, composer: details.composer, grouping: details.grouping, mix: details.mix,
            beatGrid: grid ?? [], keepsBeatGrid: grid == nil, cues: details.cues,
            entry: RekordboxEntry(
                location: Self.location(details.path), title: details.title, artist: details.artist,
                trackNumber: details.trackNumber, discNumber: details.discNumber, playCount: details.playCount
            ),
            level: details.level
        )
    }

    private func grid(_ file: URL) -> [RekordboxBeat]? {
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let modifiedAt = values.contentModificationDate
        else { return nil }
        let stamp = RekordboxFileStamp(size: Int64(size), modifiedAt: modifiedAt)
        if let known = self.grids[file.path], known.stamp == stamp {
            return known.beats
        }
        guard let beats = (try? Data(contentsOf: file)).flatMap(RekordboxAnalysisFile.beatGrid(dat:)) else { return nil }
        self.grids[file.path] = (stamp, beats)
        return beats
    }

    private static let unescaped = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/:-()._!,+#@$=".utf8)

    /// As rekordbox writes it in an export, so a track's location is the same from both.
    static func location(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.utf8.reduce(into: "file://localhost") { location, byte in
            location += self.unescaped.contains(byte) ? String(UnicodeScalar(byte)) : String(format: "%%%02x", byte)
        }
    }
}
