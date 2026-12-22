import Combine
import Foundation

enum TransitionStyle: String, Codable, CaseIterable, Sendable {
    case bassSwap, crossfade
}

/// Where the continuation pick comes from when the Playlist runs out.
enum PickPool: String, Codable, CaseIterable, Sendable {
    case wholeLibrary, currentView
}

/// Automix's user-facing settings (Automix sound spec § Settings).
struct AutomixSettings: Codable, Equatable, Sendable {
    static let blendChoices = [8, 16, 32]

    var enabled = false
    /// In bars.
    var blendBars = 16
    var transition = TransitionStyle.bassSwap
    var continueWithMixesWell = true
    var pickFrom = PickPool.currentView
}

/// The settings in `UserDefaults`, plus the Library window's filter as last set, which the continuation pick uses for
/// Current view even while the window is closed.
@MainActor
final class AutomixSettingsStore: ObservableObject {
    static let settingsKey = "AmpX.automixSettings"
    static let pickFilterKey = "AmpX.automixPickFilter"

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

    var pickFilter: LibraryQuery? {
        get { self.defaults.data(forKey: Self.pickFilterKey).flatMap { try? JSONDecoder().decode(LibraryQuery.self, from: $0) } }
        set { self.defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.pickFilterKey) }
    }
}
