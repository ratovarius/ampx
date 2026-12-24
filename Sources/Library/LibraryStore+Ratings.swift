import Foundation
import SwiftData

struct RatingWriteRow: Sendable, Equatable {
    let rowID: UUID
    let url: URL?
    let rating: Int
}

/// Star ratings (track ratings spec § How it fits).
extension LibraryStore {
    /// Rows that no longer exist are skipped.
    func setRating(_ stars: Int, rowIDs: Set<UUID>) throws {
        let rating = min(5, max(0, stars))
        try self.commit(nil) {
            var roots: [UUID] = []
            for row in try self.modelContext.fetch(FetchDescriptor<LibraryTrack>(predicate: #Predicate { rowIDs.contains($0.id) })) {
                row.rating = rating
                row.ratingSource = .user
                if !roots.contains(row.rootID) {
                    roots.append(row.rootID)
                }
            }
            return roots.map { .rowsChanged(rootID: $0) }
        }
    }

    /// Stars of every rated row.
    func ratings() throws -> [UUID: Int] {
        let rated = try self.modelContext.fetch(FetchDescriptor<LibraryTrack>(predicate: #Predicate { $0.rating > 0 }))
        return Dictionary(uniqueKeysWithValues: rated.map { ($0.id, $0.rating) })
    }

    /// Tracks whose stars rekordbox does not have yet, by path: new ones from 3 stars, and those rated in AmpX since its
    /// latest export. Not one removed from rekordbox, nor stars that only came from the file's tag.
    /// nil when the root has no export, or it was not read yet.
    func rekordboxPending(rootID: UUID) throws -> [RekordboxExportTrack]? {
        guard let root = try self.roots().first(where: { $0.id == rootID }),
              let source = try self.rekordboxSources().first(where: { $0.rootID == rootID }), source.isShown, source.stamp != nil
        else { return nil }
        let rows = try self.modelContext.fetch(FetchDescriptor<LibraryTrack>(predicate: #Predicate {
            $0.rootID == rootID && !$0.isMissing
        }))
        return rows.compactMap { row -> RekordboxExportTrack? in
            let isWaiting = if row.rekordboxEntry == nil {
                row.rating >= 3
            } else {
                row.rekordboxRating != nil && row.rekordboxRating != row.rating && row.ratingSource != .fileTag
            }
            guard isWaiting else { return nil }
            return RekordboxExportTrack(
                path: root.url.appendingPathComponent(row.relativePath).path, title: row.title, artist: row.artist,
                album: row.album.isEmpty ? nil : row.album, genre: row.genre, trackNumber: row.trackNumber,
                duration: row.duration, size: row.fileSize, rating: row.rating,
                entry: row.rekordboxEntry.flatMap { try? JSONDecoder().decode(RekordboxEntry.self, from: $0) }
            )
        }
        .sorted { $0.path < $1.path }
    }

    /// Where to write each row's stars. `url` is nil while the file is missing or its root is unavailable.
    func ratingWriteRows(rowIDs: Set<UUID>) throws -> [RatingWriteRow] {
        let roots = try Dictionary(self.roots().filter(\.isAvailable).map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })
        return try self.modelContext.fetch(FetchDescriptor<LibraryTrack>(predicate: #Predicate { rowIDs.contains($0.id) }))
            .map { track in
                let root = track.isMissing ? nil : roots[track.rootID]
                return RatingWriteRow(rowID: track.id, url: root?.appendingPathComponent(track.relativePath), rating: track.rating)
            }
    }
}
