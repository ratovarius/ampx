import AppKit

/// One key of AmpX's, with what it does. `HelpKeyboardTests` holds the table against the app.
struct HelpShortcut {
    enum Scope: CaseIterable {
        case anywhere, playlist, library, rehearsal, decks

        var title: String {
            switch self {
            case .anywhere: "ANYWHERE"
            case .playlist: "PLAYLIST"
            case .library: "LIBRARY"
            case .rehearsal: "REHEARSAL"
            case .decks: "DECKS"
            }
        }
    }

    let scope: Scope
    let modifiers: NSEvent.ModifierFlags
    let keyCode: UInt16
    /// The few letters that fit on the key.
    let short: String
    let action: String

    static let all = Self.table(.anywhere, Self.anywhere) + Self.table(.playlist, Self.playlist)
        + Self.table(.library, Self.library) + Self.table(.rehearsal, Self.rehearsal) + Self.table(.decks, Self.decks)

    /// The modifier a key is, on either side of the keyboard.
    static func modifier(_ keyCode: UInt16) -> NSEvent.ModifierFlags? {
        switch keyCode {
        case 58, 61: .option
        case 56, 60: .shift
        case 55, 54: .command
        default: nil
        }
    }

    static func symbols(_ modifiers: NSEvent.ModifierFlags) -> [String] {
        [(NSEvent.ModifierFlags.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].filter { modifiers.contains($0.0) }.map(\.1)
    }

    private struct Row {
        let keys: String
        let short: String
        let action: String

        init(_ keys: String, _ short: String, _ action: String) {
            self.keys = keys
            self.short = short
            self.action = action
        }
    }

    private static func table(_ scope: Scope, _ rows: [Row]) -> [HelpShortcut] {
        rows.compactMap { row in
            var modifiers: NSEvent.ModifierFlags = []
            var label = Substring(row.keys)
            while label.count > 1, let first = label.first, let modifier = self.modifiers[first] {
                modifiers.insert(modifier)
                label = label.dropFirst()
            }
            let key = HelpKeyboardKey.rows.joined().first { $0.label == label }
            return key.map {
                HelpShortcut(scope: scope, modifiers: modifiers, keyCode: $0.keyCode, short: row.short, action: row.action)
            }
        }
    }

    private static let modifiers: [Character: NSEvent.ModifierFlags] = ["⌥": .option, "⇧": .shift, "⌘": .command]

    private static let anywhere: [Row] = [
        Row("Space", "Play / pause", "Play or pause"),
        Row("X", "Play", "Play, or start the track again"),
        Row("C", "Pause", "Pause, or go on"),
        Row("V", "Stop", "Stop"),
        Row("Z", "Prev", "Previous track"),
        Row("B", "Next", "Next track"),
        Row("←", "−5 s", "Back 5 seconds"),
        Row("→", "+5 s", "Forward 5 seconds"),
        Row("↑", "Vol +", "Louder"),
        Row("↓", "Vol −", "Quieter"),
        Row("S", "Shuffle", "Shuffle on or off"),
        Row("R", "Repeat", "Repeat on or off"),
        Row("L", "Add", "Add files"),
        Row("⇧L", "Folder", "Add a folder"),
        Row("⌘T", "Clock", "Time played or time left"),
        Row("⌘O", "Load", "Load a playlist"),
        Row("⌘S", "Save", "Save the playlist"),
        Row("⌘L", "Library", "Show or hide the Library"),
        Row("⌘F", "Find", "Find in the Library"),
        Row("⌘D", "Decks", "Open the Decks"),
        Row("⌘W", "Close", "Close the window (closing the Player quits AmpX)"),
        Row("⌘M", "Minimize", "Minimize"),
        Row("⌥3", "Info", "Details of the track"),
        Row("⌥⌘C", "Collapse", "Collapse or expand the window"),
        Row("⇧⌘/", "Help", "Open Help"),
    ]

    private static let playlist: [Row] = [
        Row("↩", "Play", "Play the selected track"),
        Row("⌫", "Remove", "Remove the selected tracks from the Playlist"),
        Row("↑", "Up", "Select the track above"),
        Row("↓", "Down", "Select the track below"),
        Row("⌘⌫", "Crop", "Keep only the selected tracks"),
        Row("⇧⌘⌫", "Clear", "Clear the Playlist"),
        Row("⌘A", "All", "Select all"),
        Row("⌘I", "Invert", "Select the other tracks"),
        Row("⌥↑", "Move up", "Move the selected tracks up"),
        Row("⌥↓", "Move dn", "Move the selected tracks down"),
        Row("⇧⌘1", "By title", "Sort by title"),
        Row("⇧⌘2", "By file", "Sort by file name"),
        Row("⇧⌘3", "By path", "Sort by path"),
        Row("⌘R", "Reverse", "Reverse the order"),
        Row("⇧⌘R", "Random", "Put the tracks in a random order"),
    ]

    private static let library: [Row] = [
        Row("↩", "Play", "Replace the Playlist and play"),
        Row("⌘↩", "Add", "Add to the Playlist"),
        Row("⌘A", "All", "Select all"),
        Row("↑", "Up", "Select the track above"),
        Row("↓", "Down", "Select the track below"),
    ]

    private static let rehearsal: [Row] = [
        Row("G", "Good", "Mark the transition as good"),
        Row("R", "Redo", "Mark it to practise"),
        Row("Z", "Prev", "Previous pair"),
        Row("B", "Next", "Next pair"),
    ]

    private static let decks: [Row] = [
        Row("Z", "Cue 1", "Deck 1: cue"),
        Row("X", "Play 1", "Deck 1: play or pause"),
        Row("A", "Slow 1", "Deck 1: slow down while held"),
        Row("S", "Fast 1", "Deck 1: speed up while held"),
        Row("Q", "Tmp−1", "Deck 1: tempo down"),
        Row("W", "Tmp+1", "Deck 1: tempo up"),
        Row("E", "Sync 1", "Deck 1: beat sync"),
        Row("1", "Hot 1", "Deck 1: hot cue 1"),
        Row("2", "Hot 1", "Deck 1: hot cue 2"),
        Row("3", "Hot 1", "Deck 1: hot cue 3"),
        Row("4", "Hot 1", "Deck 1: hot cue 4"),
        Row("D", "Vol−1", "Deck 1: volume down"),
        Row("F", "Vol+1", "Deck 1: volume up"),
        Row("R", "Low−1", "Deck 1: bass down"),
        Row("T", "Low+1", "Deck 1: bass up"),
        Row("C", "Phones1", "Deck 1: listen in the headphones"),
        Row("⇥", "Load 1", "Deck 1: load the chosen track"),
        Row("M", "Cue 2", "Deck 2: cue"),
        Row(",", "Play 2", "Deck 2: play or pause"),
        Row("K", "Slow 2", "Deck 2: slow down while held"),
        Row("L", "Fast 2", "Deck 2: speed up while held"),
        Row("O", "Tmp−2", "Deck 2: tempo down"),
        Row("P", "Tmp+2", "Deck 2: tempo up"),
        Row("I", "Sync 2", "Deck 2: beat sync"),
        Row("7", "Hot 2", "Deck 2: hot cue 1"),
        Row("8", "Hot 2", "Deck 2: hot cue 2"),
        Row("9", "Hot 2", "Deck 2: hot cue 3"),
        Row("0", "Hot 2", "Deck 2: hot cue 4"),
        Row("H", "Vol−2", "Deck 2: volume down"),
        Row("J", "Vol+2", "Deck 2: volume up"),
        Row("Y", "Low−2", "Deck 2: bass down"),
        Row("U", "Low+2", "Deck 2: bass up"),
        Row("N", "Phones2", "Deck 2: listen in the headphones"),
        Row("\\", "Load 2", "Deck 2: load the chosen track"),
        Row("←", "Fader", "Crossfader to the left"),
        Row("→", "Fader", "Crossfader to the right"),
        Row("Space", "Centre the crossfader", "Centre the crossfader"),
        Row("↑", "Browse", "Choose a track in the Playlist"),
        Row("↓", "Browse", "Choose a track in the Playlist"),
        Row("↩", "Load", "Load the track into the free deck"),
        Row("⇧", "SHIFT", "The console’s SHIFT"),
        Row("⌥", "Keys", "Show every control’s key while held"),
    ]
}

/// A key of the drawn keyboard. Keys go by position, as AmpX reads them.
struct HelpKeyboardKey {
    let label: String
    let keyCode: UInt16
    /// In letter keys.
    let width: CGFloat

    private init(_ label: String, _ keyCode: UInt16, width: CGFloat = 1) {
        self.label = label
        self.keyCode = keyCode
        self.width = width
    }

    static let rows: [[HelpKeyboardKey]] = [
        [
            Self("`", 50),
            Self("1", 18),
            Self("2", 19),
            Self("3", 20),
            Self("4", 21),
            Self("5", 23),
            Self("6", 22),
            Self("7", 26),
            Self("8", 28),
            Self("9", 25),
            Self("0", 29),
            Self("-", 27),
            Self("=", 24),
            Self("⌫", 51, width: 1.5),
        ],
        [
            Self("⇥", 48, width: 1.5),
            Self("Q", 12),
            Self("W", 13),
            Self("E", 14),
            Self("R", 15),
            Self("T", 17),
            Self("Y", 16),
            Self("U", 32),
            Self("I", 34),
            Self("O", 31),
            Self("P", 35),
            Self("[", 33),
            Self("]", 30),
            Self("\\", 42),
        ],
        [
            Self("⇪", 57, width: 1.8),
            Self("A", 0),
            Self("S", 1),
            Self("D", 2),
            Self("F", 3),
            Self("G", 5),
            Self("H", 4),
            Self("J", 38),
            Self("K", 40),
            Self("L", 37),
            Self(";", 41),
            Self("'", 39),
            Self("↩", 36, width: 1.8),
        ],
        [
            Self("⇧", 56, width: 2.3),
            Self("Z", 6),
            Self("X", 7),
            Self("C", 8),
            Self("V", 9),
            Self("B", 11),
            Self("N", 45),
            Self("M", 46),
            Self(",", 43),
            Self(".", 47),
            Self("/", 44),
            Self("⇧", 60, width: 2.3),
        ],
        [
            Self("fn", 63),
            Self("⌃", 59),
            Self("⌥", 58),
            Self("⌘", 55, width: 1.3),
            Self("Space", 49, width: 5.2),
            Self("⌘", 54, width: 1.3),
            Self("⌥", 61),
            Self("←", 123),
            Self("↑", 126),
            Self("↓", 125),
            Self("→", 124),
        ],
    ]
}
