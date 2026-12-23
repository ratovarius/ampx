import Foundation
import SwiftData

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

    /// Where to write each row's stars: rows that are present, in available roots.
    func ratingWriteRows(rowIDs: Set<UUID>) throws -> [(rowID: UUID, url: URL, rating: Int)] {
        let roots = try Dictionary(self.roots().filter(\.isAvailable).map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })
        return try self.modelContext.fetch(FetchDescriptor<LibraryTrack>(predicate: #Predicate { rowIDs.contains($0.id) && !$0.isMissing }))
            .compactMap { track in
                roots[track.rootID].map { (track.id, $0.appendingPathComponent(track.relativePath), track.rating) }
            }
    }
}
