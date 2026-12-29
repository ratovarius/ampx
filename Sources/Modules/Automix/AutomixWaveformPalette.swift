import Foundation

/// The colors of the Automix window's waveforms. The raw values are saved.
enum AutomixWaveformPalette: String, CaseIterable, Sendable {
    case shades, bands

    var title: String {
        switch self {
        case .shades: "Shades of Green and Blue"
        case .bands: "Colors"
        }
    }
}

struct AutomixWaveformPaletteStore {
    private static let key = "automixWaveform.palette"

    /// Nil: the usual colors, and nothing is remembered.
    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
    }

    func load() -> AutomixWaveformPalette {
        self.defaults?.string(forKey: Self.key).flatMap(AutomixWaveformPalette.init) ?? .shades
    }

    func save(_ palette: AutomixWaveformPalette) {
        self.defaults?.set(palette.rawValue, forKey: Self.key)
    }
}
