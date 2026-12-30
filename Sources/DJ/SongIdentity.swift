import Foundation

/// Which song a track is, whatever its version (between the Playlist and the Library spec § Same song).
struct SongIdentity: Sendable {
    /// The title's words without brackets, a leading artist or a trailing version; empty when nothing is left.
    private let song: String
    private let firstWord: String
    private let artist: String
    private let leadingWords: [String]

    private static let folding: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    private static let versionWords: Set = [
        "mix", "remix", "edit", "version", "rework", "bootleg", "dub", "remaster", "remastered",
    ]
    private static let noArtistWords: Set = [
        "the", "and", "feat", "various", "unknown", "artist", "artists", "original", "mix",
    ]

    init(title: String, artist: String) {
        var parts = Self.parts(Self.withoutBrackets(Self.folded(title)))
        while parts.count > 1, let last = parts.last, !Self.versionWords.isDisjoint(with: last) {
            parts.removeLast()
        }
        self.song = parts.last?.joined(separator: " ") ?? ""
        self.firstWord = parts.last?.first ?? ""
        self.artist = artist
        self.leadingWords = parts.dropLast().flatMap(\.self)
    }

    /// Computed only for the few tracks with the same title.
    private var artists: Set<String> {
        let names = Set(Self.words(Self.folded(self.artist)) + self.leadingWords).subtracting(Self.noArtistWords)
        let long = names.filter { $0.count > 2 }
        return long.isEmpty ? names : long
    }

    /// As `isSameSong(as:)`, without reading a title that lacks the song's first word.
    func isSameSong(title: String, artist: String) -> Bool {
        guard title.range(of: self.firstWord, options: Self.folding) != nil else { return false }
        return self.isSameSong(as: SongIdentity(title: title, artist: artist))
    }

    func isSameSong(as other: SongIdentity) -> Bool {
        guard !self.song.isEmpty, self.song == other.song else { return false }
        let artists = self.artists, others = other.artists
        return artists.isEmpty && others.isEmpty || !artists.isDisjoint(with: others)
    }

    private static func folded(_ text: String) -> String {
        // Folding is slow and most titles are ASCII.
        if text.utf8.allSatisfy({ $0 < 128 }) {
            return text.lowercased()
        }
        return text.folding(options: self.folding, locale: nil)
    }

    private static func withoutBrackets(_ text: String) -> String {
        var depth = 0
        var kept = ""
        for character in text {
            if "([".contains(character) {
                depth += 1
                kept.append(" ")
            } else if ")]".contains(character) {
                depth = max(0, depth - 1)
            } else if depth == 0 {
                kept.append(character)
            }
        }
        return kept
    }

    /// The words of each part between dashes that stand alone: `a - b`, not `a-b`.
    private static func parts(_ text: String) -> [[String]] {
        text.split(whereSeparator: \.isWhitespace)
            .split { ["-", "–", "—"].contains($0) }
            .map { $0.flatMap { self.words(String($0)) } }
            .filter { !$0.isEmpty }
    }

    private static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
