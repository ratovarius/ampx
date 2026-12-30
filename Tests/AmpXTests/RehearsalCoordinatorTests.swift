@testable import AmpX
import Combine
import XCTest

@MainActor
final class MockRehearsalDeck: RehearsalDeckControlling {
    var currentTrack: Track?
    var duration: TimeInterval = 375
    var isPlaying = true
    var fileTime: Double = 0
    var rate: Double = 1
    private(set) var seeks: [Double] = []
    private(set) var stopCount = 0

    func liveEffectiveState() -> (fileTime: Double, rate: Double)? {
        self.currentTrack == nil ? nil : (self.fileTime, self.rate)
    }

    func seek(to time: TimeInterval) {
        self.seeks.append(time)
        self.fileTime = time
    }

    func setLiveRate(_ rate: Double) {
        self.rate = rate
    }

    func stop() {
        self.stopCount += 1
        self.isPlaying = false
    }
}

/// Rehearse Transitions spec § Design and plan Review Focus 5.
@MainActor
final class RehearsalCoordinatorTests: XCTestCase {
    private var deck: MockRehearsalDeck!
    private var library: MockAutomixLibrary!
    private var playlist: PlaylistManager!
    private var player: MockAudioPlayer!
    private var settings: AutomixSettingsStore!
    private var switches: PassthroughSubject<Track, Never>!
    private var rehearsal: RehearsalCoordinator!
    private var a: Track!
    private var b: Track!
    private var c: Track!

    override func setUp() async throws {
        self.deck = MockRehearsalDeck()
        self.library = MockAutomixLibrary()
        self.player = MockAudioPlayer()
        self.playlist = PlaylistManager(
            audioPlayer: self.player, restoreBookmarks: false, restorePlaylist: false, alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.settings = AutomixSettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        var settings = AutomixSettings()
        settings.continueWithMixesWell = false
        self.settings.settings = settings
        self.switches = PassthroughSubject()
        (self.a, self.b, self.c) = (self.track("A"), self.track("B"), self.track("C"))
        let library = self.library!
        self.rehearsal = RehearsalCoordinator(
            settings: self.settings, playlist: self.playlist, deck: self.deck,
            blendSwitched: self.switches.eraseToAnyPublisher(), library: { library }, clock: .manual
        )
    }

    private func track(_ title: String, inLibrary: Bool = true) -> Track {
        let url = URL(fileURLWithPath: "/Music/DJ/\(title).mp3")
        if inLibrary {
            let grid = MixGrid(segments: [RekordboxBeat(start: 0, bpm: 128, meter: "4/4", beat: 1)], duration: 375)
            self.library.tracks[url] = (nil, AutomixTrack(duration: 375, trackClass: .steady, grid: grid, phrases: nil))
        }
        return Track(title: title, artist: "Artist", duration: 375, url: url)
    }

    private func load(_ tracks: [Track], current: Int = 0) {
        self.playlist.addTracks(tracks)
        self.playlist.currentIndex = current
        self.deck.currentTrack = tracks[current]
    }

    private func plan(_ outgoing: Track, _ incoming: Track) async throws -> MixPlan {
        let out = try await self.library.track(url: XCTUnwrap(outgoing.url), duration: 375).track
        let into = try await self.library.track(url: XCTUnwrap(incoming.url), duration: 375).track
        return try XCTUnwrap(MixPoints.plan(
            outgoing: out,
            incoming: into,
            outgoingRate: 1,
            outgoingPosition: 0,
            settings: self.settings.settings
        ))
    }

    /// The blend finishes: Automix switches the live deck to `track`, which plays from `fileTime`.
    private func blend(to track: Track, at fileTime: Double) async throws {
        self.switches.send(track)
        try self.playlist.advanceToIncoming(index: XCTUnwrap(self.playlist.tracks.firstIndex(of: track)))
        self.deck.currentTrack = track
        self.deck.fileTime = fileTime
        await self.rehearsal.tick()
    }

    func testStartTurnsAutomixOnAndSeeksToTheLeadIn() async throws {
        self.load([self.a, self.b, self.c])
        self.rehearsal.start()
        await self.rehearsal.tick()
        XCTAssertTrue(self.settings.settings.enabled)
        XCTAssertTrue(self.rehearsal.isOn)
        let plan = try await self.plan(self.a, self.b)
        XCTAssertEqual(plan.outgoingStart, 330, accuracy: 0.01)
        XCTAssertEqual(self.deck.seeks, [plan.outgoingStart - 30])
        XCTAssertNotNil(self.rehearsal.caption)
        XCTAssertTrue(try XCTUnwrap(self.rehearsal.caption).hasPrefix("1/2  A → B  out bar 177"))
    }

    func testAfterTheBlendSeeksToTheNextLeadInAtTheResumePoint() async throws {
        self.load([self.a, self.b, self.c])
        self.rehearsal.start()
        await self.rehearsal.tick()
        let ab = try await self.plan(self.a, self.b)
        try await self.blend(to: self.b, at: ab.incomingStart + ab.length / 2)
        XCTAssertEqual(self.deck.seeks.count, 1)
        let resume = RehearsalPlan.resumeJump(ab, incomingRate: 1)
        self.deck.fileTime = resume - 0.1
        await self.rehearsal.tick()
        XCTAssertEqual(self.deck.seeks.count, 1)
        self.deck.fileTime = resume
        await self.rehearsal.tick()
        let bc = try await self.plan(self.b, self.c)
        XCTAssertEqual(self.deck.seeks.last ?? -1, bc.outgoingStart - 30, accuracy: 1e-9)
        XCTAssertTrue(try XCTUnwrap(self.rehearsal.caption).hasPrefix("2/2  B → C"))
    }

    /// Automix takes a minute to bring B back to its own tempo; the jump skips that minute.
    func testTheNextPairStartsAtTheTracksOwnTempo() async throws {
        self.load([self.a, self.b, self.c])
        self.rehearsal.start()
        await self.rehearsal.tick()
        let ab = try await self.plan(self.a, self.b)
        try await self.blend(to: self.b, at: ab.incomingStart + ab.length)
        self.deck.rate = 1.05
        self.deck.fileTime = 300
        await self.rehearsal.tick()
        let bc = try await self.plan(self.b, self.c)
        XCTAssertEqual(self.deck.rate, 1)
        XCTAssertEqual(self.deck.seeks.last ?? -1, bc.outgoingStart - 30, accuracy: 1e-9)
        XCTAssertTrue(try XCTUnwrap(self.rehearsal.caption).hasSuffix("Bass Swap 16 bars"))
    }

    /// Review Focus 5: the last track plays 15 s after the blend, then stops.
    func testLastTrackStopsAtTheResumePoint() async throws {
        self.load([self.a, self.b])
        self.rehearsal.start()
        await self.rehearsal.tick()
        let ab = try await self.plan(self.a, self.b)
        try await self.blend(to: self.b, at: ab.incomingStart + ab.length)
        self.deck.fileTime = RehearsalPlan.resumeJump(ab, incomingRate: 1)
        await self.rehearsal.tick()
        XCTAssertEqual(self.deck.stopCount, 1)
        XCTAssertFalse(self.rehearsal.isOn)
        XCTAssertNil(self.rehearsal.caption)
    }

    /// Review Focus 5: a plain crossfade is rehearsed from 30 s before it.
    func testCrossfadePairLeadIn() async throws {
        let plain = self.track("Plain", inLibrary: false)
        self.load([self.a, plain])
        self.rehearsal.start()
        await self.rehearsal.tick()
        let plan = try await self.plan(self.a, plain)
        XCTAssertEqual(plan.kind, .crossfade)
        XCTAssertEqual(self.deck.seeks, [plan.outgoingStart - 30])
        XCTAssertTrue(try XCTUnwrap(self.rehearsal.caption).hasSuffix("Crossfade 6 s"))
    }

    func testATrackStartedByHandSeeksToItsOwnLeadIn() async throws {
        self.load([self.a, self.b, self.c])
        self.rehearsal.start()
        await self.rehearsal.tick()
        self.playlist.currentIndex = 1
        self.deck.currentTrack = self.b
        self.deck.fileTime = 0
        await self.rehearsal.tick()
        let bc = try await self.plan(self.b, self.c)
        XCTAssertEqual(self.deck.seeks.last ?? -1, bc.outgoingStart - 30, accuracy: 1e-9)
    }

    func testMarkedOnlySkipsUnmarkedPairs() async throws {
        self.load([self.a, self.b, self.c])
        self.playlist.setPairMark(.good, forIncoming: self.b)
        self.playlist.setPairMark(.practise, forIncoming: self.c)
        self.playlist.rehearseMarkedOnly = true
        self.rehearsal.start()
        await self.rehearsal.tick()
        XCTAssertEqual(self.deck.seeks, [])
        XCTAssertEqual(self.player.loadTrackCalls.last?.id, self.b.id)
        self.deck.currentTrack = self.b
        await self.rehearsal.tick()
        let bc = try await self.plan(self.b, self.c)
        XCTAssertEqual(self.deck.seeks, [bc.outgoingStart - 30])
    }

    /// From the last track there is no pair left, so the rehearsal starts over instead of ending at once.
    func testStartingOnTheLastTrackBeginsWithTheFirstPair() async throws {
        self.load([self.a, self.b, self.c], current: 2)
        self.rehearsal.start()
        await self.rehearsal.tick()
        XCTAssertTrue(self.rehearsal.isOn, "the last track still plays while the first one loads")
        XCTAssertEqual(self.player.loadTrackCalls.last?.id, self.a.id)
        self.deck.currentTrack = self.a
        await self.rehearsal.tick()
        XCTAssertTrue(try XCTUnwrap(self.rehearsal.caption).hasPrefix("1/2  A → B"))
    }

    func testMarkedOnlyStartsOverWhenTheMarkedPairsAreBehind() async throws {
        self.load([self.a, self.b, self.c], current: 1)
        self.playlist.setPairMark(.practise, forIncoming: self.b)
        self.playlist.rehearseMarkedOnly = true
        self.rehearsal.start()
        await self.rehearsal.tick()
        XCTAssertTrue(self.rehearsal.isOn)
        XCTAssertEqual(self.player.loadTrackCalls.last?.id, self.a.id)
        self.deck.currentTrack = self.a
        await self.rehearsal.tick()
        XCTAssertTrue(try XCTUnwrap(self.rehearsal.caption).hasPrefix("1/2  A → B"))
    }

    func testMarkedOnlyWithNothingMarkedStops() async {
        self.load([self.a, self.b])
        self.playlist.rehearseMarkedOnly = true
        self.rehearsal.start()
        await self.rehearsal.tick()
        XCTAssertFalse(self.rehearsal.isOn)
        XCTAssertEqual(self.deck.seeks, [])
    }

    func testMarkAppliesToTheCurrentPairsIncomingTrack() async throws {
        self.load([self.a, self.b, self.c])
        self.rehearsal.start()
        await self.rehearsal.tick()
        self.rehearsal.mark(.practise)
        XCTAssertEqual(self.playlist.pairMark(forIncoming: self.b), .practise)
        let ab = try await self.plan(self.a, self.b)
        try await self.blend(to: self.b, at: ab.incomingStart + ab.length)
        self.rehearsal.mark(.good)
        XCTAssertEqual(self.playlist.pairMark(forIncoming: self.b), .good)
    }

    func testStopClearsTheCaptionAndLeavesAutomixOn() async {
        self.load([self.a, self.b])
        self.rehearsal.start()
        await self.rehearsal.tick()
        self.rehearsal.stop()
        XCTAssertNil(self.rehearsal.caption)
        XCTAssertFalse(self.rehearsal.isOn)
        XCTAssertTrue(self.settings.settings.enabled)
        XCTAssertEqual(self.deck.stopCount, 0)
    }
}
