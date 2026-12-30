@testable import AmpX
import XCTest

final class EQSettingsStoreTests: XCTestCase {
    private var userDefaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        super.setUp()
        self.suiteName = "winamp-eq-\(UUID().uuidString)"
        self.userDefaults = try XCTUnwrap(UserDefaults(suiteName: self.suiteName))
    }

    override func tearDown() {
        self.userDefaults.removePersistentDomain(forName: self.suiteName)
        super.tearDown()
    }

    func testSaveAndLoadSettingsRoundTrip() {
        let store = EQSettingsStore(userDefaults: userDefaults)
        var settings = EQSettings.default
        settings.bandGainsDB = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
        settings.preampGainDB = 3
        settings.eqEnabled = false
        settings.autoEnabled = true

        store.saveSettings(settings)
        let loaded = store.loadSettings()

        XCTAssertEqual(loaded, settings)
    }

    func testLoadSettingsReturnsDefaultWhenMissing() {
        let store = EQSettingsStore(userDefaults: userDefaults)
        XCTAssertEqual(store.loadSettings(), .default)
    }

    func testLoadPresetsFallsBackToBuiltIn() {
        let store = EQSettingsStore(userDefaults: userDefaults)
        XCTAssertEqual(store.loadPresets(), EQPreset.builtIn)
    }

    func testSaveAndLoadCustomPresets() {
        let store = EQSettingsStore(userDefaults: userDefaults)
        let custom = [EQPreset(id: "mine", name: "Mine", bandGainsDB: Array(repeating: 2, count: 10), preampGainDB: 1)]
        store.savePresets(custom)
        XCTAssertEqual(store.loadPresets(), custom)
    }

    func testApplyPresetUpdatesSettings() throws {
        let store = EQSettingsStore(userDefaults: userDefaults)
        var settings = EQSettings.default
        try store.applyPreset(XCTUnwrap(EQPreset.builtIn.first { $0.id == "rock" }), to: &settings)
        XCTAssertEqual(settings.bandGainsDB, EQPreset.builtIn.first { $0.id == "rock" }?.bandGainsDB)
    }

    @MainActor
    func testSavedPresetKeepsTheSlidersAndReplacesItsName() throws {
        let player = AudioPlayer(installRemoteCommands: false, eqSettingsStore: EQSettingsStore(userDefaults: self.userDefaults))
        player.setEQBand(0, gain: 6)
        player.saveEQPreset(named: "Club night")
        XCTAssertEqual(player.eqPresets().count, EQPreset.builtIn.count + 1)
        XCTAssertEqual(try XCTUnwrap(player.eqPresets().last).bandGainsDB[0], 6, accuracy: 0.01)

        player.setEQBand(0, gain: 3)
        player.saveEQPreset(named: "club NIGHT")
        XCTAssertEqual(player.eqPresets().count, EQPreset.builtIn.count + 1)
        XCTAssertEqual(try XCTUnwrap(player.eqPresets().last).bandGainsDB[0], 3, accuracy: 0.01)
    }

    @MainActor
    func testVolumeNormalizationIsRemembered() {
        let store = EQSettingsStore(userDefaults: self.userDefaults)
        let player = AudioPlayer(installRemoteCommands: false, eqSettingsStore: store)
        XCTAssertFalse(player.volumeNormalizationEnabled)
        player.setVolumeNormalizationEnabled(true)
        XCTAssertTrue(AudioPlayer(installRemoteCommands: false, eqSettingsStore: store).volumeNormalizationEnabled)
    }
}
