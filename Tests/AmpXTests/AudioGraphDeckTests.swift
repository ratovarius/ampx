@testable import AmpX
import AVFoundation
import XCTest

/// DJ mode spec Revision 2 § Audio graph: two decks summed into the unchanged effect chain.
final class AudioGraphDeckTests: XCTestCase {
    private func feeds(_ engine: AVAudioEngine, from source: AVAudioNode, into target: AVAudioNode) -> Bool {
        engine.outputConnectionPoints(for: source, outputBus: 0).contains { $0.node === target }
    }

    func testTwoDeckChainFeedsDeckSumIntoFirstEffect() throws {
        let engine = AVAudioEngine()
        let graph = AudioGraph.twoDeck(engine: engine)
        let eq = EQAudioEffect()
        graph.build(effects: [eq])
        XCTAssertEqual(graph.decks.count, 2)
        let deckSum = try XCTUnwrap(graph.deckSum)
        for deck in graph.decks {
            XCTAssertTrue(self.feeds(engine, from: deck.player, into: deck.timePitch))
            XCTAssertTrue(self.feeds(engine, from: deck.timePitch, into: deck.lowCut))
            XCTAssertTrue(self.feeds(engine, from: deck.lowCut, into: deck.fade))
            XCTAssertTrue(self.feeds(engine, from: deck.fade, into: deckSum))
        }
        XCTAssertTrue(self.feeds(engine, from: deckSum, into: eq.inputNode))
        XCTAssertFalse(self.feeds(engine, from: graph.source, into: eq.inputNode))
    }

    func testTwoDeckTapPointIsLastEffect() {
        let graph = AudioGraph.twoDeck(engine: AVAudioEngine())
        let eq = EQAudioEffect()
        graph.build(effects: [eq])
        XCTAssertTrue(graph.tapPoint === eq.outputNode)
    }

    func testTwoDeckEmptyChainTapIsDeckSum() throws {
        let engine = AVAudioEngine()
        let graph = AudioGraph.twoDeck(engine: engine)
        graph.build(effects: [])
        XCTAssertTrue(graph.tapPoint === (try XCTUnwrap(graph.deckSum)))
        XCTAssertTrue(self.feeds(engine, from: try XCTUnwrap(graph.deckSum), into: engine.mainMixerNode))
    }

    func testSourceFollowsLiveDeck() {
        let graph = AudioGraph.twoDeck(engine: AVAudioEngine())
        XCTAssertEqual(graph.liveDeckIndex, 0)
        XCTAssertTrue(graph.source === graph.decks[0].player)
        graph.setLiveDeck(1)
        XCTAssertTrue(graph.source === graph.decks[1].player)
        XCTAssertTrue(graph.idleDeck === graph.decks[0])
    }

    func testDeckResetRestoresUnityAndBypass() {
        let deck = AudioGraph.twoDeck(engine: AVAudioEngine()).decks[0]
        deck.setRate(1.04)
        deck.setLowCut(true)
        deck.fade.outputVolume = 0.2
        deck.reset()
        XCTAssertEqual(deck.timePitch.rate, 1)
        XCTAssertTrue(deck.timePitch.bypass)
        XCTAssertTrue(deck.lowCut.bypass)
        XCTAssertEqual(deck.fade.outputVolume, 1)
    }

    func testRateOneBypassesTimePitch() {
        let deck = AudioGraph.twoDeck(engine: AVAudioEngine()).decks[1]
        deck.setRate(1.03)
        XCTAssertFalse(deck.timePitch.bypass)
        XCTAssertEqual(deck.timePitch.rate, 527.0 / 512, "the nearest rate the unit plays exactly")
        deck.setRate(1)
        XCTAssertTrue(deck.timePitch.bypass)
        deck.setLowCut(true)
        XCTAssertFalse(deck.lowCut.bypass)
        XCTAssertEqual(deck.lowCut.bands[0].filterType, .highPass)
        XCTAssertEqual(deck.lowCut.bands[0].frequency, 150)
    }

    /// Final review: two beat-matched decks stay together through a 16-bar blend. Rendered offline; at the plain
    /// rate the clicks end about 17 ms apart.
    func testCarriedRateKeepsDecksTogether() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let engine = AVAudioEngine()
        let graph = AudioGraph.twoDeck(engine: engine)
        graph.build(effects: [])
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 441)
        let recorder = ClickRecorder()
        for (index, deck) in graph.decks.enumerated() {
            deck.player.scheduleBuffer(ClickTrack.buffer(bpm: index == 0 ? 128 : 125, seconds: 33))
            deck.fade.pan = index == 0 ? -1 : 1
        }
        var carry = RateCarry()
        graph.decks[1].setRate(Float(carry.next(1.024)))
        try engine.start()
        graph.decks.forEach { $0.player.play() }
        let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 441))
        var bar = 1
        for block in 0 ..< 3000 {
            if Double(block) * 0.01 >= Double(bar) * 1.875 {
                graph.decks[1].setRate(Float(carry.next(1.024)))
                bar += 1
            }
            _ = try engine.renderOffline(441, to: output)
            for channel in 0 ..< 2 {
                recorder.add(deck: channel, output, channel: channel, at: Int64(block * 441))
            }
        }
        let gaps = recorder.gaps()
        XCTAssertGreaterThan(gaps.count, 50)
        XCTAssertTrue(gaps.allSatisfy { abs($0) < 0.003 }, "\(gaps)")
    }
}
