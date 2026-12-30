import Foundation

/// How a candidate's Camelot key sits against the reference's.
enum KeyRelation: Equatable, Sendable {
    case same, plusOne, minusOne, relative

    /// Ranking order: same, then ±1 (tied), then relative.
    var rank: Int {
        switch self {
        case .same: 0
        case .plusOne, .minusOne: 1
        case .relative: 2
        }
    }

    var tag: String {
        switch self {
        case .same: "SAME KEY"
        case .plusOne: "+1"
        case .minusOne: "−1"
        case .relative: "REL"
        }
    }
}

/// `half`: the candidate runs at half the reference tempo; `double`: at twice it.
enum TempoOctave: Equatable, Sendable {
    case normal, half, double
}

struct MixesWellMatch: Equatable, Sendable {
    let row: LibraryRow
    let key: KeyRelation
    let octave: TempoOctave
    /// The candidate's BPM (×2 for half, ÷2 for double) against the reference tempo, in percent.
    let bpmDeltaPercent: Double
    /// Automix can't mix the two without both singing at once.
    var vocalsClash = false

    static let vocalsTag = "VOCALS"

    var tags: [String] {
        var tags = [self.key.tag, Self.tempoTag(self.bpmDeltaPercent)]
        switch self.octave {
        case .normal: break
        case .half: tags.append("½×")
        case .double: tags.append("2×")
        }
        if self.row.trackClass == .changing {
            tags.append("VAR")
        }
        if self.vocalsClash {
            tags.append(Self.vocalsTag)
        }
        return tags
    }

    private static func tempoTag(_ delta: Double) -> String {
        let rounded = Int(delta.rounded())
        if rounded == 0 {
            return "±0%"
        }
        return rounded > 0 ? "+\(rounded)%" : "−\(-rounded)%"
    }
}

struct MixesWellResult: Equatable, Sendable {
    let matches: [MixesWellMatch]
    /// Half- or double-tempo matches: a change of chapter, not a normal next track.
    let chapter: [MixesWellMatch]
}

/// Tracks that mix well with a reference (DJ mode spec Revision 2 § MIXES WELL), and the pick that continues a set
/// when the Playlist runs out. Pure: callers pass rows and the tempo to match.
enum MixesWell {
    static let tempoWindow = 0.06

    static func keyRelation(_ reference: String, _ candidate: String) -> KeyRelation? {
        guard let (number, letter) = self.parse(reference), let (other, otherLetter) = self.parse(candidate) else { return nil }
        if letter == otherLetter {
            switch (other - number + 12) % 12 {
            case 0: return .same
            case 1: return .plusOne
            case 11: return .minusOne
            default: return nil
            }
        }
        return number == other ? .relative : nil
    }

    /// The closest sound first, then tracks without sound (better mixes spec § Order by sound). Other versions of the
    /// reference's song are left out.
    static func matches(
        reference: LibraryRow,
        tempo: Double,
        rows: [LibraryRow],
        features: MixFeatureSet = .empty,
        settings: AutomixSettings = AutomixSettings()
    ) -> MixesWellResult {
        guard tempo > 0, let referenceKey = reference.camelotKey else { return MixesWellResult(matches: [], chapter: []) }
        var matches: [MixesWellMatch] = []
        var chapter: [MixesWellMatch] = []
        // A library has thousands of rows but at most 24 keys.
        var relations: [String: KeyRelation?] = [:]
        func relation(to camelot: String) -> KeyRelation? {
            if let known = relations[camelot] {
                return known
            }
            let relation = self.keyRelation(referenceKey, camelot)
            relations[camelot] = .some(relation)
            return relation
        }
        let song = SongIdentity(title: reference.title, artist: reference.artist)
        for row in rows {
            guard let key = row.camelotKey.flatMap(relation), let bpm = row.bpm, bpm > 0,
                  row.id != reference.id, row.isAvailable, !row.isSet
            else { continue }
            for (octave, factor) in [(TempoOctave.normal, 1.0), (.half, 2.0), (.double, 0.5)] {
                let delta = (bpm * factor - tempo) / tempo
                guard abs(delta) <= self.tempoWindow else { continue }
                // Last: few rows get here.
                guard !song.isSameSong(title: row.title, artist: row.artist) else { break }
                var match = MixesWellMatch(row: row, key: key, octave: octave, bpmDeltaPercent: delta * 100)
                // From the start of the track, so the list doesn't change while it plays.
                match.vocalsClash = features.clashes(
                    reference, row, outgoingRate: reference.bpm.map { $0 > 0 ? tempo / $0 : 1 } ?? 1, position: 0, settings: settings
                )
                if octave == .normal {
                    matches.append(match)
                } else {
                    chapter.append(match)
                }
                break
            }
        }
        func ranked(_ matches: [MixesWellMatch]) -> [MixesWellMatch] {
            self.ranked(matches) { features.closeness(reference.id, $0) }
        }
        return MixesWellResult(matches: ranked(matches), chapter: ranked(chapter))
    }

    /// The next AUTO track: same genre and compatible key, else compatible key, else any within the tempo window; in each
    /// the closest sound, then the closest tempo (better mixes spec § AUTO-ADD). The first whose vocals don't clash
    /// wins, or the very first when all do. With nothing in the window, the closest tempo. Never another version of the
    /// reference's song.
    static func nextPick(
        reference: LibraryRow,
        tempo: Double,
        pool: [LibraryRow],
        excluded: Set<UUID>,
        features: MixFeatureSet = .empty,
        clashes: (LibraryRow) -> Bool = { _ in false }
    ) -> LibraryRow? {
        let song = SongIdentity(title: reference.title, artist: reference.artist)
        let eligible = self.closest(pool.filter {
            $0.id != reference.id && !excluded.contains($0.id) && $0.isAvailable
                && [.steady, .drifting].contains($0.trackClass)
                && !song.isSameSong(title: $0.title, artist: $0.artist)
        }, to: tempo)
        let compatible = Set(self.matches(reference: reference, tempo: tempo, rows: eligible).matches.map(\.row.id))
        func group(_ row: LibraryRow) -> Int {
            guard compatible.contains(row.id) else { return 2 }
            guard let genre = reference.genre, !genre.isEmpty else { return 1 }
            return row.genre?.caseInsensitiveCompare(genre) == .orderedSame ? 0 : 1
        }
        let within = eligible.filter { row in row.bpm.map { abs($0 - tempo) <= tempo * self.tempoWindow } ?? false }
        // Stable: the closest tempo first among the same or no sound.
        let alike = within.map { ($0, features.closeness(reference.id, $0.id) ?? -.infinity) }.sorted { $0.1 > $1.1 }.map(\.0)
        let groups = Dictionary(grouping: alike, by: group)
        let candidates = (0 ... 2).flatMap { groups[$0] ?? [] }
        return candidates.first { !clashes($0) } ?? candidates.first ?? eligible.first
    }

    /// Rows with a tempo, closest to `tempo` first.
    private static func closest(_ rows: [LibraryRow], to tempo: Double) -> [LibraryRow] {
        rows.compactMap { row in row.bpm.flatMap { $0 > 0 ? (row: row, distance: abs($0 - tempo)) : nil } }
            .sorted { ($0.distance, $0.row.title) < ($1.distance, $1.row.title) }
            .map(\.row)
    }

    /// The closest sound first and those without one last; then by key, tempo and title.
    private static func ranked(_ matches: [MixesWellMatch], closeness: (UUID) -> Float?) -> [MixesWellMatch] {
        // Sorts small keys: moving whole rows around takes most of the time.
        let keys = matches.enumerated().map { index, match in
            (
                index: index,
                closeness: closeness(match.row.id) ?? -.infinity,
                key: match.key.rank,
                tempo: abs(match.bpmDeltaPercent),
                title: match.row.title
            )
        }
        return keys.sorted { lhs, rhs in
            if lhs.closeness != rhs.closeness {
                return lhs.closeness > rhs.closeness
            }
            if lhs.key != rhs.key {
                return lhs.key < rhs.key
            }
            return (lhs.tempo, lhs.title) < (rhs.tempo, rhs.title)
        }.map { matches[$0.index] }
    }

    /// `8A` → (8, "A"); numbers 1…12, letters A or B.
    private static func parse(_ code: String) -> (Int, Character)? {
        guard let letter = code.last, letter == "A" || letter == "B",
              let number = Int(code.dropLast()), (1 ... 12).contains(number)
        else { return nil }
        return (number, letter)
    }
}
