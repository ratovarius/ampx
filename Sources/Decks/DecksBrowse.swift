import Foundation

/// The BROWSE highlight over the Playlist: the rotary selector moves it, LOAD takes it and moves on. Pure.
struct DecksBrowse: Equatable, Sendable {
    private(set) var highlighted: Int?

    mutating func move(_ delta: Int, count: Int) {
        guard count > 0 else {
            self.highlighted = nil
            return
        }
        self.highlighted = min(max((self.highlighted ?? 0) + delta, 0), count - 1)
    }

    mutating func takeForLoad(count: Int) -> Int? {
        guard count > 0, let row = self.highlighted.map({ min($0, count - 1) }) else { return nil }
        self.highlighted = min(row + 1, count - 1)
        return row
    }

    mutating func playlistChanged(count: Int) {
        guard count > 0 else {
            self.highlighted = nil
            return
        }
        self.highlighted = min(self.highlighted ?? 0, count - 1)
    }
}
