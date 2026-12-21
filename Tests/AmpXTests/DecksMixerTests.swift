@testable import AmpX
import XCTest

final class DecksMixerTests: XCTestCase {
    func testTrimGain() {
        XCTAssertEqual(DecksMixer.trimGain(0), 0)
        XCTAssertEqual(DecksMixer.trimGain(0.5), 1, accuracy: 1e-6)
        XCTAssertEqual(DecksMixer.trimGain(1), 2.8184, accuracy: 1e-3)
    }

    func testEQDecibels() {
        XCTAssertEqual(DecksMixer.eqDecibels(0), -26)
        XCTAssertEqual(DecksMixer.eqDecibels(0.5), 0)
        XCTAssertEqual(DecksMixer.eqDecibels(1), 6)
    }

    func testFilter() {
        XCTAssertEqual(DecksMixer.filter(0.01), .off)
        XCTAssertEqual(DecksMixer.filter(-1), .lowPass(100))
        XCTAssertEqual(DecksMixer.filter(1), .highPass(10000))
        guard case let .lowPass(hz) = DecksMixer.filter(-0.5) else { return XCTFail("expected low-pass") }
        XCTAssertEqual(hz, 1414.2, accuracy: 0.1)
    }

    func testChannelGain() {
        var mixer = DecksMixer()
        mixer.channels[0].fader = 1
        mixer.channels[1].fader = 1
        mixer.crossfader = 0
        XCTAssertEqual(mixer.channelGain(0), 1, accuracy: 1e-6)
        XCTAssertEqual(mixer.channelGain(1), 0, accuracy: 1e-6)
        mixer.crossfader = 0.5
        XCTAssertEqual(mixer.channelGain(0), 0.7071, accuracy: 1e-4)
        XCTAssertEqual(mixer.channelGain(1), 0.7071, accuracy: 1e-4)
        mixer.channels[0].fader = 0.5
        XCTAssertEqual(mixer.channelGain(0), 0.7071 * 0.25, accuracy: 1e-4)
    }

    func testHeadphoneGains() {
        var mixer = DecksMixer()
        mixer.headphonesMix = 0
        XCTAssertEqual(mixer.headphoneGains.cue, 1)
        XCTAssertEqual(mixer.headphoneGains.master, 0)
        mixer.headphonesMix = 0.5
        XCTAssertEqual(mixer.headphoneGains.cue, 1)
        XCTAssertEqual(mixer.headphoneGains.master, 1)
        mixer.headphonesMix = 1
        XCTAssertEqual(mixer.headphoneGains.cue, 0)
        XCTAssertEqual(mixer.headphoneGains.master, 1)
    }

    func testLoadLock() {
        var mixer = DecksMixer()
        mixer.channels[0].fader = 1
        mixer.crossfader = 0.5
        XCTAssertFalse(mixer.loadAllowed(deck: 0, isPlaying: true))
        XCTAssertTrue(mixer.loadAllowed(deck: 0, isPlaying: false))
        mixer.crossfader = 1
        XCTAssertTrue(mixer.loadAllowed(deck: 0, isPlaying: true))
        mixer.crossfader = 0.5
        mixer.channels[0].fader = 0
        XCTAssertTrue(mixer.loadAllowed(deck: 0, isPlaying: true))
    }
}
