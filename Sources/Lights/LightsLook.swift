/// The looks Lightkey holds, by their MIDI note (Lights spec § The MIDI contract).
enum LightsLook: UInt8, Sendable {
    /// Playing without a beat grid.
    case home = 61
    case groove, build, drop, breakdown
    /// Every second drop section.
    case dropB = 68

    init(_ kind: RekordboxPhraseKind) {
        self = switch kind {
        case .up: .build
        case .chorus: .drop
        case .down, .bridge: .breakdown
        case .intro, .verse, .outro, .other: .groove
        }
    }
}

/// What Lightkey plays over the look for a few beats.
enum LightsAccent: UInt8, Sendable {
    /// The end of a build that leads into a drop.
    case buildEnd = 69
    case fill = 70
}

/// What the lights show at one beat of a track.
struct LightsScene: Equatable, Sendable {
    let look: LightsLook
    var accent: LightsAccent?
    let isPsytrance: Bool

    /// The notes held for it.
    var notes: [UInt8] {
        [self.look.rawValue] + (self.accent.map { [$0.rawValue] } ?? []) + (self.isPsytrance ? [LightsNote.psytrance] : [])
    }

    private static let psytranceGenres = ["psy-trance", "psychedelic", "trance"]
    private static let buildEndBeats = 8

    /// `beat` counts from the grid's first beat, 0-based; rekordbox's phrases count from 1.
    init(deck: AutomixStatus.Deck, beat: Double) {
        self.isPsytrance = deck.genre.map { Self.psytranceGenres.contains($0.lowercased()) } ?? false
        let phrases = deck.phrases?.phrases ?? []
        let hasReached = { (start: Int) in Double(start - 1) <= beat + 1e-6 }
        guard deck.grid != nil, let index = phrases.lastIndex(where: { hasReached($0.beat) }) else {
            self.look = deck.grid == nil ? .home : .groove
            self.accent = nil
            return
        }
        let phrase = phrases[index]
        let drops = phrases[...index].count { $0.kind == .chorus }
        self.look = phrase.kind == .chorus && drops.isMultiple(of: 2) ? .dropB : LightsLook(phrase.kind)
        if phrase.kind == .up, let next = phrases[index...].first(where: { $0.kind != .up }), next.kind == .chorus,
           hasReached(next.beat - Self.buildEndBeats)
        {
            self.accent = .buildEnd
        } else {
            // The last section has no next one to end its fill.
            let hasEnded = deck.phrases.map { hasReached($0.endBeat) } ?? false
            self.accent = phrase.fillBeat.map(hasReached) == true && !hasEnded ? .fill : nil
        }
    }
}

enum LightsNote {
    /// Held in a pause: MH2's dots stop turning.
    static let paused: UInt8 = 73
    /// Held in a pause of Drop B, whose pattern shakes.
    static let pausedDropB: UInt8 = 74
    static let downbeat: UInt8 = 60
    static let mix: UInt8 = 66
    static let bassSwap: UInt8 = 67
    static let psytrance: UInt8 = 71
}
