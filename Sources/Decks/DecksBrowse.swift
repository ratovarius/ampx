import Foundation

/// The BROWSE highlight over the Playlist: only the rotary selector moves it, as on the FLX4. Pure.
struct DecksBrowse: Equatable, Sendable {
    private(set) var highlighted: Int?

    mutating func move(_ delta: Int, count: Int) {
        guard count > 0 else {
            self.highlighted = nil
            return
        }
        self.highlighted = min(max((self.highlighted ?? 0) + delta, 0), count - 1)
    }

    mutating func playlistChanged(count: Int) {
        guard count > 0 else {
            self.highlighted = nil
            return
        }
        self.highlighted = min(self.highlighted ?? 0, count - 1)
    }
}
