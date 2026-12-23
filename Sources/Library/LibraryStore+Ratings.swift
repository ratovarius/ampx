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
}
