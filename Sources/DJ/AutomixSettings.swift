import Combine
import Foundation

enum TransitionStyle: String, Codable, CaseIterable, Sendable {
    case bassSwap, crossfade
}

/// Automix's user-facing settings (Automix sound spec § Settings).
struct AutomixSettings: Codable, Equatable, Sendable {
    static let blendChoices = [8, 16, 32]

    var enabled = false
    /// In bars.
    var blendBars = 16
    var transition = TransitionStyle.bassSwap
    var continueWithMixesWell = true
}

/// The settings in `UserDefaults`.
@MainActor
final class AutomixSettingsStore: ObservableObject {
    static let settingsKey = "AmpX.automixSettings"

    private let defaults: UserDefaults

    @Published var settings: AutomixSettings {
        didSet {
            guard self.settings != oldValue else { return }
            self.defaults.set(try? JSONEncoder().encode(self.settings), forKey: Self.settingsKey)
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        self.settings = defaults.data(forKey: Self.settingsKey)
            .flatMap { try? JSONDecoder().decode(AutomixSettings.self, from: $0) } ?? AutomixSettings()
    }
}
