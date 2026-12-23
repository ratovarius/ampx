import Carbon.HIToolbox

/// What a key does on the console. Steps repeat while the key is held; the rest act once per press.
enum DecksKeyAction: Equatable, Sendable {
    case cue(Int), play(Int)
    /// Bend while held, as a rate fraction (−0.03 = 3% slower).
    case jog(Int, Double)
    /// TEMPO in percent points per press or repeat.
    case tempoStep(Int, Double)
    case sync(Int)
    case hotCue(Int, Int)
    case faderStep(Int, Double)
    case lowStep(Int, Double)
    case headphonesCue(Int)
    case load(Int)
    case crossfader(Double)
    case crossfaderCentre
    case browse(Int)
    case loadIdle

    /// Holding the key repeats the action.
    var repeats: Bool {
        switch self {
        case .tempoStep, .faderStep, .lowStep, .crossfader, .browse: true
        default: false
        }
    }
}

/// The DECKS keyboard by physical key (ANSI key codes), so positions match the controller on any layout
/// (Practice Decks plan Task 10). Shift is the console's SHIFT.
enum DecksKeyMap {
    struct Binding: Sendable {
        let keyCode: UInt16
        let label: String
        let action: DecksKeyAction
    }

    static let bindings: [Binding] = {
        var bindings: [Binding] = []
        func bind(_ code: Int, _ label: String, _ action: DecksKeyAction) {
            bindings.append(Binding(keyCode: UInt16(code), label: label, action: action))
        }
        let decks: [[(Int, String)]] = [
            // cue, play, jog −, jog +, tempo −, tempo +, sync, fader −, fader +, headphones cue, load, low −, low +
            [(kVK_ANSI_Z, "Z"), (kVK_ANSI_X, "X"), (kVK_ANSI_A, "A"), (kVK_ANSI_S, "S"), (kVK_ANSI_Q, "Q"), (kVK_ANSI_W, "W"),
             (kVK_ANSI_E, "E"), (kVK_ANSI_D, "D"), (kVK_ANSI_F, "F"), (kVK_ANSI_C, "C"), (kVK_Tab, "⇥"),
             (kVK_ANSI_R, "R"), (kVK_ANSI_T, "T")],
            [(kVK_ANSI_M, "M"), (kVK_ANSI_Comma, ","), (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"), (kVK_ANSI_O, "O"), (kVK_ANSI_P, "P"),
             (kVK_ANSI_I, "I"), (kVK_ANSI_H, "H"), (kVK_ANSI_J, "J"), (kVK_ANSI_N, "N"), (kVK_ANSI_Backslash, "\\"),
             (kVK_ANSI_Y, "Y"), (kVK_ANSI_U, "U")],
        ]
        let pads: [[(Int, String)]] = [
            [(kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"), (kVK_ANSI_4, "4")],
            [(kVK_ANSI_7, "7"), (kVK_ANSI_8, "8"), (kVK_ANSI_9, "9"), (kVK_ANSI_0, "0")],
        ]
        for deck in 0 ..< 2 {
            let keys = decks[deck]
            bind(keys[0].0, keys[0].1, .cue(deck))
            bind(keys[1].0, keys[1].1, .play(deck))
            bind(keys[2].0, keys[2].1, .jog(deck, -0.03))
            bind(keys[3].0, keys[3].1, .jog(deck, 0.03))
            bind(keys[4].0, keys[4].1, .tempoStep(deck, -0.05))
            bind(keys[5].0, keys[5].1, .tempoStep(deck, 0.05))
            bind(keys[6].0, keys[6].1, .sync(deck))
            bind(keys[7].0, keys[7].1, .faderStep(deck, -0.05))
            bind(keys[8].0, keys[8].1, .faderStep(deck, 0.05))
            bind(keys[9].0, keys[9].1, .headphonesCue(deck))
            bind(keys[10].0, keys[10].1, .load(deck))
            bind(keys[11].0, keys[11].1, .lowStep(deck, -0.05))
            bind(keys[12].0, keys[12].1, .lowStep(deck, 0.05))
            for (index, key) in pads[deck].enumerated() {
                bind(key.0, key.1, .hotCue(deck, index + 1))
            }
        }
        bind(kVK_LeftArrow, "←", .crossfader(-0.05))
        bind(kVK_RightArrow, "→", .crossfader(0.05))
        bind(kVK_Space, "␣", .crossfaderCentre)
        bind(kVK_UpArrow, "↑", .browse(-1))
        bind(kVK_DownArrow, "↓", .browse(1))
        bind(kVK_Return, "↩", .loadIdle)
        return bindings
    }()

    static func action(keyCode: UInt16) -> DecksKeyAction? {
        self.bindings.first { $0.keyCode == keyCode }?.action
    }

    /// The key (or keys) shown on a control while ⌥ is held.
    static func label(for control: DecksControl) -> String? {
        let labels = self.bindings.filter { self.control(for: $0.action) == control }.map(\.label)
        return labels.isEmpty ? nil : labels.joined(separator: " ")
    }

    private static func control(for action: DecksKeyAction) -> DecksControl? {
        switch action {
        case let .cue(deck): .deck(deck, .cue)
        case let .play(deck): .deck(deck, .play)
        case let .jog(deck, _): .deck(deck, .jog)
        case let .tempoStep(deck, _): .deck(deck, .tempo)
        case let .sync(deck): .deck(deck, .sync)
        case let .hotCue(deck, pad): .deck(deck, .pad(pad))
        case let .faderStep(deck, _): .mixer(.fader(deck))
        case let .lowStep(deck, _): .mixer(.low(deck))
        case let .headphonesCue(deck): .mixer(.cue(deck))
        case let .load(deck): .mixer(.load(deck))
        case .crossfader, .crossfaderCentre: .mixer(.crossfader)
        case .browse, .loadIdle: .mixer(.browse)
        }
    }
}
