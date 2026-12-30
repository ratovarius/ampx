@testable import AmpX
import AVFoundation
import XCTest

/// DJ mode spec Revision 2 § Transitions, § Clock, completion and transport. Ticks are injected with
/// `testing_tick(outgoingFileTime:)`; the real 10 ms ticker is off in these tests.
@MainActor
final class AudioPlayerTransitionTests: XCTestCase {
    private var player: AudioPlayer!
    private var trackA: Track!
    private var trackB: Track!
    @MainActor private final class Events {
        var changes: [Track] = []
        var cancellations = 0
        var finished = 0
    }

    private let events = Events()
    private var changes: [Track] {
        self.events.changes
    }

    private var cancellations: Int {
        self.events.cancellations
    }

    private var finished: Int {
        self.events.finished
    }

    override func setUpWithError() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        self.trackA = try Track(title: "A", artist: "T", url: Self.tone(directory.appendingPathComponent("a.caf"), frequency: 220))
        self.trackB = try Track(title: "B", artist: "T", url: Self.tone(directory.appendingPathComponent("b.caf"), frequency: 330))
        self.player = try AudioPlayer(
            installRemoteCommands: false,
            eqSettingsStore: EQSettingsStore(userDefaults: XCTUnwrap(UserDefaults(suiteName: "AmpX.player.\(UUID().uuidString)")))
        )
        self.player.testing_manualBlendTicks = true
        let events = self.events
        self.player.onAutomixTrackChanged = { track in events.changes.append(track) }
        self.player.onTransitionCancelled = { events.cancellations += 1 }
        self.player.onTrackFinished = { events.finished += 1 }
    }

    override func tearDownWithError() throws {
        self.player.stop()
        self.player = nil
    }

    /// 30 s stereo sine at 44.1 kHz.
    private static func tone(_ url: URL, frequency: Double) throws -> URL {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(44100 * 30)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0 ..< 2 {
            let samples = buffer.floatChannelData![channel]
            for index in 0 ..< Int(frames) {
                samples[index] = Float(0.2 * sin(2 * .pi * frequency * Double(index) / 44100))
            }
        }
        try file.write(from: buffer)
        return url
    }

    private func plan(_ kind: MixPlan.Kind = .beatmatched(rate: 1.02, transition: .crossfade)) -> MixPlan {
        MixPlan(kind: kind, outgoingStart: 10, incomingStart: 0, length: 8, blendBars: 4, switchTime: 14)
    }

    private func settle() {
        let queue = expectation(description: "queue")
        self.player.testing_afterAudioQueueFlush { queue.fulfill() }
        self.wait(for: [queue], timeout: 2)
        let main = expectation(description: "main")
        Task { @MainActor in
            await Task.yield()
            main.fulfill()
        }
        self.wait(for: [main], timeout: 2)
    }

    private func snapshot() -> [AudioPlayer.DeckSnapshot] {
        let done = expectation(description: "snapshot")
        let box = SendableBox<[AudioPlayer.DeckSnapshot]>([])
        self.player.testing_deckSnapshot { decks in
            box.value = decks
            done.fulfill()
        }
        self.wait(for: [done], timeout: 2)
        return box.value
    }

    private func startA() {
        let loaded = expectation(description: "load")
        self.player.loadTrack(self.trackA) { _ in loaded.fulfill() }
        self.wait(for: [loaded], timeout: 5)
        self.player.play()
        self.settle()
    }

    @discardableResult
    private func prepare(
        _ plan: MixPlan? = nil,
        track: Track? = nil,
        outgoingGrid: MixGrid? = nil,
        incomingGrid: MixGrid? = nil
    ) -> (UUID, Bool) {
        let token = UUID()
        let done = expectation(description: "prepare")
        let box = SendableBox(false)
        self.player.prepareTransition(
            PreparedTransition(
                token: token, track: track ?? self.trackB, plan: plan ?? self.plan(), incomingGrid: incomingGrid, outgoingGrid: outgoingGrid
            )
        ) { ok in
            box.value = ok
            done.fulfill()
        }
        self.wait(for: [done], timeout: 5)
        return (token, box.value)
    }

    private func arm(_ plan: MixPlan? = nil, outgoingGrid: MixGrid? = nil, incomingGrid: MixGrid? = nil) {
        let (token, ok) = self.prepare(plan, outgoingGrid: outgoingGrid, incomingGrid: incomingGrid)
        XCTAssertTrue(ok)
        self.player.armTransition(token: token)
        self.settle()
    }

    private func tick(_ time: Double) {
        self.player.testing_tick(outgoingFileTime: time)
        self.settle()
    }

    private func live(_ decks: [AudioPlayer.DeckSnapshot]) -> AudioPlayer.DeckSnapshot {
        decks.first(where: \.isLive)!
    }

    private func idle(_ decks: [AudioPlayer.DeckSnapshot]) -> AudioPlayer.DeckSnapshot {
        decks.first { !$0.isLive }!
    }

    func testPrepareLoadsIdleDeckWithoutPlaying() {
        self.startA()
        XCTAssertTrue(self.prepare().1)
        let decks = self.snapshot()
        XCTAssertFalse(self.idle(decks).isPlaying)
        XCTAssertEqual(self.idle(decks).fade, 0)
        XCTAssertTrue(self.live(decks).isPlaying)
        XCTAssertEqual(self.player.currentTrack?.title, "A")
    }

    func testArmedBlendRampsEqualPower() {
        self.startA()
        self.arm()
        XCTAssertEqual(self.idle(self.snapshot()).rate, 522.0 / 512)
        for quarter in 0 ... 4 {
            let progress = Double(quarter) / 4
            self.tick(10 + 8 * progress)
            let decks = self.snapshot()
            let (outgoing, incoming) = (decks[0], decks[1])
            if quarter < 4 {
                XCTAssertEqual(outgoing.fade, Float(cos(progress * .pi / 2)), accuracy: 0.001)
                XCTAssertEqual(incoming.fade, Float(sin(progress * .pi / 2)), accuracy: 0.001)
            }
        }
    }

    func testTransportSwitchesOnceAtSwitchTime() {
        self.startA()
        self.arm()
        self.tick(13)
        XCTAssertEqual(self.changes.count, 0)
        XCTAssertEqual(self.player.currentTrack?.title, "A")
        self.tick(14)
        self.tick(15)
        XCTAssertEqual(self.changes.map(\.title), ["B"])
        XCTAssertEqual(self.player.currentTrack?.title, "B")
        XCTAssertEqual(self.player.liveDeckIndex, 1)
    }

    func testOutgoingCompletionDoesNotCallOnTrackFinished() {
        self.startA()
        self.arm()
        self.tick(11)
        self.player.testing_simulateTrackCompletion()
        self.settle()
        XCTAssertEqual(self.finished, 0)
    }

    func testBassSwapCutMovesFromIncomingToOutgoing() {
        self.startA()
        self.arm(self.plan(.beatmatched(rate: 1, transition: .bassSwap)))
        self.tick(12)
        var decks = self.snapshot()
        XCTAssertFalse(decks[0].lowCut)
        XCTAssertTrue(decks[1].lowCut)
        self.tick(14.5)
        decks = self.snapshot()
        XCTAssertTrue(decks[0].lowCut)
        XCTAssertFalse(decks[1].lowCut)
    }

    func testSeekMidBlendAbortsAndRestoresLiveDeck() {
        self.startA()
        self.arm()
        self.tick(12)
        self.player.seek(to: 5)
        self.settle()
        let decks = self.snapshot()
        XCTAssertEqual(self.live(decks).fade, 1)
        XCTAssertFalse(self.live(decks).lowCut)
        XCTAssertFalse(self.idle(decks).isPlaying)
        XCTAssertEqual(self.cancellations, 1)
        XCTAssertEqual(self.player.currentTrack?.title, "A")
    }

    private func grid(_ bpm: Double) -> MixGrid? {
        MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: 30)
    }

    private func wait(_ seconds: Double) {
        let done = expectation(description: "wait")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        self.wait(for: [done], timeout: seconds + 2)
    }

    /// Final review: the two players pause and resume in different render cycles, 12 to 21 ms apart. Measured on the
    /// decks' audio: two click tracks, beat-matched.
    func testPauseMidBlendKeepsBeatsTogether() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        self.trackA = try Track(
            title: "A",
            artist: "T",
            url: ClickTrack.write(directory.appendingPathComponent("a.caf"), bpm: 128, seconds: 30)
        )
        self.trackB = try Track(
            title: "B",
            artist: "T",
            url: ClickTrack.write(directory.appendingPathComponent("b.caf"), bpm: 125, seconds: 30)
        )
        let plan = MixPlan(
            kind: .beatmatched(rate: 1.024, transition: .bassSwap),
            outgoingStart: 0.9375, incomingStart: 0, length: 4, blendBars: 16, switchTime: 3
        )
        let recorder = ClickRecorder()
        self.startA()
        self.arm(plan, outgoingGrid: self.grid(128), incomingGrid: self.grid(125))
        self.tick(2)
        self.player.testing_tapDecks { deck, buffer, time in recorder.add(deck: deck, buffer, at: time.sampleTime) }
        self.wait(2)
        // The second pause comes after the switch, with B live.
        for time in [2, 3.2] {
            self.tick(time)
            self.player.pause()
            self.settle()
            self.player.resume()
            self.wait(1.6)
        }
        let gaps = recorder.gaps()
        XCTAssertGreaterThanOrEqual(gaps.count, 6)
        XCTAssertTrue(gaps.allSatisfy { abs($0) < 0.004 }, "\(gaps)")
        XCTAssertTrue(self.player.isBlending)
        XCTAssertEqual(self.changes.map(\.title), ["B"])
        XCTAssertEqual(self.finished, 0, "restarting B is not B ending")
    }

    /// Automix window spec § MIX NOW, on the decks' audio with the real blend ticks.
    func testMixNowKeepsKicksTogether() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        self.trackA = try Track(
            title: "A",
            artist: "T",
            url: ClickTrack.write(directory.appendingPathComponent("a.caf"), bpm: 128, seconds: 30)
        )
        self.trackB = try Track(
            title: "B",
            artist: "T",
            url: ClickTrack.write(directory.appendingPathComponent("b.caf"), bpm: 125, seconds: 30)
        )
        func track(_ bpm: Double) -> AutomixTrack {
            AutomixTrack(duration: 30, trackClass: .steady, grid: self.grid(bpm), phrases: nil)
        }
        let recorder = ClickRecorder()
        self.player.testing_manualBlendTicks = false
        self.player.setVolume(0)
        self.startA()
        self.wait(0.5)
        let state = try XCTUnwrap(self.player.liveEffectiveState())
        let plan = try XCTUnwrap(MixPoints.planNow(
            outgoing: track(128), incoming: track(125), outgoingRate: state.rate, outgoingPosition: state.fileTime,
            settings: AutomixSettings()
        ))
        XCTAssertEqual(plan.blendBars, 8)
        self.arm(plan, outgoingGrid: self.grid(128), incomingGrid: self.grid(125))
        self.player.testing_tapDecks { deck, buffer, time in recorder.add(deck: deck, buffer, at: time.sampleTime) }
        self.wait(plan.outgoingStart - state.fileTime + 5)
        let gaps = recorder.gaps()
        XCTAssertGreaterThanOrEqual(gaps.count, 4)
        XCTAssertTrue(gaps.allSatisfy { abs($0) < 0.004 }, "\(gaps)")
        XCTAssertTrue(self.player.isBlending)
    }

    /// Final review: the unit plays multiples of 1/512, so the rounding is carried from bar to bar.
    func testBlendRateCarriesRoundingFromBarToBar() throws {
        let (a, b) = try (XCTUnwrap(self.grid(128)), XCTUnwrap(self.grid(125)))
        let plan = MixPlan(
            kind: .beatmatched(rate: 1.024, transition: .crossfade),
            outgoingStart: 0, incomingStart: 0, length: 29, blendBars: 16, switchTime: 28
        )
        self.startA()
        self.arm(plan, outgoingGrid: a, incomingGrid: b)
        let rates = (0 ..< 14).map { bar -> Double in
            self.tick(Double(bar) * 1.875 + 0.1)
            return Double(self.idle(self.snapshot()).rate)
        }
        XCTAssertTrue(rates.allSatisfy { ($0 * 512).rounded() == $0 * 512 }, "\(rates)")
        XCTAssertEqual(rates.reduce(0, +) / 14, 1.024, accuracy: 0.5 / 512 / 14 + 1e-9)
    }

    func testPauseMidBlendThenSeekAborts() {
        self.startA()
        self.arm()
        self.tick(12)
        self.player.pause()
        self.settle()
        XCTAssertFalse(self.snapshot().contains(where: \.isPlaying), "pause freezes both decks")
        self.player.seek(to: 5)
        self.settle()
        let decks = self.snapshot()
        XCTAssertEqual(self.live(decks).fade, 1)
        XCTAssertFalse(self.idle(decks).isPlaying)
        XCTAssertEqual(self.cancellations, 1)
    }

    func testCompleteTransitionNowGivesIncomingFullGain() {
        self.startA()
        self.arm()
        self.tick(11)
        XCTAssertTrue(self.player.isBlending)
        XCTAssertTrue(self.player.completeTransitionNow())
        self.settle()
        let decks = self.snapshot()
        XCTAssertEqual(self.player.liveDeckIndex, 1)
        XCTAssertEqual(self.live(decks).fade, 1)
        XCTAssertFalse(self.idle(decks).isPlaying)
        XCTAssertEqual(self.player.currentTrack?.title, "B")
        XCTAssertEqual(self.changes.count, 1)
        XCTAssertFalse(self.player.isBlending)
        XCTAssertFalse(self.player.completeTransitionNow(), "nothing left to complete")
    }

    /// The per-bar rate can move after the switch; easing starts from the deck's final rate.
    func testLiveRateFollowsDeckAtBlendEnd() {
        self.startA()
        self.arm()
        self.tick(14)
        XCTAssertEqual(self.player.liveRate, 522.0 / 512)
        self.player.testing_configureDeck(1, rate: 1.03, fade: 1, lowCut: false)
        self.tick(18)
        XCTAssertEqual(self.player.liveRate, 527.0 / 512)
    }

    func testPrepareFailureLeavesOutgoingPlaying() {
        self.startA()
        let missing = Track(title: "Gone", artist: "T", url: URL(fileURLWithPath: "/tmp/missing-\(UUID().uuidString).caf"))
        XCTAssertFalse(self.prepare(track: missing).1)
        let decks = self.snapshot()
        XCTAssertTrue(self.live(decks).isPlaying)
        XCTAssertEqual(self.live(decks).fade, 1)
        XCTAssertEqual(self.player.currentTrack?.title, "A")
    }

    func testReplayGainArrivingMidBlendKeepsFadeEnvelope() {
        self.startA()
        self.player.setVolumeNormalizationEnabled(true)
        self.arm()
        self.tick(12)
        let before = self.snapshot()[1]
        self.player.testing_setReplayGain(ReplayGain(trackGainDB: -6), deck: 1)
        self.settle()
        let after = self.snapshot()[1]
        XCTAssertEqual(after.fade, before.fade)
        XCTAssertEqual(after.playerVolume, pow(10, -6.0 / 20), accuracy: 1e-4)
    }

    func testLoadTrackCancelsArmedTransition() {
        self.startA()
        self.arm()
        let loaded = expectation(description: "load")
        self.player.loadTrack(self.trackA) { _ in loaded.fulfill() }
        self.wait(for: [loaded], timeout: 5)
        self.settle()
        XCTAssertFalse(self.snapshot().contains(where: \.isPlaying))
        XCTAssertEqual(self.cancellations, 1)
        XCTAssertEqual(self.player.liveDeckIndex, 0)
    }

    /// Review finding 3: a cancel followed at once by a new prepare must leave the slot to the new track, so its
    /// ReplayGain read is applied.
    func testReprepareAfterCancelKeepsIncomingTrackSlot() {
        self.startA()
        XCTAssertTrue(self.prepare().1)
        self.player.cancelTransition()
        let second = Track(title: "B2", artist: "T", url: self.trackB.url)
        XCTAssertTrue(self.prepare(track: second).1)
        self.settle()
        XCTAssertEqual(self.player.testing_deckTrackID(1), second.id)
    }

    /// PR 17 review: the same track prepared again right after a cancel keeps its slot (and so its ReplayGain).
    func testReprepareSameTrackAfterCancelKeepsSlot() {
        self.startA()
        XCTAssertTrue(self.prepare().1)
        self.player.cancelTransition()
        XCTAssertTrue(self.prepare().1)
        self.settle()
        XCTAssertEqual(self.player.testing_deckTrackID(1), self.trackB.id)
    }

    /// PR 17 review: a load started after the queue switched decks, but before the switch reached the MainActor,
    /// keeps the transport; the deck mirror still follows the queue's live deck.
    func testLoadRacingSwitchKeepsNewTrack() {
        self.startA()
        self.arm()
        self.player.testing_tick(outgoingFileTime: 14)
        let manual = Track(title: "Manual", artist: "T", url: self.trackA.url)
        let loaded = expectation(description: "load")
        self.player.loadTrack(manual) { _ in loaded.fulfill() }
        self.wait(for: [loaded], timeout: 5)
        self.settle()
        XCTAssertTrue(self.changes.isEmpty)
        XCTAssertEqual(self.player.currentTrack?.id, manual.id)
        XCTAssertEqual(self.player.liveDeckIndex, 1)
        XCTAssertEqual(self.player.testing_deckTrackID(1), manual.id)
        XCTAssertTrue(self.snapshot()[1].isLive)
    }

    /// PR 17 review: B running out before the switch (a clip shorter than the blend) still advances past it.
    func testIncomingEndingBeforeSwitchAdvances() {
        self.startA()
        self.arm()
        self.tick(11)
        self.player.testing_simulateIncomingCompletion()
        // The completion, the finish and the track end each take one more audio-queue turn.
        for _ in 0 ..< 3 {
            self.settle()
        }
        XCTAssertEqual(self.changes.map(\.title), ["B"])
        XCTAssertEqual(self.finished, 1)
        XCTAssertFalse(self.player.isBlending)
    }

    /// Review finding 4 (spec § Tempo: Play on a stopped player starts the track at its original tempo).
    func testPlayAfterStopStartsAtOriginalTempo() {
        self.startA()
        self.player.setLiveRate(1.04)
        self.settle()
        XCTAssertEqual(self.live(self.snapshot()).rate, 532.0 / 512)
        self.player.stop()
        self.settle()
        self.player.play()
        self.settle()
        XCTAssertEqual(self.live(self.snapshot()).rate, 1)
        XCTAssertEqual(self.player.liveRate, 1)
    }

    // MARK: - Playback clock (Automix window spec § How it fits the code)

    private func playClicks(bpm: Double) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        self.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        self.trackA = try Track(title: "A", artist: "T", url: ClickTrack.write(url, bpm: bpm, seconds: 30))
        self.player.setVolume(0)
        self.startA()
    }

    func testLiveClockIsSmooth() {
        self.player.setVolume(0)
        self.startA()
        self.player.setLiveRate(1.02)
        self.wait(1)
        var times: [Double] = []
        var hosts: [Double] = []
        for _ in 0 ..< 100 {
            self.wait(0.01)
            let host = mach_absolute_time()
            hosts.append(AVAudioTime.seconds(forHostTime: host))
            times.append(self.player.liveClock(at: host)?.fileTime ?? 0)
        }
        for index in 1 ..< times.count {
            let expected = (hosts[index] - hosts[index - 1]) * 1.02
            XCTAssertEqual(times[index] - times[index - 1], expected, accuracy: 0.003)
        }
    }

    /// The picture against the sound: the clock at the moment each click leaves the deck.
    func testLiveClockMatchesHeardClicks() throws {
        try self.checkClockAgainstClicks(rate: 1)
    }

    func testLiveClockMatchesHeardClicksWhileStretched() throws {
        try self.checkClockAgainstClicks(rate: 1.03)
    }

    private func checkClockAgainstClicks(rate: Double) throws {
        try self.playClicks(bpm: 120)
        self.player.setLiveRate(rate)
        let heard = SendableBox<[Double]>([])
        self.player.testing_tapDecks { deck, buffer, time in
            guard deck == 0, let samples = buffer.floatChannelData?[0] else { return }
            let start = AVAudioTime.seconds(forHostTime: time.hostTime)
            for index in 0 ..< Int(buffer.frameLength) where abs(samples[index]) > 0.15 {
                let at = start + Double(index) / buffer.format.sampleRate
                if at - (heard.value.last ?? 0) > 0.2 { heard.value.append(at) }
            }
        }
        self.wait(4)
        let errors = heard.value.suffix(4).compactMap { at -> Double? in
            guard let time = self.player.liveClock(at: AVAudioTime.hostTime(forSeconds: at))?.fileTime else { return nil }
            return time - (time * 2).rounded() / 2
        }
        XCTAssertEqual(errors.count, 4)
        XCTAssertTrue(errors.allSatisfy { abs($0) < 0.03 }, "\(errors)")
    }

    func testLiveClockStopsWhilePaused() throws {
        self.player.setVolume(0)
        self.startA()
        self.wait(0.5)
        let before = try XCTUnwrap(self.player.liveClock(at: mach_absolute_time())).fileTime
        self.player.pause()
        self.settle()
        let paused = try XCTUnwrap(self.player.liveClock(at: mach_absolute_time())).fileTime
        XCTAssertEqual(paused, before, accuracy: 0.05)
        self.wait(0.2)
        XCTAssertEqual(try XCTUnwrap(self.player.liveClock(at: mach_absolute_time())).fileTime, paused)
    }

    func testLiveClockFollowsASeekWhilePaused() throws {
        self.player.setVolume(0)
        self.startA()
        self.wait(0.3)
        self.player.pause()
        self.settle()
        self.player.seek(to: 12)
        self.settle()
        XCTAssertEqual(try XCTUnwrap(self.player.liveClock(at: mach_absolute_time())).fileTime, 12, accuracy: 0.01)
    }

    /// Help shows a Player of its own: the user's mix must not reach it.
    func testHelpsPlayerPictureIgnoresABlend() throws {
        let playlist = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        let samples = HelpSamples(skin: ClassicModernSkin(), audioPlayer: self.player, playlistManager: playlist)
        let real = PlayerModuleContent(
            skin: ClassicModernSkin(), audioPlayer: self.player, playlistManager: playlist, onToggleModule: { _ in }
        )
        let before = try XCTUnwrap(samples.module(.player).content as? PlayerModuleContent)
        self.startA()
        self.arm()
        self.tick(11)
        XCTAssertTrue(self.player.isBlending)
        let during = try XCTUnwrap(samples.module(.player).content as? PlayerModuleContent)
        XCTAssertTrue(real.automixLight.isMixing)
        for picture in [before, during] {
            XCTAssertFalse(picture.automixLight.isMixing)
            XCTAssertFalse(picture.automixLight.isBlinking)
        }
    }

    // MARK: - Automix levels (better mixes spec § Loudness)

    /// What a track without any data plays at while Automix is on.
    private let lowered = Float(pow(10, -4.0 / 20))

    private func volumes() -> [Float] {
        self.settle()
        return self.snapshot().map(\.playerVolume)
    }

    private func setLevels(a: RekordboxLevel?, b: RekordboxLevel? = nil) {
        let urlA = self.trackA.url
        self.player.rekordboxLevel = { $0 == urlA ? a : b }
    }

    /// Waits until the deck's level has been read and applied.
    private func waitForVolume(_ expected: Float, deck: Int = 0, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while abs(self.snapshot()[deck].playerVolume - expected) > 0.005, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(self.snapshot()[deck].playerVolume, expected, accuracy: 0.005, line: line)
    }

    func testBothDecksGetTheirOwnLevel() {
        self.setLevels(a: RekordboxLevel(gain: 1, peak: 1), b: RekordboxLevel(gain: 1.5, peak: 0.5))
        self.player.setAutomixLevels(true)
        self.startA()
        self.waitForVolume(self.lowered)
        self.arm()
        self.waitForVolume(1.5 * self.lowered, deck: 1)
        self.tick(12)
        self.tick(18)
        XCTAssertEqual(self.player.liveDeckIndex, 1)
        self.waitForVolume(1.5 * self.lowered, deck: 1)
    }

    func testTogglingAutomixWhilePlayingRides() {
        self.startA()
        self.player.setAutomixLevels(true)
        XCTAssertEqual(self.volumes()[0], 1, accuracy: 0.02, "no jump")
        self.player.testing_advanceLevelRides(by: 15)
        XCTAssertEqual(self.volumes()[0], 0.794, accuracy: 0.02)

        self.player.setAutomixLevels(false)
        XCTAssertEqual(self.volumes()[0], 0.794, accuracy: 0.02, "back from where it was")
        self.player.testing_advanceLevelRides(by: 30)
        XCTAssertEqual(self.volumes()[0], 1, accuracy: 1e-4)

        self.player.setAutomixLevels(true)
        self.player.testing_advanceLevelRides(by: 30)
        XCTAssertEqual(self.volumes()[0], self.lowered, accuracy: 1e-4)
    }

    func testALevelThatComesLateRides() {
        self.player.rekordboxLevel = { _ in
            try? await Task.sleep(for: .milliseconds(1800))
            return RekordboxLevel(gain: 0.2, peak: 1)
        }
        self.player.setAutomixLevels(true)
        self.startA()
        self.wait(2.5)
        XCTAssertEqual(self.volumes()[0], self.lowered, accuracy: 0.06, "no jump")
        self.player.testing_advanceLevelRides(by: 30)
        XCTAssertEqual(self.volumes()[0], 0.2 * self.lowered, accuracy: 1e-3)
    }

    func testRideWaitsWhilePaused() {
        self.startA()
        self.player.pause()
        self.settle()
        self.player.setAutomixLevels(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(self.volumes()[0], 1, accuracy: 1e-4)
    }

    func testTogglingAutomixWhileStoppedAppliesAtOnce() {
        self.player.setAutomixLevels(true)
        XCTAssertEqual(self.volumes()[0], self.lowered, accuracy: 1e-4)
        self.player.setAutomixLevels(false)
        XCTAssertEqual(self.volumes()[0], 1, accuracy: 1e-4)
    }

    func testTogglingDuringABlendRidesBothDecks() {
        self.startA()
        self.player.setAutomixLevels(true)
        self.player.testing_advanceLevelRides(by: 30)
        self.arm()
        self.tick(12)
        XCTAssertEqual(self.volumes(), [self.lowered, self.lowered])
        self.player.setAutomixLevels(false)
        for volume in self.volumes() {
            XCTAssertEqual(volume, self.lowered, accuracy: 0.02)
        }
        self.player.testing_advanceLevelRides(by: 30)
        XCTAssertEqual(self.volumes(), [1, 1])
    }

    func testAutomixOffKeepsTodaysGain() {
        self.setLevels(a: RekordboxLevel(gain: 2, peak: 0.1))
        // The file's own tags are read in the background, and would replace the gain set here.
        let tagsRead = expectation(description: "tags read")
        let subscription = self.player.$currentReplayGain.dropFirst().first().sink { _ in tagsRead.fulfill() }
        defer { subscription.cancel() }
        self.startA()
        self.wait(for: [tagsRead], timeout: 5)
        self.player.testing_setReplayGain(ReplayGain(trackGainDB: -6), deck: 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(self.volumes()[0], 1)
        self.player.setVolumeNormalizationEnabled(true)
        XCTAssertEqual(self.volumes()[0], pow(10, -6.0 / 20), accuracy: 1e-4)
    }

    /// The library opens after the first track was loaded.
    func testLevelReloadsForALoadedTrack() {
        self.player.setAutomixLevels(true)
        self.startA()
        self.waitForVolume(self.lowered)
        self.setLevels(a: RekordboxLevel(gain: 0.5, peak: 1))
        self.player.reloadRekordboxLevel()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(self.volumes()[0], self.lowered, accuracy: 0.03, "no jump")
        self.player.testing_advanceLevelRides(by: 30)
        XCTAssertEqual(self.volumes()[0], 0.5 * self.lowered, accuracy: 1e-3)
    }

    func testLateLevelOfAnotherTrackIsDropped() {
        let urlA = self.trackA.url
        self.player.rekordboxLevel = { url in
            guard url == urlA else { return RekordboxLevel(gain: 1.5, peak: 0.5) }
            try? await Task.sleep(for: .milliseconds(300))
            return RekordboxLevel(gain: 0.2, peak: 1)
        }
        self.player.setAutomixLevels(true)
        let loaded = expectation(description: "load")
        self.player.loadTrack(self.trackA)
        self.player.loadTrack(self.trackB) { _ in loaded.fulfill() }
        self.wait(for: [loaded], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(self.volumes()[0], 1.5 * self.lowered, accuracy: 1e-3)
    }
}
