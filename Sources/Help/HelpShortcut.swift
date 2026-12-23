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

    private typealias Row = (keys: String, short: String, action: String)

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
        ("Space", "Play / pause", "Play or pause"),
        ("X", "Play", "Play, or start the track again"),
        ("C", "Pause", "Pause, or go on"),
        ("V", "Stop", "Stop"),
        ("Z", "Prev", "Previous track"),
        ("B", "Next", "Next track"),
        ("←", "−5 s", "Back 5 seconds"),
        ("→", "+5 s", "Forward 5 seconds"),
        ("↑", "Vol +", "Louder"),
        ("↓", "Vol −", "Quieter"),
        ("S", "Shuffle", "Shuffle on or off"),
        ("R", "Repeat", "Repeat on or off"),
        ("L", "Add", "Add files"),
        ("⇧L", "Folder", "Add a folder"),
        ("⌘T", "Clock", "Time played or time left"),
        ("⌘O", "Load", "Load a playlist"),
        ("⌘S", "Save", "Save the playlist"),
        ("⌘L", "Library", "Show or hide the Library"),
        ("⌘F", "Find", "Find in the Library"),
        ("⌘D", "Decks", "Open the Decks"),
        ("⌘W", "Close", "Close the window (closing the Player quits AmpX)"),
        ("⌘M", "Minimize", "Minimize"),
        ("⌥3", "Info", "Details of the track"),
        ("⌥⌘C", "Collapse", "Collapse or expand the window"),
        ("⇧⌘/", "Help", "Open Help"),
    ]

    private static let playlist: [Row] = [
        ("↩", "Play", "Play the selected track"),
        ("⌫", "Remove", "Remove the selected tracks from the Playlist"),
        ("↑", "Up", "Select the track above"),
        ("↓", "Down", "Select the track below"),
        ("⌘⌫", "Crop", "Keep only the selected tracks"),
        ("⇧⌘⌫", "Clear", "Clear the Playlist"),
        ("⌘A", "All", "Select all"),
        ("⌘I", "Invert", "Select the other tracks"),
        ("⌥↑", "Move up", "Move the selected tracks up"),
        ("⌥↓", "Move dn", "Move the selected tracks down"),
        ("⇧⌘1", "By title", "Sort by title"),
        ("⇧⌘2", "By file", "Sort by file name"),
        ("⇧⌘3", "By path", "Sort by path"),
        ("⌘R", "Reverse", "Reverse the order"),
        ("⇧⌘R", "Random", "Put the tracks in a random order"),
    ]

    private static let library: [Row] = [
        ("↩", "Play", "Replace the Playlist and play"),
        ("⌘↩", "Add", "Add to the Playlist"),
        ("⌘A", "All", "Select all"),
        ("↑", "Up", "Select the track above"),
        ("↓", "Down", "Select the track below"),
    ]

    private static let rehearsal: [Row] = [
        ("G", "Good", "Mark the transition as good"),
        ("R", "Redo", "Mark it to practise"),
        ("Z", "Prev", "Previous pair"),
        ("B", "Next", "Next pair"),
    ]

    private static let decks: [Row] = [
        ("Z", "Cue 1", "Deck 1: cue"),
        ("X", "Play 1", "Deck 1: play or pause"),
        ("A", "Slow 1", "Deck 1: slow down while held"),
        ("S", "Fast 1", "Deck 1: speed up while held"),
        ("Q", "Tmp−1", "Deck 1: tempo down"),
        ("W", "Tmp+1", "Deck 1: tempo up"),
        ("E", "Sync 1", "Deck 1: beat sync"),
        ("1", "Hot 1", "Deck 1: hot cue 1"),
        ("2", "Hot 1", "Deck 1: hot cue 2"),
        ("3", "Hot 1", "Deck 1: hot cue 3"),
        ("4", "Hot 1", "Deck 1: hot cue 4"),
        ("D", "Vol−1", "Deck 1: volume down"),
        ("F", "Vol+1", "Deck 1: volume up"),
        ("R", "Low−1", "Deck 1: bass down"),
        ("T", "Low+1", "Deck 1: bass up"),
        ("C", "Phones1", "Deck 1: listen in the headphones"),
        ("⇥", "Load 1", "Deck 1: load the chosen track"),
        ("M", "Cue 2", "Deck 2: cue"),
        (",", "Play 2", "Deck 2: play or pause"),
        ("K", "Slow 2", "Deck 2: slow down while held"),
        ("L", "Fast 2", "Deck 2: speed up while held"),
        ("O", "Tmp−2", "Deck 2: tempo down"),
        ("P", "Tmp+2", "Deck 2: tempo up"),
        ("I", "Sync 2", "Deck 2: beat sync"),
        ("7", "Hot 2", "Deck 2: hot cue 1"),
        ("8", "Hot 2", "Deck 2: hot cue 2"),
        ("9", "Hot 2", "Deck 2: hot cue 3"),
        ("0", "Hot 2", "Deck 2: hot cue 4"),
        ("H", "Vol−2", "Deck 2: volume down"),
        ("J", "Vol+2", "Deck 2: volume up"),
        ("Y", "Low−2", "Deck 2: bass down"),
        ("U", "Low+2", "Deck 2: bass up"),
        ("N", "Phones2", "Deck 2: listen in the headphones"),
        ("\\", "Load 2", "Deck 2: load the chosen track"),
        ("←", "Fader", "Crossfader to the left"),
        ("→", "Fader", "Crossfader to the right"),
        ("Space", "Centre the crossfader", "Centre the crossfader"),
        ("↑", "Browse", "Choose a track in the Playlist"),
        ("↓", "Browse", "Choose a track in the Playlist"),
        ("↩", "Load", "Load the track into the free deck"),
        ("⇧", "SHIFT", "The console’s SHIFT"),
        ("⌥", "Keys", "Show every control’s key while held"),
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
        [Self("`", 50), Self("1", 18), Self("2", 19), Self("3", 20), Self("4", 21), Self("5", 23), Self("6", 22), Self("7", 26),
         Self("8", 28), Self("9", 25), Self("0", 29), Self("-", 27), Self("=", 24), Self("⌫", 51, width: 1.5)],
        [Self("⇥", 48, width: 1.5), Self("Q", 12), Self("W", 13), Self("E", 14), Self("R", 15), Self("T", 17), Self("Y", 16),
         Self("U", 32), Self("I", 34), Self("O", 31), Self("P", 35), Self("[", 33), Self("]", 30), Self("\\", 42)],
        [Self("⇪", 57, width: 1.8), Self("A", 0), Self("S", 1), Self("D", 2), Self("F", 3), Self("G", 5), Self("H", 4), Self("J", 38),
         Self("K", 40), Self("L", 37), Self(";", 41), Self("'", 39), Self("↩", 36, width: 1.8)],
        [Self("⇧", 56, width: 2.3), Self("Z", 6), Self("X", 7), Self("C", 8), Self("V", 9), Self("B", 11), Self("N", 45), Self("M", 46),
         Self(",", 43), Self(".", 47), Self("/", 44), Self("⇧", 60, width: 2.3)],
        [Self("fn", 63), Self("⌃", 59), Self("⌥", 58), Self("⌘", 55, width: 1.3), Self("Space", 49, width: 5.2),
         Self("⌘", 54, width: 1.3), Self("⌥", 61), Self("←", 123), Self("↑", 126), Self("↓", 125), Self("→", 124)],
    ]
}
