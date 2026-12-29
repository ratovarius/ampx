@testable import AmpX
import AVFoundation
import os
import XCTest

/// Lights spec § Goals: one setting, off by default and remembered, that follows the player.
@MainActor
final class LightsControllerTests: XCTestCase {
    private struct NoSource: Error {}

    private var defaults: UserDefaults!
    private var player: AudioPlayer!
    private var library: MockAutomixLibrary!
    private var automix: AutomixCoordinator!
    private let outputs = OSAllocatedUnfairLock(initialState: [FakeLightsOutput]())

    override func setUp() async throws {
        try await super.setUp()
        self.defaults = UserDefaults(suiteName: UUID().uuidString)
        self.player = AudioPlayer(installRemoteCommands: false)
        let library = MockAutomixLibrary()
        self.library = library
        self.automix = AutomixCoordinator(
            settings: AutomixSettingsStore(defaults: self.defaults),
            playlist: PlaylistManager(
                audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
                alertPresenter: SilentPlaylistAlertPresenter()
            ),
            deck: self.player, library: { library }, clock: .manual
        )
    }

    private func makeLights() -> LightsController {
        let outputs = self.outputs
        return LightsController(defaults: self.defaults, player: self.player, automix: self.automix) {
            let output = FakeLightsOutput()
            outputs.withLock { $0.append(output) }
            return output
        }
    }

    private var made: [FakeLightsOutput] {
        self.outputs.withLock { $0 }
    }

    private func wait(_ what: String, line: UInt = #line, until condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), what, line: line)
    }

    func testOffByDefaultAndRemembered() async {
        let lights = self.makeLights()
        XCTAssertFalse(lights.isOn)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(self.made.isEmpty)
        lights.toggle()
        await self.wait("a source") { self.made.count == 1 }
        await lights.shutDown()

        let next = self.makeLights()
        XCTAssertTrue(next.isOn)
        await self.wait("a source") { self.made.count == 2 }
        next.toggle()
        await self.wait("no source") { self.made[1].isClosed }
        XCTAssertFalse(self.makeLights().isOn)
    }

    func testFollowsTheSetting() {
        let lights = self.makeLights()
        XCTAssertFalse(self.automix.feedsLights)
        lights.toggle()
        XCTAssertTrue(lights.isOn && self.automix.feedsLights)
        lights.toggle()
        XCTAssertFalse(lights.isOn || self.automix.feedsLights)
        self.defaults.set(true, forKey: LightsController.settingsKey)
        _ = self.makeLights()
        XCTAssertTrue(self.automix.feedsLights)
    }

    func testQuickTogglesEndInTheLastState() async {
        let lights = self.makeLights()
        for _ in 0 ..< 5 {
            lights.toggle()
        }
        await self.wait("three sources") { self.made.count == 3 }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(self.made.map(\.isClosed), [true, true, false])
        await lights.shutDown()
    }

    func testFailureTurnsItOff() async {
        let lights = LightsController(defaults: self.defaults, player: self.player, automix: self.automix) { throw NoSource() }
        lights.toggle()
        await self.wait("off") { !lights.isOn }
        XCTAssertFalse(self.automix.feedsLights)
    }

    /// Silence with a steady beat and a drop from the start.
    private func silence(seconds: Double = 10, bpm: Double = 120, genre: String? = nil) throws -> Track {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        self.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(44100 * seconds)))
        buffer.frameLength = buffer.frameCapacity
        try file.write(from: buffer)
        let row = genre.map {
            LibraryRow(
                id: UUID(), rootID: UUID(), url: url, title: "Silence", artist: "", album: "", albumArtist: "", genre: $0,
                trackNumber: nil, duration: seconds, fileSize: 1, bpm: bpm, musicalKey: nil, camelotKey: nil, bitrate: 0,
                bitrateIsDerived: false, codec: "caf", isAvailable: true, searchKey: "silence"
            )
        }
        self.library.tracks[url] = (row, AutomixTrack(
            duration: seconds, trackClass: .steady,
            grid: MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: seconds),
            phrases: RekordboxPhraseAnalysis(mood: 1, endBeat: Int(seconds * bpm / 60), phrases: [RekordboxPhrase(beat: 1, kind: .chorus)])
        ))
        return Track(title: "Silence", artist: "", url: url)
    }

    /// Next in the middle of a real mix, with and without a track after the next one.
    func testNextDuringAMixKeepsTheBeat() async throws {
        for count in [2, 3] {
            let tracks = try (0 ..< count).map { _ in try self.silence(seconds: 60, bpm: 240) }
            let player = AudioPlayer(installRemoteCommands: false)
            self.addTeardownBlock { @MainActor in player.stop() }
            let playlist = PlaylistManager(
                audioPlayer: player, restoreBookmarks: false, restorePlaylist: false, alertPresenter: SilentPlaylistAlertPresenter()
            )
            let settings = try AutomixSettingsStore(defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))
            settings.settings.enabled = true
            settings.settings.continueWithMixesWell = false
            let library = try XCTUnwrap(self.library)
            let automix = AutomixCoordinator(settings: settings, playlist: playlist, deck: player, library: { library })
            let output = FakeLightsOutput()
            let lights = try LightsController(
                defaults: XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)), player: player, automix: automix
            ) { output }
            lights.toggle()

            playlist.addTracks(tracks)
            playlist.currentIndex = 0
            await withCheckedContinuation { done in player.loadTrack(tracks[0]) { _ in done.resume() } }
            player.play()
            await self.wait("a mix to start") { automix.canMixNow }
            await automix.mixNow()
            await self.wait("the mix") { automix.status.phase == .mixing && output.kinds.contains(.clock) }
            try await Task.sleep(for: .milliseconds(300))
            playlist.next()
            await self.wait("the next track") { player.currentTrack?.id == tracks[1].id }
            try await Task.sleep(for: .milliseconds(700))
            XCTAssertEqual(automix.status.now?.trackID, tracks[1].id)
            XCTAssertFalse(output.kinds.contains(.stop), "\(count) tracks")
            XCTAssertEqual(output.kinds.filter { $0 == .noteOn(67) }.count, 1, "\(count) tracks")
            await lights.shutDown()
            player.stop()
        }
    }

    /// The real player, its clock and the coordinator, through play, pause, resume and quit.
    func testFollowsThePlayer() async throws {
        let track = try self.silence(genre: "Psy-Trance")
        let lights = self.makeLights()
        lights.toggle()
        let player = try XCTUnwrap(self.player)
        self.addTeardownBlock { @MainActor in player.stop() }
        await withCheckedContinuation { done in player.loadTrack(track) { _ in done.resume() } }
        player.play()
        await self.wait("playing") { player.isPlaying }
        await self.automix.tick()

        let output = try XCTUnwrap(self.made.first)
        await self.wait("the beat and the drop") {
            Set(output.kinds).isSuperset(of: [.start, .clock, .noteOn(60), .noteOn(64), .noteOn(71)])
        }

        player.pause()
        await self.wait("Stop") { output.kinds.contains(.stop) }
        XCTAssertFalse(output.kinds.contains(.noteOff(64)))

        await lights.shutDown()
        for note in Set(output.kinds.compactMap { if case let .noteOn(note) = $0 { note } else { nil } }) {
            XCTAssertEqual(output.kinds.last { $0 == .noteOn(note) || $0 == .noteOff(note) }, .noteOff(note))
        }
        XCTAssertTrue(output.isClosed)
        XCTAssertTrue(self.defaults.bool(forKey: LightsController.settingsKey))
    }
}
