@testable import AmpX
import AVFoundation
import XCTest

private struct ClickSource: DecksTrackSource {
    let infos: [String: DeckTrackInfo]

    func info(for track: Track) async -> DeckTrackInfo {
        self.infos[track.title] ?? DeckTrackInfo(bpm: nil, camelotKey: nil, grid: nil, cues: [])
    }
}

/// BEAT SYNC as heard: deck 1 plays a click track on the left, deck 2 another on the right.
@MainActor
final class DecksBeatSyncTests: XCTestCase {
    private var urls: [URL] = []
    private var avEngine: AVAudioEngine!
    private var engine: DecksAudioEngine!
    private var controller: DecksController!
    private var frame: Int64 = 0

    override func tearDown() async throws {
        self.engine?.stop()
        for url in self.urls {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func load(_ bpms: [Double]) async throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        self.avEngine = AVAudioEngine()
        try self.avEngine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        self.engine = DecksAudioEngine(engine: self.avEngine)
        try self.engine.start(routing: .split)
        let playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        var infos: [String: DeckTrackInfo] = [:]
        for (index, bpm) in bpms.enumerated() {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("decks-sync-\(UUID().uuidString).caf")
            try self.urls.append(ClickTrack.write(url, bpm: bpm, seconds: 40))
            playlist.addTracks([Track(title: "\(index)", artist: "A", duration: 40, url: url)])
            let grid = MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: 40)
            infos["\(index)"] = DeckTrackInfo(bpm: bpm, camelotKey: nil, grid: grid, cues: [])
        }
        self.controller = DecksController(playlist: playlist, source: ClickSource(infos: infos), engine: self.engine)
        self.controller.mixer.crossfader = 0
        self.controller.mixer.channels[0].fader = 1
        self.controller.mixer.channels[1].cue = true
        self.controller.mixer.headphonesMix = 0
        self.controller.mixer.headphonesLevel = 1
        self.controller.mixer.masterLevel = 1
        for deck in 0 ..< 2 {
            self.controller.browse.move(deck - (self.controller.browse.highlighted ?? 0), count: 2)
            self.controller.load(deck: deck)
            await self.controller.pendingLoad(deck)?.value
        }
        // Offline, unlike on a device, a player has no clock until it has played once.
        self.controller.playPressed(deck: 0)
        self.controller.playPressed(deck: 1)
        try self.play(seconds: 0.1)
        for deck in 0 ..< 2 {
            self.controller.playPressed(deck: deck)
            self.controller.seek(deck: deck, to: 0)
        }
        try self.play(seconds: 0.2)
    }

    /// Offline, unlike on a device, a player's clock is off by its read-ahead unless it starts at a set time.
    private func startLeader() throws {
        self.controller.playPressed(deck: 0)
        self.engine.seek(deck: 0, to: 0, play: true, keepingTime: true)
        try self.play(seconds: 3.13)
    }

    /// Plays on with the clock ticking, and returns how late each of deck 2's clicks is, in seconds.
    @discardableResult
    private func play(seconds: Double) throws -> [Double] {
        let recorder = ClickRecorder()
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: self.avEngine.manualRenderingFormat, frameCapacity: 4096))
        for index in 0 ..< Int(seconds * 44100 / 512) {
            _ = try self.avEngine.renderOffline(512, to: buffer)
            recorder.add(deck: 0, buffer, channel: 0, at: self.frame)
            recorder.add(deck: 1, buffer, channel: 1, at: self.frame)
            self.frame += 512
            if index % 3 == 0 {
                self.controller.tick()
            }
        }
        return recorder.gaps()
    }

    private func assertTogether(_ gaps: [Double], count: Int = 8, within limit: Double = 0.005, _ message: String, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(gaps.count, count, message, line: line)
        XCTAssertLessThan(gaps.map(abs).max() ?? 1, limit, message, line: line)
    }

    func testSyncWhilePlayingPutsTheBeatsTogether() async throws {
        for bpms in [[120.0, 120], [120, 126], [126, 120]] {
            try await self.load(bpms)
            try self.startLeader()
            self.controller.playPressed(deck: 1)
            try self.play(seconds: 2.17)
            self.controller.syncPressed(deck: 1)
            try self.play(seconds: 1)
            try self.assertTogether(self.play(seconds: 14), count: 20, "\(bpms)")
        }
    }

    func testPlayWithSyncOnStartsTogether() async throws {
        for bpms in [[120.0, 120], [120, 126], [126, 120]] {
            try await self.load(bpms)
            try self.startLeader()
            self.controller.syncPressed(deck: 1)
            self.controller.playPressed(deck: 1)
            try self.play(seconds: 1)
            try self.assertTogether(self.play(seconds: 14), count: 20, "\(bpms)")
        }
    }

    private func startSynced() async throws {
        try await self.load([120, 126])
        try self.startLeader()
        self.controller.syncPressed(deck: 1)
        self.controller.playPressed(deck: 1)
        try self.play(seconds: 2)
    }

    func testSyncFollowsTheOtherDecksTempo() async throws {
        try await self.startSynced()
        self.controller.setTempoSlider(0.31, deck: 0)
        try self.play(seconds: 1)
        try self.assertTogether(self.play(seconds: 8), count: 10, "after TEMPO")
        XCTAssertEqual(self.controller.effectiveBPM(deck: 1) ?? 0, 123.72, accuracy: 0.001, "the screen shows the matched tempo")
    }

    func testAHotCueJumpStaysOnTheBeat() async throws {
        try await self.startSynced()
        self.controller.pad(1, deck: 1)
        try self.play(seconds: 3.4)
        self.controller.pad(1, deck: 1)
        try self.play(seconds: 0.5)
        try self.assertTogether(self.play(seconds: 6), "after the jump")
    }

    /// A nudge with the jog wheel corrects a wrong grid by ear, so BEAT SYNC must not undo it.
    func testSyncKeepsAJogNudge() async throws {
        try await self.startSynced()
        self.controller.setBend(0.05, deck: 1)
        try self.play(seconds: 0.8)
        self.controller.setBend(0, deck: 1)
        try self.play(seconds: 0.5)
        let gaps = try self.play(seconds: 8)
        XCTAssertGreaterThanOrEqual(gaps.count, 8)
        for gap in gaps {
            XCTAssertEqual(gap, -0.04, accuracy: 0.012)
        }
        XCTAssertEqual(gaps.max() ?? 0, gaps.min() ?? 1, accuracy: 0.005, "it holds still")
    }
}
