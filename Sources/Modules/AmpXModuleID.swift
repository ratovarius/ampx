enum AmpXModuleID: String, CaseIterable, Codable {
    case player
    case equalizer
    case playlist
    case enthea
    /// Music Library window: never part of the stack, snaps like any module (Library Module spec).
    case library
    case automix
    case rekordbox

    /// Name shown in menus and read by assistive tools.
    var title: String {
        switch self {
        case .player: "Player"
        case .equalizer: "Equalizer"
        case .playlist: "Playlist"
        case .enthea: "ENTHEA"
        case .library: "Library"
        case .automix: "Automix"
        case .rekordbox: "Rekordbox"
        }
    }
}
