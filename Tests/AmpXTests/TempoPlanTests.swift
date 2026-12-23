@testable import AmpX
import XCTest

/// DJ mode spec Revision 2 § Tempo.
final class TempoPlanTests: XCTestCase {
    func testMatchRateWithinClamp() throws {
        XCTAssertEqual(try XCTUnwrap(TempoPlan.matchRate(outgoingEffectiveBPM: 128, incomingLocalBPM: 126)), 128.0 / 126.0, accuracy: 1e-12)
    }

    func testMatchRateOutsideClampIsNil() {
        XCTAssertNil(TempoPlan.matchRate(outgoingEffectiveBPM: 128, incomingLocalBPM: 138))
        XCTAssertNil(TempoPlan.matchRate(outgoingEffectiveBPM: 128, incomingLocalBPM: 0))
    }

    func testOctaveFactor() {
        XCTAssertEqual(TempoPlan.octaveFactor(incoming: 87, outgoing: 174), 2)
        XCTAssertEqual(TempoPlan.octaveFactor(incoming: 176, outgoing: 88), 0.5)
        XCTAssertEqual(TempoPlan.octaveFactor(incoming: 126, outgoing: 128), 1)
    }
}

/// Automix sound spec § Tempo. 60 s at 128 BPM is 32 bars.
final class TempoEaseTests: XCTestCase {
    func testEasesDownInEqualStepsToExactlyOne() {
        let ease = TempoEase(startRate: 1.032, originalBPM: 128)
        XCTAssertEqual(ease.rate(afterBars: 0), 1.032, accuracy: 1e-12)
        XCTAssertEqual(ease.rate(afterBars: 1), 1.031, accuracy: 1e-12)
        XCTAssertEqual(ease.rate(afterBars: 16), 1.016, accuracy: 1e-12)
        XCTAssertEqual(ease.rate(afterBars: 32), 1)
        XCTAssertEqual(ease.rate(afterBars: 40), 1)
    }

    func testEasesUp() {
        XCTAssertEqual(TempoEase(startRate: 0.968, originalBPM: 128).rate(afterBars: 1), 0.969, accuracy: 1e-12)
    }
}
