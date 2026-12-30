import Foundation

struct RekordboxRatingRow: Sendable, Equatable {
    let id, rootID: UUID
    let relativePath: String
    let rating: Int
    let source: RatingSource?
    /// What rekordbox last had; nil when it isn't known to have the track.
    let lastSeen: Int?
    /// Where rekordbox last had it, as in its export.
    let location: String?
}

struct RekordboxRatingLibrary: Sendable {
    let roots: [RekordboxRootPath]
    let rows: [RekordboxRatingRow]
}

struct RekordboxRatingWrite: Sendable, Equatable {
    let rowID: UUID
    var rekordboxRating: Int?
    /// nil keeps the row's own stars.
    var rating: Int?
    /// The row when the plan was made: stars clicked since then stay.
    let seenRating: Int
    let seenSource: RatingSource?
}

struct RekordboxRatingPlan: Sendable, Equatable {
    var libraryWrites: [RekordboxRatingWrite] = []
    var databaseWrites: [RekordboxDatabaseRating] = []
    /// Paths, sorted: with stars for rekordbox, twice in rekordbox (left alone), and changed on both sides.
    var waiting: [String] = []
    var duplicates: [String] = []
    var conflicts: [String] = []

    /// The library's writes once the database has its own: rekordbox then has the stars written there.
    var afterWriting: [RekordboxRatingWrite] {
        let written = Dictionary(self.databaseWrites.map { ($0.rowID, $0.stars) }, uniquingKeysWith: { _, last in last })
        return self.libraryWrites.filter { written[$0.rowID] == nil } + written.map { rowID, stars in
            RekordboxRatingWrite(rowID: rowID, rekordboxRating: stars, seenRating: stars, seenSource: nil)
        }
    }
}

/// Compares the ratings in rekordbox's database with the library's (direct ratings spec § Rules).
enum RekordboxRatingPlanner {
    enum Outcome: Equatable {
        case same, takeRekordbox
        case keepLibrary(conflict: Bool)
    }

    /// The side that changed since they last agreed wins; AmpX does when both did. When it isn't known what rekordbox last
    /// had, stars in AmpX count as a change there, unless they came from rekordbox and it still has some. Stars from a file's
    /// tag never do.
    static func outcome(library: Int, source: RatingSource?, lastSeen: Int?, rekordbox: Int) -> Outcome {
        guard library != rekordbox else { return .same }
        if source == .fileTag {
            return rekordbox == lastSeen ?? 0 ? .keepLibrary(conflict: false) : .takeRekordbox
        }
        let agreed = lastSeen ?? (source == .rekordbox && rekordbox > 0 ? library : 0)
        return library == agreed ? .takeRekordbox : .keepLibrary(conflict: rekordbox != agreed)
    }

    static func plan(_ tracks: [RekordboxDatabaseTrack], library: RekordboxRatingLibrary) -> RekordboxRatingPlan {
        let rootPaths = Dictionary(library.roots.map { ($0.id, $0.path) }, uniquingKeysWith: { first, _ in first })
        let claims = self.claims(tracks, library: library)
        var plan = RekordboxRatingPlan()
        for row in library.rows {
            let path = (rootPaths[row.rootID] ?? "") + "/" + row.relativePath
            var write = RekordboxRatingWrite(rowID: row.id, seenRating: row.rating, seenSource: row.source)
            guard let claimed = claims[row.id] else {
                if row.lastSeen != nil {
                    plan.libraryWrites.append(write)
                }
                continue
            }
            guard claimed.count == 1, let track = claimed.first else {
                plan.duplicates.append(path)
                continue
            }
            write.rekordboxRating = track.rating
            switch self.outcome(library: row.rating, source: row.source, lastSeen: row.lastSeen, rekordbox: track.rating) {
            case .same:
                break
            case .takeRekordbox:
                write.rating = track.rating
            case let .keepLibrary(conflict):
                guard row.source != .fileTag else { break }
                plan.databaseWrites.append(RekordboxDatabaseRating(trackID: track.id, rowID: row.id, stars: row.rating))
                plan.waiting.append(path)
                if conflict {
                    plan.conflicts.append(path)
                }
            }
            if write.rating != nil || row.lastSeen != track.rating {
                plan.libraryWrites.append(write)
            }
        }
        plan.waiting.sort()
        plan.duplicates.sort()
        plan.conflicts.sort()
        return plan
    }

    /// The rekordbox tracks for each row: by path, then, for rows still without one, by the last exported location.
    private static func claims(_ tracks: [RekordboxDatabaseTrack], library: RekordboxRatingLibrary) -> [UUID: [RekordboxDatabaseTrack]] {
        let matcher = RekordboxPathMatcher(roots: library.roots, rows: library.rows.map { ($0.id, $0.rootID, $0.relativePath) })
        var claims: [UUID: [RekordboxDatabaseTrack]] = [:]
        var unresolved: [String: [RekordboxDatabaseTrack]] = [:]
        for track in tracks {
            let path = RekordboxCollectionParser.standardized(track.path)
            if let rowID = matcher.rowID(for: path) {
                claims[rowID, default: []].append(track)
            } else {
                unresolved[path, default: []].append(track)
            }
        }
        for row in library.rows where claims[row.id] == nil {
            guard let path = row.location.flatMap(RekordboxCollectionParser.path(fromLocation:)) else { continue }
            claims[row.id] = unresolved.removeValue(forKey: path)
        }
        return claims
    }
}
