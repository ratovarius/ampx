@testable import AmpX
import XCTest

/// Better mixes spec § Data. A vocal step is 1,024 samples at 22,050 Hz: 129 steps are 5.99 s and 130 are 6.04 s.
final class RekordboxSoundAnalysisTests: XCTestCase {
    private let step = 1024.0 / 22050

    private func vocals(_ runs: [(count: Int, byte: UInt8)]) -> [VocalStretch]? {
        RekordboxSoundAnalysis.vocals(ex2: ANLZTestData.ex2(vocals: runs.flatMap { [UInt8](repeating: $0.byte, count: $0.count) }))
    }

    private let sound = (0 ..< 64).map { Double($0) * 0.25 - 4 }

    // MARK: - Vocals

    func testVocalRunsUnderSixSecondsApartJoin() throws {
        let joined = try XCTUnwrap(self.vocals([(100, 3), (129, 0), (100, 1), (50, 0)]))
        XCTAssertEqual(joined.count, 1)
        XCTAssertEqual(joined[0].start, 0)
        XCTAssertEqual(joined[0].end, 329 * self.step, accuracy: 1e-9)
        XCTAssertEqual(self.vocals([(100, 3), (130, 0), (100, 1)]), [])
    }

    func testVocalsNeedCertaintyAndLength() {
        XCTAssertEqual(self.vocals([(10, 0), (130, 3)]), [VocalStretch(start: 10 * self.step, end: 140 * self.step)])
        XCTAssertEqual(self.vocals([(129, 3)]), [])
        XCTAssertEqual(self.vocals([(200, 2)]), [])
    }

    func testUnexpectedVocalsAreNoData() {
        XCTAssertNil(self.vocals([(200, 3), (1, 5)]))
        let bytes = [UInt8](repeating: 3, count: 200)
        XCTAssertNil(RekordboxSoundAnalysis.vocals(ex2: ANLZTestData.ex2(vocals: bytes, sampleRate: 44100)))
        XCTAssertNil(RekordboxSoundAnalysis.vocals(ex2: ANLZTestData.ex2(vocals: bytes, count: 201)))
        let whole = ANLZTestData.ex2(vocals: bytes)
        XCTAssertNil(RekordboxSoundAnalysis.vocals(ex2: whole.prefix(whole.count / 2)))
        XCTAssertNil(RekordboxSoundAnalysis.vocals(ex2: Data()))
        XCTAssertEqual(self.vocals([(200, 0)]), [])
    }

    // MARK: - Sound

    func testSoundReadsBothFloatSizes() {
        XCTAssertEqual(RekordboxSoundAnalysis.sound(ex3: ANLZTestData.ex3(d6: self.sound)), self.sound.map(Float.init))
    }

    func testUnexpectedSoundIsNoData() {
        func sound(_ values: [Double]) -> [Float]? {
            RekordboxSoundAnalysis.sound(ex3: ANLZTestData.ex3(d6: values))
        }
        XCTAssertNil(sound(Array(self.sound.dropLast())))
        XCTAssertNil(sound(self.sound.dropLast() + [.nan]))
        XCTAssertNil(RekordboxSoundAnalysis.sound(ex3: Data()))
        let whole = ANLZTestData.ex3(d6: self.sound)
        XCTAssertNil(RekordboxSoundAnalysis.sound(ex3: whole.dropLast()))

        let start = Data([0x81] + ANLZTestData.key("embedding") + [0x81])
        XCTAssertNil(RekordboxSoundAnalysis.sound(ex3: start + ANLZTestData.key("d7") + [0x01]))
        var texts = start + ANLZTestData.key("d6") + [0xDC, 0, 64]
        for _ in 0 ..< 64 {
            texts += ANLZTestData.key("a")
        }
        XCTAssertNil(RekordboxSoundAnalysis.sound(ex3: texts))
    }

    func testDamagedSoundFileIsSafe() {
        let start = Data([0x81] + ANLZTestData.key("embedding") + [0x81] + ANLZTestData.key("d6"))
        let huge = start + [0xDD, 0xEE, 0x6B, 0x28, 0x00, 0x01]
        let deep = start + [UInt8](repeating: 0x91, count: 10000)
        let begin = Date()
        XCTAssertNil(RekordboxSoundAnalysis.sound(ex3: huge))
        XCTAssertNil(RekordboxSoundAnalysis.sound(ex3: deep))
        XCTAssertLessThan(Date().timeIntervalSince(begin), 0.1)
    }

    // MARK: - Storage

    func testPacking() {
        let vocals = [VocalStretch(start: 1.5, end: 20.25), VocalStretch(start: 60, end: 90.5)]
        let packed = RekordboxSoundAnalysis.pack(vocals: vocals)
        XCTAssertEqual(RekordboxSoundAnalysis.unpackVocals(packed), vocals)
        XCTAssertEqual(RekordboxSoundAnalysis.unpackVocals(RekordboxSoundAnalysis.pack(vocals: [])), [])
        XCTAssertNil(RekordboxSoundAnalysis.unpackVocals(packed.dropLast()))
        XCTAssertNil(RekordboxSoundAnalysis.unpackVocals([2] + packed.dropFirst()))
        XCTAssertNil(RekordboxSoundAnalysis.unpackVocals(Data()))

        let sound = self.sound.map(Float.init)
        let packedSound = RekordboxSoundAnalysis.pack(sound: sound)
        XCTAssertEqual(RekordboxSoundAnalysis.unpackSound(packedSound), sound)
        XCTAssertNil(RekordboxSoundAnalysis.unpackSound(packedSound.dropLast(4)))
        XCTAssertNil(RekordboxSoundAnalysis.unpackSound([2] + packedSound.dropFirst()))
    }
}
