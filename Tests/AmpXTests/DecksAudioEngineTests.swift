import AVFoundation
@testable import AmpX
import XCTest

@MainActor
final class DecksAudioEngineTests: XCTestCase {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    private var url: URL!

    override func setUp() async throws {
        self.url = FileManager.default.temporaryDirectory.appendingPathComponent("decks-tone-\(UUID().uuidString).caf")
        let file = try AVAudioFile(forWriting: self.url, settings: self.format.settings)
        let frames = AVAudioFrameCount(44100 * 3)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: frames))
        buffer.frameLength = frames
        for frame in 0 ..< Int(frames) {
            let value = Float(0.9 * sin(2 * Double.pi * 440 * Double(frame) / 44100))
            buffer.floatChannelData?[0][frame] = value
            buffer.floatChannelData?[1][frame] = value
        }
        try file.write(from: buffer)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: self.url)
    }

    private func makeEngine(routing: DecksRouting = .split) throws -> (DecksAudioEngine, AVAudioEngine) {
        let avEngine = AVAudioEngine()
        try avEngine.enableManualRenderingMode(.offline, format: self.format, maximumFrameCount: 4096)
        let engine = DecksAudioEngine(engine: avEngine)
        try engine.start(routing: routing)
        engine.load(try AVAudioFile(forReading: self.url), deck: 0)
        return (engine, avEngine)
    }

    /// Renders `seconds` and returns each output channel's RMS over the last half.
    private func render(_ avEngine: AVAudioEngine, seconds: Double) throws -> (left: Float, right: Float) {
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: avEngine.manualRenderingFormat, frameCapacity: 4096))
        var left: [Float] = []
        var right: [Float] = []
        var remaining = Int(seconds * 44100)
        while remaining > 0 {
            let frames = AVAudioFrameCount(min(441, remaining))
            _ = try avEngine.renderOffline(frames, to: buffer)
            let count = Int(buffer.frameLength)
            left += Array(UnsafeBufferPointer(start: buffer.floatChannelData?[0], count: count))
            right += Array(UnsafeBufferPointer(start: buffer.floatChannelData?[1], count: count))
            remaining -= count
        }
        func rms(_ samples: ArraySlice<Float>) -> Float {
            sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(max(samples.count, 1)))
        }
        return (rms(left[(left.count / 2)...]), rms(right[(right.count / 2)...]))
    }

    private func mixer(fader: Double = 0, cue: Bool = false, mix: Double = 0.5, masterCue: Bool = false) -> DecksMixer {
        var mixer = DecksMixer()
        mixer.crossfader = 0
        mixer.channels[0].fader = fader
        mixer.channels[0].cue = cue
        mixer.headphonesMix = mix
        mixer.masterCue = masterCue
        return mixer
    }

    func testChainOrder() throws {
        let (engine, avEngine) = try self.makeEngine()
        let nodes = engine.testing_nodes.decks[0]
        XCTAssertEqual(nodes.count, 5)
        XCTAssertTrue(nodes[0] is AVAudioPlayerNode)
        XCTAssertTrue(nodes[1] is AVAudioUnitTimePitch)
        XCTAssertTrue(nodes[2] is AVAudioUnitEQ)
        XCTAssertTrue(nodes[3] is AVAudioUnitEQ)
        XCTAssertTrue(nodes[4] is AVAudioMixerNode)
        XCTAssertEqual(avEngine.outputConnectionPoints(for: nodes[4], outputBus: 0).count, 2)
    }

    func testCueOffIsSilentInHeadphones() throws {
        let (engine, avEngine) = try self.makeEngine()
        engine.apply(self.mixer(fader: 0))
        engine.seek(deck: 0, to: 0, play: true)
        let rms = try self.render(avEngine, seconds: 0.5)
        XCTAssertLessThan(rms.left, 1e-4)
        XCTAssertLessThan(rms.right, 1e-4)
    }

    func testSplitPutsMasterLeftAndMixControlsRight() throws {
        let (engine, avEngine) = try self.makeEngine()
        engine.apply(self.mixer(fader: 1, mix: 1))
        engine.seek(deck: 0, to: 0, play: true)
        var rms = try self.render(avEngine, seconds: 0.5)
        XCTAssertGreaterThan(rms.left, 0.1)
        XCTAssertGreaterThan(rms.right, 0.1)
        engine.apply(self.mixer(fader: 1, mix: 0))
        rms = try self.render(avEngine, seconds: 0.5)
        XCTAssertGreaterThan(rms.left, 0.1)
        XCTAssertLessThan(rms.right, 1e-4)
    }

    func testSplitPutsCueRight() throws {
        let (engine, avEngine) = try self.makeEngine()
        engine.apply(self.mixer(fader: 0, cue: true, mix: 0))
        engine.seek(deck: 0, to: 0, play: true)
        let rms = try self.render(avEngine, seconds: 0.5)
        XCTAssertLessThan(rms.left, 1e-4)
        XCTAssertGreaterThan(rms.right, 0.1)
    }

    func testMasterCuePutsMasterInHeadphones() throws {
        let (engine, avEngine) = try self.makeEngine()
        engine.apply(self.mixer(fader: 1, mix: 0, masterCue: true))
        engine.seek(deck: 0, to: 0, play: true)
        XCTAssertGreaterThan(try self.render(avEngine, seconds: 0.5).right, 0.1)
    }

    func testMainOnlyIsStereoMaster() throws {
        let (engine, avEngine) = try self.makeEngine(routing: .mainOnly)
        engine.apply(self.mixer(fader: 1, cue: true, mix: 0))
        engine.seek(deck: 0, to: 0, play: true)
        let rms = try self.render(avEngine, seconds: 0.5)
        XCTAssertGreaterThan(rms.left, 0.1)
        XCTAssertGreaterThan(rms.right, 0.1)
    }

    func testRateOneBypassesTimePitch() throws {
        let (engine, _) = try self.makeEngine()
        let timePitch = try XCTUnwrap(engine.testing_nodes.decks[0][1] as? AVAudioUnitTimePitch)
        engine.setRate(1, deck: 0)
        XCTAssertTrue(timePitch.bypass)
        engine.setRate(1.03, deck: 0)
        XCTAssertFalse(timePitch.bypass)
        XCTAssertEqual(timePitch.rate, 1.03, accuracy: 1e-6)
    }

    func testPositionAfterSeek() throws {
        let (engine, avEngine) = try self.makeEngine()
        engine.seek(deck: 0, to: 0.5, play: true)
        _ = try self.render(avEngine, seconds: 0.25)
        XCTAssertEqual(try XCTUnwrap(engine.position(deck: 0)), 0.75, accuracy: 0.01)
    }

    func testStopBeforeStartIsHarmless() async throws {
        let engine = DecksAudioEngine(engine: AVAudioEngine())
        engine.stop()
        XCTAssertFalse(engine.isRunning)
    }

    func testPositionBeforeFirstRenderIsTheSeekPoint() throws {
        let (engine, _) = try self.makeEngine()
        engine.seek(deck: 0, to: 1.5, play: true)
        XCTAssertEqual(try XCTUnwrap(engine.position(deck: 0)), 1.5)
    }

    func testPausedPositionHolds() throws {
        let (engine, avEngine) = try self.makeEngine()
        engine.seek(deck: 0, to: 1, play: true)
        _ = try self.render(avEngine, seconds: 0.25)
        engine.pause(deck: 0)
        let paused = try XCTUnwrap(engine.position(deck: 0))
        _ = try self.render(avEngine, seconds: 0.25)
        XCTAssertEqual(try XCTUnwrap(engine.position(deck: 0)), paused, accuracy: 1e-6)
        XCTAssertEqual(paused, 1.25, accuracy: 0.01)
    }

    func testEQBands() throws {
        let (engine, _) = try self.makeEngine()
        var mixer = DecksMixer()
        mixer.channels[0].hi = 1
        engine.apply(mixer)
        let eq = try XCTUnwrap(engine.testing_nodes.decks[0][2] as? AVAudioUnitEQ)
        XCTAssertEqual(eq.bands[0].filterType, .highShelf)
        XCTAssertEqual(eq.bands[0].frequency, 13000)
        XCTAssertEqual(eq.bands[0].gain, 6, accuracy: 1e-4)
        XCTAssertEqual(eq.bands[1].filterType, .parametric)
        XCTAssertEqual(eq.bands[1].frequency, 1000)
        XCTAssertEqual(eq.bands[2].filterType, .lowShelf)
        XCTAssertEqual(eq.bands[2].frequency, 70)
    }
}
