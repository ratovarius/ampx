/// The looks Lightkey holds, by their MIDI note (Lights spec § The MIDI contract).
enum LightsLook: UInt8, Sendable {
    /// Playing without a beat grid.
    case home = 61
    case groove, build, drop, breakdown

    init(_ kind: RekordboxPhraseKind) {
        self = switch kind {
        case .up: .build
        case .chorus: .drop
        case .down, .bridge: .breakdown
        case .intro, .verse, .outro, .other: .groove
        }
    }

    /// `beat` counts from the grid's first beat, 0-based; rekordbox's phrases count from 1.
    init(deck: AutomixStatus.Deck, beat: Double) {
        guard deck.grid != nil else {
            self = .home
            return
        }
        self = deck.phrases?.phrases.last { Double($0.beat - 1) <= beat + 1e-6 }.map { LightsLook($0.kind) } ?? .groove
    }
}

enum LightsNote {
    static let downbeat: UInt8 = 60
    static let mix: UInt8 = 66
    static let bassSwap: UInt8 = 67
}
