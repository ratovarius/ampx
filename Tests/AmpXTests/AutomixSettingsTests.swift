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
        XCTAssertEqual(settings.pickFrom, .currentView)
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
        changed.pickFrom = .wholeLibrary
        store.settings = changed
        XCTAssertEqual(AutomixSettingsStore(defaults: defaults).settings, changed)
    }

    func testCorruptSettingsFallBackToDefaults() {
        let defaults = self.makeDefaults()
        defaults.set(Data("x".utf8), forKey: AutomixSettingsStore.settingsKey)
        XCTAssertEqual(AutomixSettingsStore(defaults: defaults).settings, AutomixSettings())
    }

    func testPickFilterRoundTrip() {
        let defaults = self.makeDefaults()
        var query = LibraryQuery()
        query.search = "drumcode"
        query.genres = [.text("Techno")]
        query.bpmRange = 124 ... 130
        AutomixSettingsStore(defaults: defaults).pickFilter = query
        XCTAssertEqual(AutomixSettingsStore(defaults: defaults).pickFilter, query)
    }
}
