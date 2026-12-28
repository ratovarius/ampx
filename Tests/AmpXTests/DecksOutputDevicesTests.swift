@testable import AmpX
import CoreAudio
import XCTest

/// Practice Decks spec § Outputs; plan Task 12 and Review Focus 3.
final class DecksOutputDevicesTests: XCTestCase {
    private let speakers = OutputDevice(id: 1, uid: "spk", name: "MacBook Pro Speakers", kind: .builtInSpeakers)
    private let jack = OutputDevice(id: 2, uid: "hp", name: "External Headphones", kind: .builtInHeadphones)
    private let usb = OutputDevice(id: 3, uid: "usb", name: "Headphone", kind: .usb)
    private let zoom = OutputDevice(id: 4, uid: "zoom", name: "ZoomAudioDevice", kind: .other)

    func testSpeakersAndUSB() {
        let devices = [self.speakers, self.usb, self.zoom]
        let choice = DecksOutputDefaults.choose(devices: devices, savedMain: nil, savedHeadphones: nil)
        XCTAssertEqual(choice.main, "spk")
        XCTAssertEqual(choice.headphones, .device("usb"))
        XCTAssertEqual(DecksOutputDefaults.routing(main: choice.main, headphones: choice.headphones, devices: devices), .twoDevices)
    }

    func testSpeakersAndBuiltInHeadphones() {
        let choice = DecksOutputDefaults.choose(devices: [self.speakers, self.jack], savedMain: nil, savedHeadphones: nil)
        XCTAssertEqual(choice.headphones, .device("hp"))
    }

    func testSpeakersOnlyHasNoHeadphones() {
        let devices = [self.speakers]
        let choice = DecksOutputDefaults.choose(devices: devices, savedMain: nil, savedHeadphones: nil)
        XCTAssertEqual(choice.main, "spk")
        XCTAssertEqual(choice.headphones, .off)
        XCTAssertEqual(DecksOutputDefaults.routing(main: choice.main, headphones: choice.headphones, devices: devices), .mainOnly)
    }

    func testSplitOnlyWhenChosen() {
        let devices = [self.jack]
        let automatic = DecksOutputDefaults.choose(devices: devices, savedMain: nil, savedHeadphones: nil)
        XCTAssertEqual(automatic.main, "hp")
        XCTAssertEqual(automatic.headphones, .off)
        XCTAssertEqual(DecksOutputDefaults.routing(main: "hp", headphones: .off, devices: devices), .mainOnly)
        let choice = DecksOutputDefaults.choose(devices: devices, savedMain: nil, savedHeadphones: .split)
        XCTAssertEqual(choice.headphones, .split)
        XCTAssertEqual(DecksOutputDefaults.routing(main: choice.main, headphones: choice.headphones, devices: devices), .split)
    }

    func testSavedChoicesWinWhenPresent() {
        let devices = [self.speakers, self.jack, self.usb]
        let choice = DecksOutputDefaults.choose(devices: devices, savedMain: "spk", savedHeadphones: .device("hp"))
        XCTAssertEqual(choice.headphones, .device("hp"))
        let fallback = DecksOutputDefaults.choose(devices: devices, savedMain: "gone", savedHeadphones: .device("gone"))
        XCTAssertEqual(fallback.main, "spk")
        XCTAssertEqual(fallback.headphones, .device("usb"))
    }

    /// Review Focus 3: the headphones vanish mid-mix → the mix keeps playing on the main device alone.
    func testUnpluggedHeadphonesFallToMainOnly() {
        XCTAssertEqual(DecksOutputDefaults.routing(main: "spk", headphones: .device("usb"), devices: [self.speakers]), .mainOnly)
    }

    func testHeadphonesSameAsMainStaysMainOnly() {
        XCTAssertEqual(DecksOutputDefaults.routing(main: "usb", headphones: .device("usb"), devices: [self.usb]), .mainOnly)
        let choice = DecksOutputDefaults.choose(devices: [self.speakers, self.usb], savedMain: "usb", savedHeadphones: .device("usb"))
        XCTAssertEqual(choice.headphones, .off)
    }

    func testSavedSplitOnTheSpeakersUsesTheDefaults() {
        let choice = DecksOutputDefaults.choose(devices: [self.speakers, self.usb], savedMain: "spk", savedHeadphones: .split)
        XCTAssertEqual(choice.headphones, .device("usb"))
    }

    func testSplitChosenWithSpeakersAsMainStaysMainOnly() {
        XCTAssertEqual(DecksOutputDefaults.routing(main: "spk", headphones: .split, devices: [self.speakers, self.usb]), .mainOnly)
    }

    func testChoiceRoundTripsThroughDefaultsString() throws {
        XCTAssertEqual(OutputChoice(stored: try XCTUnwrap(OutputChoice.split.stored)), .split)
        XCTAssertEqual(OutputChoice(stored: try XCTUnwrap(OutputChoice.device("usb").stored)), .device("usb"))
        XCTAssertNil(OutputChoice.off.stored)
    }
}

@MainActor
private final class FakeOutputHardware: DecksOutputHardware {
    var devices: [OutputDevice]
    var onChange: (@MainActor () -> Void)?
    private(set) var aggregates: [String] = []
    private(set) var destroyed = 0
    private(set) var invalidated = false

    init(_ devices: [OutputDevice]) {
        self.devices = devices
    }

    func makeAggregate(main: String, headphones: String) throws -> AudioDeviceID {
        self.aggregates.append("\(main)+\(headphones)")
        return 99
    }

    func destroyAggregate() {
        self.destroyed += 1
    }

    func invalidate() {
        self.invalidated = true
    }
}

/// Practice Decks spec § Outputs: what the console does as devices come, go and are chosen.
@MainActor
final class DecksOutputSessionTests: XCTestCase {
    private let speakers = OutputDevice(id: 1, uid: "spk", name: "MacBook Pro Speakers", kind: .builtInSpeakers)
    private let jack = OutputDevice(id: 2, uid: "hp", name: "External Headphones", kind: .builtInHeadphones)
    private let usb = OutputDevice(id: 3, uid: "usb", name: "Headphone", kind: .usb)
    private var defaults: UserDefaults!
    private var applied: [String] = []
    private let suite = "DecksOutputSessionTests"

    override func setUp() async throws {
        self.defaults = try XCTUnwrap(UserDefaults(suiteName: self.suite))
        self.defaults.removePersistentDomain(forName: self.suite)
        self.applied = []
    }

    private func makeSession(_ hardware: FakeOutputHardware) -> DecksOutputSession {
        DecksOutputSession(hardware: hardware, defaults: self.defaults) { [unowned self] device, routing in
            self.applied.append("\(device.map(String.init) ?? "-") \(routing)")
        }
    }

    func testTwoDevicesPlayThroughTheAggregate() async {
        let hardware = FakeOutputHardware([self.speakers, self.usb])
        let session = self.makeSession(hardware)
        session.start()
        await session.pending?.value
        XCTAssertEqual(hardware.aggregates, ["spk+usb"])
        XCTAssertEqual(self.applied, ["99 twoDevices"])
        XCTAssertNil(session.notice)
    }

    func testSpeakersOnlyShowsNoHeadphones() async {
        let session = self.makeSession(FakeOutputHardware([self.speakers]))
        session.start()
        await session.pending?.value
        XCTAssertEqual(self.applied, ["1 mainOnly"])
        XCTAssertEqual(session.notice, .notFound)
    }

    func testUnplugKeepsTheMixAndPluggingBackRestoresTheCue() async {
        let hardware = FakeOutputHardware([self.speakers, self.usb])
        let session = self.makeSession(hardware)
        session.start()
        await session.pending?.value
        hardware.devices = [self.speakers]
        hardware.onChange?()
        await session.pending?.value
        XCTAssertEqual(session.notice, .disconnected)
        hardware.devices = [self.speakers, self.usb]
        hardware.onChange?()
        await session.pending?.value
        XCTAssertNil(session.notice)
        XCTAssertEqual(self.applied, ["99 twoDevices", "1 mainOnly", "99 twoDevices"])
    }

    /// CoreAudio can stop the engine before the session hears that the device list changed.
    func testUnplugThatFirstStopsTheEngineShowsDisconnected() async {
        let hardware = FakeOutputHardware([self.speakers, self.usb])
        let session = self.makeSession(hardware)
        session.start()
        await session.pending?.value
        hardware.devices = [self.speakers]
        session.restart()
        await session.pending?.value
        XCTAssertEqual(session.notice, .disconnected)
        XCTAssertEqual(self.applied.last, "1 mainOnly")
    }

    /// Creating the aggregate itself fires the devices listener.
    func testUnrelatedDeviceChangeDoesNothing() async {
        let hardware = FakeOutputHardware([self.speakers, self.usb])
        let session = self.makeSession(hardware)
        session.start()
        await session.pending?.value
        hardware.onChange?()
        await session.pending?.value
        XCTAssertEqual(self.applied, ["99 twoDevices"])
    }

    func testChoicesAreSavedAndApplied() async {
        let session = self.makeSession(FakeOutputHardware([self.speakers, self.jack, self.usb]))
        session.start()
        session.chooseHeadphones(.device("hp"))
        await session.pending?.value
        XCTAssertEqual(session.headphones, .device("hp"))
        XCTAssertEqual(self.defaults.string(forKey: DecksOutputDefaults.headphonesKey), "device:hp")
        session.chooseMain("usb")
        session.chooseHeadphones(.split)
        await session.pending?.value
        XCTAssertEqual(self.applied.last, "3 split")
        XCTAssertEqual(self.defaults.string(forKey: DecksOutputDefaults.mainKey), "usb")
    }

    func testStopDestroysTheAggregateAndAppliesNothingMore() async {
        let hardware = FakeOutputHardware([self.speakers, self.usb])
        let session = self.makeSession(hardware)
        session.start()
        session.stop()
        await session.pending?.value
        XCTAssertTrue(hardware.invalidated)
        XCTAssertEqual(self.applied, [])
    }

    func testMenuListsDevicesAndGuardsSplit() async throws {
        let session = self.makeSession(FakeOutputHardware([self.speakers, self.usb]))
        session.start()
        await session.pending?.value
        let menu = DecksOutputsMenu(session: session).makeMenu()
        XCTAssertEqual(menu.items.map(\.title), ["Main Output", "Headphones Output"])
        let main = try XCTUnwrap(menu.items[0].submenu)
        XCTAssertEqual(main.items.map(\.title), ["MacBook Pro Speakers", "Headphone"])
        XCTAssertEqual(main.items.map(\.state), [.on, .off])
        let phones = try XCTUnwrap(menu.items[1].submenu)
        XCTAssertEqual(phones.items.filter { !$0.isSeparatorItem }.map(\.title), ["Headphone", "Split (Same Device)"])
        XCTAssertEqual(phones.items.last?.isEnabled, false)
    }
}
