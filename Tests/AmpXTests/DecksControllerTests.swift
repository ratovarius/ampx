import AVFoundation
@testable import AmpX
import XCTest

private struct MockDecksTrackSource: DecksTrackSource {
    var infos: [String: DeckTrackInfo]

    func info(for track: Track) async -> DeckTrackInfo {
        self.infos[track.title] ?? DeckTrackInfo(bpm: nil, camelotKey: nil, grid: nil, cues: [])
    }
}

/// Practice Decks spec § Controls, § Data: loading, transport, BEAT SYNC and the LOAD lock through the engine.
@MainActor
final class DecksControllerTests: XCTestCase {
    private var urls: [URL] = []
    private var avEngine: AVAudioEngine!
    private var engine: DecksAudioEngine!
    private var playlist: PlaylistManager!
    private let grid = MixGrid(segments: [RekordboxBeat(start: 0.5, bpm: 120, meter: "4/4", beat: 1)], duration: 10)

    override func setUp() async throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        for index in 0 ..< 3 {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("decks-\(index)-\(UUID().uuidString).caf")
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 441_000))
            buffer.frameLength = 441_000
            for frame in 0 ..< 441_000 {
                let value = Float(0.5 * sin(2 * Double.pi * 220 * Double(frame) / 44100))
                buffer.floatChannelData?[0][frame] = value
                buffer.floatChannelData?[1][frame] = value
            }
            try file.write(from: buffer)
            self.urls.append(url)
        }
        self.avEngine = AVAudioEngine()
        try self.avEngine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        self.engine = DecksAudioEngine(engine: self.avEngine)
        try self.engine.start(routing: .split)
        self.playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(),
            restoreBookmarks: false,
            restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.playlist.addTracks([
            Track(title: "grid", artist: "A", duration: 10, url: self.urls[0]),
            Track(title: "grid2", artist: "B", duration: 10, url: self.urls[1]),
            Track(title: "plain", artist: "C", duration: 10, url: self.urls[2]),
        ])
    }

    override func tearDown() async throws {
        self.engine.stop()
        for url in self.urls {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func makeController() -> DecksController {
        let info = DeckTrackInfo(bpm: 120, camelotKey: "8A", grid: self.grid, cues: [])
        let source = MockDecksTrackSource(infos: ["grid": info, "grid2": info])
        return DecksController(playlist: self.playlist, source: source, engine: self.engine)
    }

    /// Loads Playlist row `row` (the deck's own row by default), as the rotary selector and LOAD do.
    private func load(_ controller: DecksController, deck: Int, row: Int? = nil) async {
        controller.browse.move((row ?? deck) - (controller.browse.highlighted ?? 0), count: 3)
        controller.load(deck: deck)
        await controller.pendingLoad(deck)?.value
    }

    private func render(seconds: Double) throws {
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: self.avEngine.manualRenderingFormat, frameCapacity: 4096))
        var remaining = Int(seconds * 44100)
        while remaining > 0 {
            _ = try self.avEngine.renderOffline(AVAudioFrameCount(min(441, remaining)), to: buffer)
            remaining -= Int(buffer.frameLength)
        }
    }

    func testLoadAutoCuesToFirstDownbeat() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        XCTAssertEqual(controller.decks[0].track?.title, "grid")
        XCTAssertEqual(controller.decks[0].position, 0.5, accuracy: 1e-6)
        XCTAssertEqual(controller.decks[0].transport?.cuePoint, 0.5)
        XCTAssertEqual(controller.browse.highlighted, 0)
    }

    func testLoadLockRefuses() async throws {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        controller.mixer.channels[0].fader = 0
        controller.browse.move(1, count: 3)
        controller.playPressed(deck: 0)
        try self.render(seconds: 0.2)
        controller.load(deck: 0)
        XCTAssertNil(controller.pendingLoad(0))
        XCTAssertEqual(controller.decks[0].track?.title, "grid")
        XCTAssertTrue(controller.decks[0].isPlaying)
    }

    func testLoadKeepsTheTempo() async throws {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        controller.setTempoSlider(0.5, deck: 0)
        await self.load(controller, deck: 0, row: 1)
        XCTAssertEqual(controller.decks[0].track?.title, "grid2")
        XCTAssertEqual(controller.decks[0].tempo.slider, 0.5)
        let timePitch = try XCTUnwrap(self.engine.testing_nodes.decks[0][1] as? AVAudioUnitTimePitch)
        XCTAssertEqual(timePitch.rate, 1.05, accuracy: 1e-6)
    }

    func testLoadKeepsSyncOnlyWithAGrid() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        await self.load(controller, deck: 1)
        controller.syncPressed(deck: 1)
        await self.load(controller, deck: 1, row: 0)
        XCTAssertTrue(controller.decks[1].sync)
        await self.load(controller, deck: 1, row: 2)
        XCTAssertFalse(controller.decks[1].sync)
    }

    func testUnknownTrackLoadsAtZeroWithoutSync() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0, row: 2)
        XCTAssertEqual(controller.decks[0].track?.title, "plain")
        XCTAssertEqual(controller.decks[0].position, 0)
        await self.load(controller, deck: 1, row: 1)
        controller.playPressed(deck: 1)
        controller.syncPressed(deck: 0)
        XCTAssertFalse(controller.decks[0].sync)
    }

    func testCueCommandsReachEngine() async throws {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        controller.playPressed(deck: 0)
        try self.render(seconds: 0.5)
        controller.cueDown(deck: 0)
        controller.cueUp(deck: 0)
        controller.tick()
        XCTAssertFalse(controller.decks[0].isPlaying)
        XCTAssertEqual(controller.decks[0].position, 0.5, accuracy: 1e-6)
    }

    func testSyncFollowsMostRecent() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        await self.load(controller, deck: 1)
        controller.playPressed(deck: 0)
        controller.playPressed(deck: 1)
        controller.syncPressed(deck: 1)
        XCTAssertTrue(controller.decks[1].sync)
        controller.syncPressed(deck: 0)
        XCTAssertTrue(controller.decks[0].sync)
        XCTAssertFalse(controller.decks[1].sync)
    }

    func testSyncRateTracksLeaderTempo() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        await self.load(controller, deck: 1)
        controller.setTempoSlider(0.5, deck: 0)
        controller.playPressed(deck: 0)
        controller.playPressed(deck: 1)
        controller.syncPressed(deck: 1)
        controller.tick()
        XCTAssertEqual(controller.decks[1].tempo.rate, 1.05, accuracy: 1e-6)
    }

    func testSyncOnAPausedDeckStartsInPhase() async throws {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        await self.load(controller, deck: 1)
        controller.playPressed(deck: 0)
        try self.render(seconds: 0.3)
        controller.syncPressed(deck: 1)
        XCTAssertTrue(controller.decks[1].sync)
        XCTAssertFalse(controller.decks[1].isPlaying)
        XCTAssertEqual(controller.decks[1].position, 0.5, accuracy: 1e-6)
        controller.playPressed(deck: 1)
        controller.tick()
        let phases = controller.decks.map { deck in
            let beat = self.grid?.beat(at: deck.position) ?? .nan
            return beat - beat.rounded(.down)
        }
        XCTAssertEqual(phases[0], phases[1], accuracy: 0.02)
        XCTAssertGreaterThan(phases[0], 0.3)
    }

    func testCancellingSyncHoldsTheTempo() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        await self.load(controller, deck: 1)
        controller.setTempoSlider(0.5, deck: 0)
        controller.syncPressed(deck: 1)
        controller.setTempoSlider(-0.5, deck: 1)
        controller.stepTempo(1, deck: 1)
        XCTAssertEqual(controller.decks[1].tempo.slider, 0)
        XCTAssertEqual(controller.decks[1].tempo.rate, 1.05, accuracy: 1e-6)
        controller.syncPressed(deck: 1)
        XCTAssertFalse(controller.decks[1].sync)
        XCTAssertEqual(controller.decks[1].tempo.rate, 1.05, accuracy: 1e-6)
    }

    func testJogMovesAPausedTrack() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        controller.jogTurn(deck: 0, turns: 0.5, elapsed: 0.1)
        XCTAssertEqual(controller.decks[0].position, 1.4, accuracy: 1e-3)
        XCTAssertFalse(controller.decks[0].isPlaying)
        XCTAssertEqual(controller.decks[0].tempo.bend, 0)
        controller.shiftHeld = true
        controller.jogTurn(deck: 0, turns: 0.1, elapsed: 0.1)
        XCTAssertEqual(controller.decks[0].position, 3.4, accuracy: 1e-3)
    }

    func testJogBendEndsWhenTheWheelStops() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        controller.playPressed(deck: 0)
        controller.jogTurn(deck: 0, turns: 0.05, elapsed: 0.1)
        XCTAssertEqual(controller.decks[0].tempo.bend, 0.05, accuracy: 1e-9)
        controller.tick()
        controller.tick()
        XCTAssertEqual(controller.decks[0].tempo.bend, 0.05, accuracy: 1e-9)
        controller.tick()
        XCTAssertEqual(controller.decks[0].tempo.bend, 0)
    }

    func testHeldJogKeyCreepsAPausedTrack() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        controller.setBend(0.03, deck: 0)
        for _ in 0 ..< 30 {
            controller.tick()
        }
        XCTAssertEqual(controller.decks[0].position, 0.75, accuracy: 0.01)
        XCTAssertEqual(controller.decks[0].tempo.bend, 0.03, accuracy: 1e-9)
    }

    func testShiftSyncCyclesRange() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        controller.shiftHeld = true
        controller.syncPressed(deck: 0)
        XCTAssertEqual(controller.decks[0].tempo.range, .sixteen)
        XCTAssertFalse(controller.decks[0].sync)
    }

    func testPeaksArriveAfterLoad() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        XCTAssertNotNil(controller.decks[0].peaks)
    }

    func testEffectiveBPMIncludesTempo() async {
        let controller = self.makeController()
        await self.load(controller, deck: 0)
        controller.setTempoSlider(0.1, deck: 0)
        XCTAssertEqual(controller.effectiveBPM(deck: 0) ?? 0, 121.2, accuracy: 1e-6)
    }

    func testRowInfoIsFetchedOnceAndCached() async {
        let controller = self.makeController()
        let tracks = Array(controller.playlistTracks.prefix(2))
        controller.requestRowInfo(tracks)
        await controller.pendingRowInfo?.value
        XCTAssertEqual(controller.rowInfo[tracks[0].id]?.camelotKey, "8A")
        XCTAssertEqual(controller.rowInfo[tracks[1].id]?.bpm, 120)
        controller.requestRowInfo(tracks)
        XCTAssertNil(controller.pendingRowInfo)
    }
}
