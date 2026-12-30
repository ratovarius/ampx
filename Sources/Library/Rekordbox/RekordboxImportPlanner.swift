import Foundation

/// A root as the planner sees it: its resolved, NFC path and whether its volume folds case.
struct RekordboxRootPath: Sendable, Equatable {
    let id: UUID
    let path: String
    let caseSensitive: Bool
}

/// A row's key and the current value of every field a sync may write.
struct RekordboxRowSnapshot: Sendable, Equatable {
    let id: UUID
    let rootID: UUID
    let relativePath: String
    let fileSize: Int64
    let duration: Double
    let bpm: Double?
    let musicalKey: String?
    let analysisSource: AnalysisSource?
    let rating: Int
    let ratingSource: RatingSource?
    let rekordboxPlayCount: Int
    let label, remixer, composer, grouping, mix: String?
    var beatGrid: Data?
    var cues: Data?
    var rekordboxRating: Int?
    var rekordboxEntry: RekordboxEntry?
    var level: RekordboxLevel?
}

struct RekordboxLibrarySnapshot: Sendable {
    let roots: [RekordboxRootPath]
    let rows: [RekordboxRowSnapshot]
}

/// A row's full target state; the store writes all of it.
struct RekordboxRowValues: Sendable, Equatable {
    var bpm: Double?
    var musicalKey: String?
    var analysisSource: AnalysisSource?
    var rating: Int
    var ratingSource: RatingSource?
    var rekordboxPlayCount: Int
    var label, remixer, composer, grouping, mix: String?
    var beatGrid: Data?
    var cues: Data?
    /// The stars in this export; nil when it doesn't hold the row.
    var rekordboxRating: Int?
    var rekordboxEntry: RekordboxEntry?
    var level: RekordboxLevel?
}

struct RekordboxRowWrite: Sendable, Equatable {
    let rowID: UUID
    let rootID: UUID
    let values: RekordboxRowValues
    /// The row's rating when the plan was made: a rating clicked since then stays.
    var seenRating = 0
    var seenSource: RatingSource?
    /// False leaves the row's ratings as they are: rekordbox's database is read directly.
    var writesRatings = true
}

struct RekordboxSyncReport: Codable, Sendable, Equatable {
    struct Ambiguity: Codable, Sendable, Equatable {
        let path: String
        let candidates: [String]
    }

    struct RatingConflict: Codable, Sendable, Equatable {
        let path: String
        let library: Int
        let rekordbox: Int
    }

    var fileName = ""
    var matched = 0
    var updated = 0
    var droppedWithoutLocation = 0
    var unmatched: [String] = []
    var ambiguous: [Ambiguity] = []
    var ratingConflicts: [RatingConflict] = []
    var noLongerInRekordbox: [String] = []
}

struct RekordboxImportPlan: Sendable, Equatable {
    let writes: [RekordboxRowWrite]
    let report: RekordboxSyncReport
}

/// Matches rekordbox's collection against the library and decides what to write (rekordbox sync spec § `RekordboxImportPlanner`).
/// Matching goes by path first, then by the last exported location, then by size and duration, so a copy stored elsewhere never claims a
/// row before its own entry.
enum RekordboxImportPlanner {
    /// `sourceRootID` is the folder that holds the export; nil when rekordbox was read directly, which covers every folder.
    static func plan(
        _ collection: RekordboxCollection,
        fileName: String,
        sourceRootID: UUID?,
        library: RekordboxLibrarySnapshot,
        readsRatings: Bool = true
    ) -> RekordboxImportPlan {
        var report = RekordboxSyncReport(fileName: fileName, droppedWithoutLocation: collection.droppedWithoutLocation)
        let roots = Dictionary(uniqueKeysWithValues: library.roots.map { ($0.id, $0) })
        let rowsByID = Dictionary(uniqueKeysWithValues: library.rows.map { ($0.id, $0) })
        func fullPath(_ row: RekordboxRowSnapshot) -> String {
            (roots[row.rootID]?.path ?? "") + "/" + row.relativePath
        }

        // Pass 1: paths. A row claimed by two entries is ambiguous for both.
        let matcher = RekordboxPathMatcher(library)
        var pathClaims: [UUID: [Int]] = [:]
        var unresolved: [Int] = []
        for (index, track) in collection.tracks.enumerated() {
            if let rowID = matcher.rowID(for: track.path) {
                pathClaims[rowID, default: []].append(index)
            } else {
                unresolved.append(index)
            }
        }

        // A moved file, by the location its row was last exported with: writing tags changes the size.
        let byLocation = self.rowIDsByLocation(library.rows.filter { pathClaims[$0.id] == nil })
        unresolved.removeAll { index in
            guard let location = collection.tracks[index].entry?.location, let rowID = byLocation[location] else { return false }
            pathClaims[rowID, default: []].append(index)
            return true
        }

        // Pass 2: size + duration, only for unresolved entries and only against rows pass 1 left unclaimed.
        let bySize = Dictionary(grouping: library.rows.filter { pathClaims[$0.id] == nil }, by: \.fileSize)
        var fallbackClaims: [UUID: [Int]] = [:]
        var ambiguousIDs: Set<UUID> = []
        for index in unresolved {
            let track = collection.tracks[index]
            let candidates = track.size.flatMap { size in
                track.duration.map { duration in
                    (bySize[size] ?? []).filter { abs($0.duration - duration) <= 1 }
                }
            } ?? []
            switch candidates.count {
            case 0:
                report.unmatched.append(track.path)
            case 1:
                fallbackClaims[candidates[0].id, default: []].append(index)
            default:
                ambiguousIDs.formUnion(candidates.map(\.id))
                report.ambiguous.append(.init(path: track.path, candidates: candidates.map(fullPath).sorted()))
            }
        }

        var matchedRows: [(row: RekordboxRowSnapshot, track: RekordboxTrack)] = []
        for (rowID, claims) in pathClaims.merging(fallbackClaims, uniquingKeysWith: +) {
            guard let row = rowsByID[rowID] else { continue }
            if claims.count == 1 {
                matchedRows.append((row, collection.tracks[claims[0]]))
            } else {
                ambiguousIDs.insert(rowID)
                for index in claims {
                    report.ambiguous.append(.init(path: collection.tracks[index].path, candidates: [fullPath(row)]))
                }
            }
        }
        matchedRows.sort { $0.row.id.uuidString < $1.row.id.uuidString }
        report.matched = matchedRows.count

        var writes: [RekordboxRowWrite] = []
        for (row, track) in matchedRows {
            let values = self.target(row, track: track, readsRatings: readsRatings, conflicts: &report.ratingConflicts, path: fullPath(row))
            var current = self.current(row)
            guard values != current else { continue }
            var write = self.write(row, values)
            write.writesRatings = readsRatings
            writes.append(write)
            // Learning what rekordbox has changes nothing the user can see.
            current.rekordboxRating = values.rekordboxRating
            current.rekordboxEntry = values.rekordboxEntry
            current.level = values.level
            if values != current {
                report.updated += 1
            }
        }

        let matchedIDs = Set(matchedRows.map(\.row.id))
        let unmatchedRows = library.rows.filter {
            (sourceRootID == nil || $0.rootID == sourceRootID) && !matchedIDs.contains($0.id)
        }
        if readsRatings {
            writes += self.forgettingRatings(unmatchedRows.filter { !ambiguousIDs.contains($0.id) })
        }
        report.noLongerInRekordbox = unmatchedRows
            .filter { $0.analysisSource == .rekordbox }
            .map(fullPath)
            .sorted()
        return RekordboxImportPlan(writes: writes, report: report)
    }

    /// Tracks no longer in the export. The entry stays: it says the track was in rekordbox, so another export never makes it
    /// look new.
    private static func forgettingRatings(_ rows: [RekordboxRowSnapshot]) -> [RekordboxRowWrite] {
        rows.filter { $0.rekordboxRating != nil }.map { row in
            var values = self.current(row)
            values.rekordboxRating = nil
            return self.write(row, values)
        }
    }

    private static func rowIDsByLocation(_ rows: [RekordboxRowSnapshot]) -> [String: UUID] {
        Dictionary(
            rows.compactMap { row in row.rekordboxEntry.map { ($0.location, row.id) } }, uniquingKeysWith: { first, _ in first }
        )
    }

    // MARK: - Values

    private static func current(_ row: RekordboxRowSnapshot) -> RekordboxRowValues {
        RekordboxRowValues(
            bpm: row.bpm, musicalKey: row.musicalKey, analysisSource: row.analysisSource,
            rating: row.rating, ratingSource: row.ratingSource, rekordboxPlayCount: row.rekordboxPlayCount,
            label: row.label, remixer: row.remixer, composer: row.composer, grouping: row.grouping, mix: row.mix,
            beatGrid: row.beatGrid, cues: row.cues, rekordboxRating: row.rekordboxRating, rekordboxEntry: row.rekordboxEntry,
            level: row.level
        )
    }

    private static func write(_ row: RekordboxRowSnapshot, _ values: RekordboxRowValues) -> RekordboxRowWrite {
        RekordboxRowWrite(rowID: row.id, rootID: row.rootID, values: values, seenRating: row.rating, seenSource: row.ratingSource)
    }

    private static func target(
        _ row: RekordboxRowSnapshot,
        track: RekordboxTrack,
        readsRatings: Bool,
        conflicts: inout [RekordboxSyncReport.RatingConflict],
        path: String
    ) -> RekordboxRowValues {
        var values = self.current(row)
        if track.bpm != nil || track.tonality != nil {
            values.bpm = track.bpm ?? row.bpm
            values.musicalKey = track.tonality ?? row.musicalKey
            values.analysisSource = .rekordbox
        }
        if readsRatings, let rating = track.rating {
            switch RekordboxRatingPlanner.outcome(
                library: row.rating, source: row.ratingSource, lastSeen: row.rekordboxRating, rekordbox: rating
            ) {
            case .takeRekordbox:
                values.rating = rating
                values.ratingSource = .rekordbox
            case .keepLibrary(conflict: true):
                conflicts.append(.init(path: path, library: row.rating, rekordbox: rating))
            case .same, .keepLibrary:
                break
            }
            values.rekordboxRating = rating
        }
        values.rekordboxEntry = track.entry
        values.rekordboxPlayCount = track.playCount ?? row.rekordboxPlayCount
        values.label = track.label
        values.remixer = track.remixer
        values.composer = track.composer
        values.grouping = track.grouping
        values.mix = track.mix
        values.beatGrid = track.keepsBeatGrid ? row.beatGrid : self.encode(track.beatGrid)
        values.cues = track.cues.isEmpty ? nil : RekordboxCues.pack(track.cues)
        values.level = track.level ?? row.level
        return values
    }

    private static func encode(_ grid: [RekordboxBeat]) -> Data? {
        grid.isEmpty ? nil : RekordboxBeatGrid.pack(grid)
    }
}
