@testable import AmpX
import XCTest

/// DJ mode spec Revision 2 § Delivery 2: Automix, User-facing settings.
@MainActor
final class AutomixSettingsTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: UUID().uuidString)!
    }

    func testDefaultsMatchSpec() {
        let settings = AutomixSettings()
        XCTAssertFalse(settings.enabled)
        XCTAssertEqual(settings.blendBars, 16)
        XCTAssertEqual(settings.transition, .bassSwap)
        XCTAssertTrue(settings.continueWithMixesWell)
        XCTAssertEqual(AutomixSettings.blendChoices, [8, 16, 32])
    }

    func testSettingsRoundTripThroughDefaults() {
        let defaults = self.makeDefaults()
        let store = AutomixSettingsStore(defaults: defaults)
        var changed = AutomixSettings()
        changed.enabled = true
        changed.blendBars = 32
        changed.transition = .crossfade
        changed.continueWithMixesWell = false
        store.settings = changed
        XCTAssertEqual(AutomixSettingsStore(defaults: defaults).settings, changed)
    }

    func testOldSettingsStillLoad() {
        let defaults = self.makeDefaults()
        let stored = #"{"enabled":true,"blendBars":32,"transition":"crossfade","continueWithMixesWell":false,"pickFrom":"currentView"}"#
        defaults.set(Data(stored.utf8), forKey: AutomixSettingsStore.settingsKey)
        let settings = AutomixSettingsStore(defaults: defaults).settings
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.blendBars, 32)
    }

    func testCorruptSettingsFallBackToDefaults() {
        let defaults = self.makeDefaults()
        defaults.set(Data("x".utf8), forKey: AutomixSettingsStore.settingsKey)
        XCTAssertEqual(AutomixSettingsStore(defaults: defaults).settings, AutomixSettings())
    }

}
