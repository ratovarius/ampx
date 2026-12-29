import Foundation

/// The colors of the Player's waveform. The raw values are saved.
enum PlayerWaveformPalette: String, CaseIterable, Sendable {
    case greens, bands

    var title: String {
        switch self {
        case .greens: "Shades of Green"
        case .bands: "Colors"
        }
    }
}

struct PlayerWaveformPaletteStore {
    private static let key = "playerWaveform.palette"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> PlayerWaveformPalette {
        self.defaults.string(forKey: Self.key).flatMap(PlayerWaveformPalette.init) ?? .greens
    }

    func save(_ palette: PlayerWaveformPalette) {
        self.defaults.set(palette.rawValue, forKey: Self.key)
    }
}
