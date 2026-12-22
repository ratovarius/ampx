import Foundation

/// Canonical labels and shortcut policy for the macOS menu bar.
///
/// Kept as plain data so tests can lock the structure without spinning up SwiftUI `Commands`.
enum AmpXMenuCatalog {
    enum FileItem: String, CaseIterable {
        case addFiles = "Add Files…"
        case addFolder = "Add Folder…"
        case addLibraryFolder = "Add Library Folder…"
        case loadPlaylist = "Load Playlist…"
        case savePlaylist = "Save Playlist…"
        case exportForRekordbox = "Export Playlist for rekordbox…"
    }

    enum PlaybackItem: String, CaseIterable {
        case playPause = "Play/Pause"
        case play = "Play"
        case pause = "Pause"
        case stop = "Stop"
        case previous = "Previous Track"
        case next = "Next Track"
        case volumeUp = "Volume Up"
        case volumeDown = "Volume Down"
        case shuffle = "Shuffle"
        case `repeat` = "Repeat"
        case automix = "Automix"
        case automixOptions = "Automix Options"
        case mixNow = "Mix Now"
        case rehearseTransitions = "Rehearse Transitions"
        case rehearseMarkedOnly = "Rehearse Marked Only"
        case remainingTime = "Show Remaining Time"
        case normalizeVolume = "Normalize Volume (ReplayGain)"
    }

    /// Playback ▸ Automix Options (Automix sound spec § Settings); values as the spec names them.
    enum AutomixOption {
        /// Radio groups, in menu order, each under a section header.
        enum Group: String, CaseIterable {
            case blend = "Blend"
            case transition = "Transition"
        }

        enum Toggle: String {
            case continuation = "Auto-Add Tracks When the Playlist Ends"
        }

        static func title(_ transition: TransitionStyle) -> String {
            switch transition {
            case .crossfade: "Crossfade"
            case .bassSwap: "Bass Swap"
            }
        }

        static func bars(_ count: Int) -> String {
            "\(count) Bars"
        }
    }

    /// Window menu items that open their own windows.
    enum WindowItem: String {
        /// The Practice Decks (⌘D).
        case decks = "Decks"
    }

    enum ViewPanel: String, CaseIterable {
        case equalizer = "Equalizer"
        case playlist = "Playlist"
        case library = "Library"
        case automix = "Automix"
        case visualizer = "Visualizer"
    }

    /// Key equivalents that have no printable character.
    enum Key {
        static let up = "\u{F700}"
        static let down = "\u{F701}"
        static let delete = "\u{8}"
        static let enter = "\r"
    }

    /// File hotkeys: bare `L` / `⇧L` (no Command), matching `AmpXKeyRouter`.
    enum FileShortcut {
        static let addFilesKey = "l"
        static let addFilesUsesCommand = false
        static let addFilesUsesShift = false
        static let addFolderUsesCommand = false
        static let addFolderUsesShift = true
    }
}
