@testable import AmpX
import XCTest

/// DJ mode spec Revision 2 § What plays next, § Clock, completion and transport.
@MainActor
final class AutomixCoordinatorTests: XCTestCase {
    private var deck: MockAutomixDeck!
    private var library: MockAutomixLibrary!
    private var playlist: PlaylistManager!
    private var player: MockAudioPlayer!
    private var settings: AutomixSettingsStore!
    private var coordinator: AutomixCoordinator!

    /// A, B, C: 128 BPM from 0 s, 375 s long (content ends at bar 200; the default blend mixes out at bar 176 = 330 s).
    private var a: Track!
    private var b: Track!
    private var c: Track!

    override func setUp() async throws {
        try await super.setUp()
        self.deck = MockAutomixDeck()
        self.library = MockAutomixLibrary()
        self.player = MockAudioPlayer()
        self.playlist = PlaylistManager(
            audioPlayer: self.player,
            restoreBookmarks: false,
            restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.settings = AutomixSettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        var settings = AutomixSettings()
        settings.enabled = true
        settings.continueWithMixesWell = false
        self.settings.settings = settings
        (self.a, self.b, self.c) = (self.track("A"), self.track("B"), self.track("C"))
        let library = self.library!
        self.coordinator = AutomixCoordinator(
            settings: self.settings, playlist: self.playlist, deck: self.deck, library: { library }, clock: .manual
        )
    }

    private func row(_ title: String, bpm: Double = 128, camelot: String = "8A") -> LibraryRow {
        var row = LibraryRow(
            id: UUID(), rootID: UUID(), url: URL(fileURLWithPath: "/Music/DJ/\(title).mp3"),
            title: title, artist: "Artist", album: "", albumArtist: "",
            genre: "Techno", trackNumber: nil, duration: 375, fileSize: 1,
            bpm: bpm, musicalKey: nil, camelotKey: camelot, bitrate: 0, bitrateIsDerived: false,
            codec: "mp3", isAvailable: true, searchKey: title.lowercased()
        )
        row.tempoSpread = 0
        return row
    }

    @discardableResult
    private func track(_ title: String, bpm: Double = 128, inLibrary: Bool = true) -> Track {
        let row = self.row(title, bpm: bpm)
        if inLibrary {
            let grid = MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: 375)
            self.library.tracks[row.url] = (row, AutomixTrack(duration: 375, trackClass: .steady, grid: grid, phrases: nil))
        }
        return Track(title: title, artist: "Artist", duration: 375, url: row.url)
    }

    private func start(_ tracks: [Track], at time: Double, current: Int = 0) async {
        self.playlist.addTracks(tracks)
        self.playlist.currentIndex = current
        self.deck.currentTrack = tracks[current]
        await self.at(time)
    }

    private func at(_ time: Double) async {
        self.deck.fileTime = time
        await self.coordinator.tick()
    }

    func testPreparesTenSecondsBeforeMixOutAndArmsAtOne() async {
        await self.start([self.a, self.b], at: 310)
        XCTAssertTrue(self.deck.prepared.isEmpty)
        await self.at(321)
        XCTAssertEqual(self.deck.prepared.map(\.track.id), [self.b.id])
        XCTAssertEqual(self.deck.prepared.first?.plan.outgoingStart ?? 0, 330, accuracy: 1e-9)
        XCTAssertTrue(self.deck.armed.isEmpty)
        await self.at(329.2)
        XCTAssertEqual(self.deck.armed, [self.deck.prepared[0].token])
        await self.at(329.5)
        XCTAssertEqual(self.deck.armed.count, 1)
    }

    func testPlaylistChangeBeforeFreezeReprepares() async {
        await self.start([self.a, self.b, self.c], at: 321)
        self.playlist.moveTrack(from: 2, to: 1)
        await self.at(322)
        XCTAssertEqual(self.deck.cancelCount, 1)
        XCTAssertEqual(self.deck.prepared.map(\.track.id), [self.b.id, self.c.id])
    }

    func testPlaylistChangeAfterFreezeKeepsPlan() async {
        await self.start([self.a, self.b, self.c], at: 321)
        self.playlist.moveTrack(from: 2, to: 1)
        await self.at(326)
        XCTAssertEqual(self.deck.cancelCount, 0)
        await self.at(329.2)
        XCTAssertEqual(self.deck.armed, [self.deck.prepared[0].token])
        XCTAssertEqual(self.deck.prepared.count, 1)
    }

    func testRemovedNextTrackCancelsPreparedTransition() async {
        await self.start([self.a, self.b], at: 321)
        self.playlist.removeTrack(at: 1)
        await self.at(326)
        XCTAssertEqual(self.deck.cancelCount, 1)
        await self.at(329.2)
        XCTAssertTrue(self.deck.armed.isEmpty)
    }

    func testContinuationAppendsAutoPickWhenLastTrackStarts() async {
        self.settings.settings.continueWithMixesWell = true
        let pick = self.row("Pick", bpm: 127)
        self.library.poolRows = [pick, self.row("Far", bpm: 150)]
        await self.start([self.a], at: 1)
        XCTAssertEqual(self.playlist.tracks.map(\.url), [self.a.url, pick.url])
        XCTAssertEqual(self.playlist.autoTrackIDs.count, 1)
        XCTAssertEqual(self.library.poolRequests, 1)
    }

    func testContinuationPicksBySound() async throws {
        self.settings.settings.continueWithMixesWell = true
        let near = self.row("Near"), alike = self.row("Alike", bpm: 131)
        self.library.poolRows = [near, alike]
        let live = try XCTUnwrap(try self.library.tracks[XCTUnwrap(self.a.url)]?.row)
        self.library.mixFeatures = MixFeatureSet(tracks: [live.id: [1, 0], near.id: [-1, 0], alike.id: [1, 0]].mapValues {
            MixFeatures(sound: $0, grid: nil, phrases: nil, vocals: nil)
        })
        await self.start([self.a], at: 1)
        XCTAssertEqual(self.playlist.tracks.last?.url, alike.url)
    }

    func testAutoAddSkipsAClashingTrack() async throws {
        self.settings.settings.continueWithMixesWell = true
        let near = self.row("Near"), alike = self.row("Alike", bpm: 131)
        self.library.poolRows = [near, alike]
        let live = try XCTUnwrap(try self.library.tracks[XCTUnwrap(self.a.url)]?.row)
        func features(_ sound: [Float], bpm: Double = 128, sings: Bool) -> MixFeatures {
            MixFeatures(
                sound: sound, grid: MixGrid(segments: [RekordboxBeat(start: 0, bpm: bpm, meter: "4/4", beat: 1)], duration: 375),
                phrases: nil, vocals: sings ? [VocalStretch(start: 0, end: 375)] : []
            )
        }
        for (nearSings, pick) in [(false, near), (true, alike)] {
            self.library.mixFeatures = MixFeatureSet(tracks: [
                live.id: features([1, 0], sings: true), alike.id: features([1, 0], bpm: 131, sings: true),
                near.id: features([-1, 0], sings: nearSings),
            ])
            self.playlist.clearPlaylist()
            await self.start([Track(title: "A", artist: "Artist", duration: 375, url: self.a.url)], at: 1)
            XCTAssertEqual(self.playlist.tracks.last?.url, pick.url)
        }
    }

    func testContinuationOffOrRepeatOnNeverPicks() async {
        self.library.poolRows = [self.row("Pick")]
        await self.start([self.a], at: 1)
        XCTAssertEqual(self.playlist.tracks.count, 1)
        self.settings.settings.continueWithMixesWell = true
        self.playlist.repeatEnabled = true
        await self.at(2)
        XCTAssertEqual(self.playlist.tracks.count, 1)
    }

    func testContinuationExcludesPlayedAndRemovedAuto() async throws {
        self.settings.settings.continueWithMixesWell = true
        let first = self.row("First", bpm: 128)
        let second = self.row("Second", bpm: 127)
        let third = self.row("Third", bpm: 126)
        self.library.poolRows = try [XCTUnwrap(try self.library.tracks[XCTUnwrap(self.a.url)]?.row), first, second, third]
        await self.start([self.a], at: 1)
        XCTAssertEqual(self.playlist.tracks.last?.url, first.url, "the playing track itself is never picked")
        self.playlist.removeTrack(at: 1)
        await self.at(2)
        XCTAssertEqual(self.playlist.tracks.last?.url, second.url, "a removed AUTO pick does not come back")
    }

    /// The last track eases back to its own tempo long before its mix-out, so the pick has to fit that tempo.
    func testContinuationUsesOwnTempo() async {
        self.settings.settings.continueWithMixesWell = true
        let slow = self.row("Slow", bpm: 125)
        let fast = self.row("Fast", bpm: 133)
        self.library.poolRows = [slow, fast]
        let live = self.track("Live", bpm: 125)
        self.deck.rate = 1.06
        await self.start([live], at: 1)
        XCTAssertEqual(self.coordinator.effectiveTempo ?? 0, 132.5, accuracy: 1e-9)
        XCTAssertEqual(self.playlist.tracks.last?.url, slow.url)
    }

    func testEmptyPoolStopsAfterCurrentTrack() async {
        self.settings.settings.continueWithMixesWell = true
        await self.start([self.a], at: 321)
        XCTAssertEqual(self.playlist.tracks.count, 1)
        XCTAssertTrue(self.deck.prepared.isEmpty)
    }

    func testNonLibraryNextTrackGetsCrossfadePlan() async {
        let outsider = Track(title: "Outsider", artist: "X", duration: 200, url: URL(fileURLWithPath: "/Downloads/outsider.mp3"))
        await self.start([self.a, outsider], at: 362)
        XCTAssertEqual(self.deck.prepared.first?.plan.kind, .crossfade)
        XCTAssertEqual(self.deck.prepared.first?.plan.outgoingStart ?? 0, 369, accuracy: 1e-9)
    }

    // MARK: - Easing (Automix sound spec § Tempo)

    /// The live track at a matched tempo, 128 × 1.032 BPM, 20 s in; a bar is 1.875 s and one step is 0.001.
    private func startEasing(next: Track? = nil) async {
        self.deck.rate = 1.032
        await self.start([self.a, next ?? self.b, self.c], at: 20)
        await self.at(22)
    }

    private func assertRates(_ expected: [Double], line: UInt = #line) {
        XCTAssertEqual(self.deck.rates.count, expected.count, line: line)
        for (rate, expected) in zip(self.deck.rates, expected) {
            XCTAssertEqual(rate, expected, accuracy: 1e-9, line: line)
        }
    }

    func testEasesOneStepPerBar() async {
        self.deck.rate = 1.032
        await self.start([self.a, self.b], at: 20)
        await self.at(20.5)
        self.assertRates([])
        await self.at(22)
        self.assertRates([1.031])
    }

    func testEasingStopsWhilePrepared() async {
        await self.startEasing()
        await self.at(321)
        await self.at(324)
        self.assertRates([1.031])
    }

    func testSeekWhileEasingMovesOneStep() async {
        await self.startEasing()
        await self.at(200)
        await self.at(50)
        self.assertRates([1.031, 1.030, 1.029])
    }

    func testEasingIgnoresNextTracksTempo() async {
        await self.startEasing(next: self.track("Faster", bpm: 132))
        self.assertRates([1.031])
    }

    func testPlayAgainWhileEasingStaysAtOriginal() async {
        await self.startEasing()
        self.deck.rate = 1
        await self.at(24)
        self.assertRates([1.031])
    }

    func testEasingFinishesWithAutomixOff() async {
        await self.startEasing()
        self.settings.settings.enabled = false
        await self.at(24)
        self.assertRates([1.031, 1.030])
        await self.at(321)
        XCTAssertTrue(self.deck.prepared.isEmpty)
    }

    /// Turning Automix off mid-blend lets the blend finish; the incoming track still returns to its own tempo.
    func testEasesAfterBlendThatOutlivesAutomix() async {
        await self.start([self.a, self.b], at: 329.2)
        self.deck.isBlending = true
        self.settings.settings.enabled = false
        self.deck.currentTrack = self.b
        self.deck.rate = 1.032
        self.deck.onAutomixTrackChanged?(self.b)
        self.deck.isBlending = false
        await self.at(20)
        await self.at(22)
        self.assertRates([1.031])
    }

    func testBlendBeforeEasingEndsMatchesPlayingTempo() async throws {
        self.deck.rate = 1.032
        await self.start([self.a, self.b], at: 321)
        guard case let .beatmatched(rate, _) = try XCTUnwrap(self.deck.prepared.first).plan.kind else {
            return XCTFail("not beat-matched")
        }
        XCTAssertEqual(rate, 1.032, accuracy: 1e-9)
    }

    /// A track change the coordinator hears of only from its tick must not leave it armed for the old track.
    func testTrackChangeWhileArmedStartsAfresh() async {
        await self.start([self.a, self.b, self.c], at: 329.2)
        XCTAssertEqual(self.deck.armed.count, 1)
        self.deck.currentTrack = self.b
        self.playlist.currentIndex = 1
        await self.at(1)
        await self.at(321)
        XCTAssertEqual(self.deck.prepared.map(\.track.id), [self.b.id, self.c.id])
    }

    func testTrackChangeAdvancesPlaylistWithoutLoad() async {
        await self.start([self.a, self.b], at: 321)
        self.deck.onAutomixTrackChanged?(self.b)
        XCTAssertEqual(self.playlist.currentIndex, 1)
        XCTAssertTrue(self.player.loadTrackCalls.isEmpty)
    }

    func testTurningOffCancelsArmedButNotBlending() async {
        await self.start([self.a, self.b], at: 329.2)
        XCTAssertEqual(self.deck.armed.count, 1)
        self.settings.settings.enabled = false
        XCTAssertEqual(self.deck.cancelCount, 1)

        self.settings.settings.enabled = true
        self.deck.currentTrack = self.b
        self.playlist.addTracks([self.c])
        self.playlist.currentIndex = 1
        await self.at(329.2)
        self.deck.isBlending = true
        self.settings.settings.enabled = false
        XCTAssertEqual(self.deck.cancelCount, 1, "a running blend finishes")
    }

    func testNextDuringBlendCompletesInsteadOfSkipping() async {
        await self.start([self.a, self.b], at: 331)
        self.deck.isBlending = true
        self.playlist.next()
        XCTAssertEqual(self.deck.completeNowCount, 1)
        XCTAssertTrue(self.player.loadTrackCalls.isEmpty)
    }

    func testSeekCancellationReplansFromNewPosition() async {
        await self.start([self.a, self.b], at: 321)
        XCTAssertEqual(self.deck.prepared.count, 1)
        self.deck.onTransitionCancelled?()
        await self.at(200)
        XCTAssertEqual(self.deck.prepared.count, 1)
        await self.at(321)
        XCTAssertEqual(self.deck.prepared.count, 2)
    }

    /// PR 17 review: a replanned mix-out cannot undo a preparation already inside the freeze, and the arm still
    /// follows the prepared plan.
    func testReplanAfterFreezeKeepsAndArmsPreparedPlan() async {
        await self.start([self.a, self.b], at: 321)
        await self.at(326)
        // 8-bar blend: the replacement mixes out at bar 192 (360 s) instead of 176 (330 s).
        self.settings.settings.blendBars = 8
        await self.at(326.5)
        XCTAssertEqual(self.deck.cancelCount, 0)
        await self.at(329.2)
        XCTAssertEqual(self.deck.armed, [self.deck.prepared[0].token])
        XCTAssertEqual(self.deck.prepared.count, 1)
    }

    /// PR 17 review: the deck's decoded length stands in only for the live track's missing tag duration.
    func testIncomingWithoutDurationDoesNotInheritDeckDuration() async {
        self.deck.duration = 412
        let live = Track(title: "A", artist: "Artist", duration: 0, url: self.a.url)
        let incoming = Track(title: "B", artist: "Artist", duration: 0, url: self.b.url)
        await self.start([live, incoming], at: 1)
        XCTAssertEqual(self.library.trackRequests.first { $0.0 == self.a.url }?.1, 412)
        XCTAssertEqual(self.library.trackRequests.first { $0.0 == self.b.url }?.1, 0)
    }

    /// PR 17 review: turning the continuation off while the pool loads drops the pick; turning it on again retries.
    func testContinuationTurnedOffWhilePoolLoadsDoesNotAppend() async throws {
        self.settings.settings.continueWithMixesWell = true
        self.library.poolRows = [self.row("Pick", bpm: 127)]
        let settings = try XCTUnwrap(self.settings)
        self.library.whilePoolLoads = { settings.settings.continueWithMixesWell = false }
        await self.start([self.a], at: 1)
        XCTAssertEqual(self.playlist.tracks.count, 1)
        self.library.whilePoolLoads = nil
        self.settings.settings.continueWithMixesWell = true
        await self.at(2)
        XCTAssertEqual(self.playlist.tracks.count, 2)
    }

    /// PR 17 review: a manual track change while the pool loads drops the pick made for the previous track.
    func testTrackChangeWhilePoolLoadsDoesNotAppend() async throws {
        self.settings.settings.continueWithMixesWell = true
        self.library.poolRows = [self.row("Pick", bpm: 127)]
        let (deck, c) = try (XCTUnwrap(self.deck), XCTUnwrap(self.c))
        self.library.whilePoolLoads = { deck.currentTrack = c }
        await self.start([self.a], at: 1)
        XCTAssertEqual(self.playlist.tracks.map(\.url), [self.a.url])
    }

    /// PR 17 review: an AUTO pick's library root is bookmarked before it joins the Playlist.
    func testContinuationRegistersPickRoot() async {
        self.settings.settings.continueWithMixesWell = true
        let pick = self.row("Pick", bpm: 127)
        self.library.poolRows = [pick]
        await self.start([self.a], at: 1)
        XCTAssertEqual(self.library.registeredRoots, [pick.rootID])
    }

    /// Review finding 2: with an asynchronous prepare inside the arm window, arming must not wait for the next tick.
    func testAsyncPrepareInsideArmWindowArmsAtOnce() async {
        self.deck.completesAsynchronously = true
        await self.start([self.a, self.b], at: 329.5)
        XCTAssertEqual(self.deck.prepared.count, 1)
        for _ in 0 ..< 20 where self.deck.armed.isEmpty {
            await Task.yield()
        }
        XCTAssertEqual(self.deck.armed, [self.deck.prepared[0].token])
    }

    // MARK: - Mix now (Automix window spec § MIX NOW)

    private var preparedStarts: [Double] {
        self.deck.prepared.map(\.plan.outgoingStart)
    }

    private func startAndMixNow(_ tracks: [Track]) async {
        await self.start(tracks, at: 100)
        await self.coordinator.mixNow()
        XCTAssertEqual(self.preparedStarts, [103.125])
    }

    func testMixNowPreparesAtOnceAndArms() async {
        await self.startAndMixNow([self.a, self.b])
        await self.at(101)
        XCTAssertTrue(self.deck.armed.isEmpty)
        await self.at(102.2)
        await self.at(102.5)
        XCTAssertEqual(self.deck.armed, [self.deck.prepared[0].token])
        XCTAssertEqual(self.deck.prepared.count, 1)
    }

    func testMixNowReplacesPreparedPlan() async {
        await self.start([self.a, self.b], at: 321)
        await self.coordinator.mixNow()
        XCTAssertEqual(self.deck.cancelCount, 1)
        XCTAssertEqual(self.preparedStarts, [330, 324.375])
    }

    func testMixNowForgottenAfterPauseOrStop() async {
        await self.startAndMixNow([self.a, self.b])
        self.deck.isPlaying = false
        await self.at(101)
        XCTAssertEqual(self.deck.cancelCount, 1)
        self.deck.isPlaying = true
        await self.at(101)
        XCTAssertEqual(self.deck.prepared.count, 1)
        await self.at(321)
        XCTAssertEqual(self.preparedStarts, [103.125, 330])
    }

    func testMixNowForgottenAfterSeek() async {
        await self.startAndMixNow([self.a, self.b])
        self.deck.onTransitionCancelled?()
        await self.at(50)
        XCTAssertEqual(self.deck.prepared.count, 1)
        await self.at(321)
        XCTAssertEqual(self.preparedStarts, [103.125, 330])
    }

    func testMixNowForgottenAfterTrackChange() async {
        await self.startAndMixNow([self.a, self.b, self.c])
        self.deck.currentTrack = self.b
        self.playlist.currentIndex = 1
        await self.at(100)
        await self.at(321)
        XCTAssertEqual(self.preparedStarts, [103.125, 330])
        XCTAssertEqual(self.deck.prepared.last?.track.id, self.c.id)
    }

    func testMixNowReplansWhenNextIsRemoved() async {
        await self.startAndMixNow([self.a, self.b, self.c])
        self.playlist.removeTrack(at: 1)
        await self.at(101)
        XCTAssertEqual(self.deck.cancelCount, 1)
        await self.at(321)
        XCTAssertEqual(self.deck.prepared.last?.track.id, self.c.id)
        XCTAssertEqual(self.preparedStarts, [103.125, 330])
    }

    /// B finishes loading after the planned start: it arms at once with the same plan, and the deck joins it late.
    func testMixNowWithSlowLoadArmsLate() async {
        await self.start([self.a, self.b], at: 100)
        self.deck.holdsPreparation = true
        await self.coordinator.mixNow()
        await self.at(103.6)
        XCTAssertTrue(self.deck.armed.isEmpty)
        self.deck.finishPreparation()
        await self.at(103.7)
        XCTAssertEqual(self.deck.armed, [self.deck.prepared[0].token])
        XCTAssertEqual(self.deck.prepared.count, 1)
    }

    func testMixNowGivesUpWhenNextCannotLoad() async {
        await self.start([self.a, self.b], at: 100)
        self.deck.prepareSucceeds = false
        await self.coordinator.mixNow()
        await self.at(104)
        self.deck.prepareSucceeds = true
        await self.at(321)
        XCTAssertEqual(self.preparedStarts.last, 330)
    }

    func testCanMixNow() async {
        await self.start([self.a], at: 100)
        XCTAssertFalse(self.coordinator.canMixNow, "no next track")
        self.playlist.addTracks([self.b])
        await self.at(100)
        XCTAssertTrue(self.coordinator.canMixNow)
        self.deck.isPlaying = false
        XCTAssertFalse(self.coordinator.canMixNow, "paused")
        self.deck.isPlaying = true
        self.settings.settings.enabled = false
        XCTAssertFalse(self.coordinator.canMixNow, "off")
        self.settings.settings.enabled = true
        await self.at(324)
        XCTAssertTrue(self.coordinator.canMixNow)
        await self.at(326)
        XCTAssertFalse(self.coordinator.canMixNow, "4 s before the mix")
        await self.at(329.2)
        XCTAssertFalse(self.coordinator.canMixNow, "armed")
        self.deck.isBlending = true
        XCTAssertFalse(self.coordinator.canMixNow, "blending")
    }

    func testCannotMixNowTwice() async {
        await self.startAndMixNow([self.a, self.b])
        XCTAssertFalse(self.coordinator.canMixNow)
        await self.coordinator.mixNow()
        XCTAssertEqual(self.deck.prepared.count, 1)
    }

    // MARK: - Status (Automix window spec § How it fits the code)

    func testStatusCarriesVocals() async throws {
        let url = try XCTUnwrap(self.a.url)
        let known = try XCTUnwrap(self.library.tracks[url])
        let vocals = [VocalStretch(start: 30, end: 60)]
        self.library.tracks[url] = (known.row, AutomixTrack(
            duration: 375, trackClass: .steady, grid: known.track.grid, phrases: nil, vocals: vocals
        ))
        await self.start([self.a, self.b], at: 100)
        XCTAssertEqual(self.status.now?.marks.vocals, vocals)
        XCTAssertEqual(self.status.next?.marks, TrackMarks.empty)
    }

    private var status: AutomixStatus {
        self.coordinator.status
    }

    func testStatusPlanned() async {
        await self.start([self.a, self.b], at: 100)
        XCTAssertEqual(self.status.phase, .planned)
        XCTAssertEqual(self.status.now?.title, "Artist - A")
        XCTAssertEqual(self.status.next?.title, "Artist - B")
        XCTAssertEqual(self.status.next?.camelot, "8A")
        XCTAssertEqual(self.status.plan?.outgoingStart ?? 0, 330, accuracy: 1e-9)
        XCTAssertNil(self.status.easing)
        XCTAssertTrue(self.status.canMixNow)
    }

    func testStatusKeepsOutgoingOnTopUntilBlendEnds() async {
        await self.start([self.a, self.b, self.c], at: 329.2)
        XCTAssertEqual(self.status.phase, .planned)
        XCTAssertFalse(self.status.canMixNow)
        self.deck.isBlending = true
        await self.at(331)
        XCTAssertEqual(self.status.phase, .mixing)
        self.deck.currentTrack = self.b
        self.deck.onAutomixTrackChanged?(self.b)
        XCTAssertEqual(self.status.phase, .mixing)
        XCTAssertEqual(self.status.now?.trackID, self.a.id)
        await self.at(16)
        XCTAssertEqual(self.status.now?.trackID, self.a.id)
        XCTAssertEqual(self.status.next?.trackID, self.b.id)
        XCTAssertEqual(self.status.plan?.outgoingStart ?? 0, 330, accuracy: 1e-9)
        self.deck.isBlending = false
        await self.at(31)
        XCTAssertEqual(self.status.phase, .planned)
        XCTAssertEqual(self.status.now?.trackID, self.b.id)
        XCTAssertEqual(self.status.next?.trackID, self.c.id)
    }

    /// Repeat with one track: it mixes into itself, so only the coordinator can tell which copy is live.
    func testStatusSwitchesForATrackMixedIntoItself() async throws {
        self.playlist.repeatEnabled = true
        await self.start([self.a], at: 329.2)
        self.deck.isBlending = true
        await self.at(341.9)
        XCTAssertFalse(self.status.hasSwitched)
        let plan = try XCTUnwrap(self.status.plan)
        let before = MixClock(status: self.status, fileTime: plan.switchTime, rate: 1).mixTime

        self.deck.fileTime = plan.incomingStart + before
        self.deck.onAutomixTrackChanged?(self.a)
        XCTAssertEqual(self.status.phase, .mixing)
        XCTAssertTrue(self.status.hasSwitched)
        XCTAssertEqual(MixClock(status: self.status, fileTime: self.deck.fileTime, rate: 1).mixTime, before, accuracy: 1e-6)

        self.deck.isBlending = false
        await self.at(30)
        XCTAssertFalse(self.status.hasSwitched)
        XCTAssertEqual(self.status.phase, .planned)
    }

    func testStatusFollowsSettingsWhilePaused() async {
        await self.start([self.a, self.b], at: 100)
        self.deck.isPlaying = false
        self.deck.isPaused = true
        await self.at(100)
        self.settings.settings.blendBars = 32
        XCTAssertEqual(self.status.plan?.blendBars, 32)
        XCTAssertEqual(self.status.phase, .planned)
        XCTAssertFalse(self.status.canMixNow)
    }

    func testStatusFollowsPlaylistWhilePaused() async {
        await self.start([self.a, self.b, self.c], at: 100)
        self.deck.isPlaying = false
        self.deck.isPaused = true
        self.playlist.moveTrack(from: 2, to: 1)
        await self.at(100)
        XCTAssertEqual(self.status.next?.trackID, self.c.id)
        XCTAssertTrue(self.deck.prepared.isEmpty)
    }

    func testFrozenMixIgnoresSettings() async {
        await self.start([self.a, self.b], at: 321)
        await self.at(326)
        self.settings.settings.blendBars = 32
        XCTAssertEqual(self.status.plan?.blendBars, 16)
        await self.at(326.2)
        XCTAssertEqual(self.status.plan?.blendBars, 16)
    }

    /// Inside the last 5 s the mix still goes to the track it was prepared with.
    func testFrozenMixShowsThePreparedTrack() async {
        await self.start([self.a, self.b, self.c], at: 321)
        self.playlist.moveTrack(from: 2, to: 1)
        await self.at(326)
        XCTAssertEqual(self.status.next?.trackID, self.b.id)
    }

    func testStatusOffWithWindow() async {
        self.settings.settings.enabled = false
        await self.start([self.a, self.b], at: 100)
        XCTAssertEqual(self.status.phase, .off)
        XCTAssertTrue(self.library.trackRequests.isEmpty)
        self.coordinator.isShown = true
        await self.at(100)
        XCTAssertEqual(self.status.phase, .off)
        XCTAssertEqual(self.status.now?.trackID, self.a.id)
        XCTAssertEqual(self.status.next?.trackID, self.b.id)
        XCTAssertNil(self.status.plan)
        XCTAssertTrue(self.deck.prepared.isEmpty)
        XCTAssertTrue(self.coordinator.playedRowIDs.isEmpty)
    }

    func testLightsLoadTheTrackWithAutomixOffAndNoWindow() async {
        self.settings.settings.enabled = false
        self.coordinator.feedsLights = true
        await self.start([self.a, self.b], at: 100)
        XCTAssertFalse(self.coordinator.isShown)
        XCTAssertEqual(self.status.phase, .off)
        XCTAssertEqual(self.status.now?.trackID, self.a.id)
        XCTAssertNotNil(self.status.now?.grid)
        XCTAssertTrue(self.deck.prepared.isEmpty)
    }

    func testStatusCarriesThePhrases() async throws {
        let url = try XCTUnwrap(self.a.url)
        let (row, track) = try XCTUnwrap(self.library.tracks[url])
        let phrases = RekordboxPhraseAnalysis(mood: 1, endBeat: 800, phrases: [RekordboxPhrase(beat: 1, kind: .intro)])
        self.library.tracks[url] = (
            row, AutomixTrack(duration: 375, trackClass: .steady, grid: track.grid, phrases: phrases)
        )
        await self.start([self.a, self.b], at: 100)
        XCTAssertEqual(self.status.now?.phrases, phrases)
        XCTAssertEqual(self.status.now?.genre, "Techno")
        XCTAssertNil(self.status.next?.phrases)
    }

    func testStatusStopped() async {
        await self.coordinator.tick()
        XCTAssertEqual(self.status, AutomixStatus())
        await self.start([self.a, self.b], at: 100)
        self.deck.isPlaying = false
        self.deck.stateChanges.send()
        XCTAssertEqual(self.status.phase, .stopped)
        XCTAssertNil(self.status.now)
    }

    func testStatusLastTrack() async {
        await self.start([self.a], at: 100)
        XCTAssertEqual(self.status.phase, .lastTrack(autoAdd: false))
        XCTAssertNil(self.status.next)
        XCTAssertNil(self.status.plan)
        self.settings.settings.continueWithMixesWell = true
        await self.at(101)
        XCTAssertEqual(self.status.phase, .lastTrack(autoAdd: true))
    }

    func testStatusEasing() async {
        await self.startEasing()
        XCTAssertEqual(self.status.easing ?? 0, 1.0 / 32, accuracy: 1e-9)
        await self.at(321)
        XCTAssertNil(self.status.easing, "a prepared mix keeps the tempo")
    }

    func testStatusGivesReason() async {
        let outsider = Track(title: "Outsider", artist: "", duration: 200, url: URL(fileURLWithPath: "/Downloads/outsider.mp3"))
        await self.start([self.a, outsider], at: 100)
        XCTAssertEqual(self.status.plan?.reason, .notInLibrary(.next))
        XCTAssertEqual(self.status.next?.title, "Outsider")
    }

    // MARK: - Vocals (better mixes spec § Vocal clashes)

    private func singing(_ track: Track, _ stretch: ClosedRange<Double>) throws {
        let url = try XCTUnwrap(track.url)
        self.library.tracks[url]?.track.vocals = [VocalStretch(start: stretch.lowerBound, end: stretch.upperBound)]
    }

    func testArmsAMovedMix() async throws {
        try self.singing(self.a, 335 ... 350)
        try self.singing(self.b, 0 ... 60)
        await self.start([self.a, self.b], at: 289)
        XCTAssertTrue(self.deck.prepared.isEmpty)
        await self.at(291)
        XCTAssertEqual(self.preparedStarts, [300])
        await self.at(299.2)
        XCTAssertEqual(self.deck.armed, [self.deck.prepared[0].token])
    }

    func testArmsAShortenedMix() async throws {
        try self.singing(self.a, 302 ... 350)
        try self.singing(self.b, 0 ... 60)
        await self.start([self.a, self.b], at: 325)
        for time in [331, 345] as [Double] {
            await self.at(time)
            XCTAssertEqual(self.coordinator.status.plan?.vocals, .shortened(bars: 8))
        }
        XCTAssertTrue(self.deck.prepared.isEmpty)
        await self.at(351)
        XCTAssertEqual(self.preparedStarts, [360])
        await self.at(359.2)
        XCTAssertEqual(self.deck.armed, [self.deck.prepared[0].token])
    }

    func testFollowsNewLibraryData() async throws {
        await self.start([self.a, self.b], at: 100)
        try self.singing(self.a, 335 ... 350)
        try self.singing(self.b, 0 ... 60)
        self.coordinator.libraryDataChanged()
        await self.at(101)
        XCTAssertEqual(self.coordinator.status.plan?.vocals, .moved(bars: 16))
    }

    func testNewLibraryDataLeavesAPreparedMixAlone() async throws {
        await self.start([self.a, self.b], at: 321)
        try self.singing(self.a, 335 ... 350)
        try self.singing(self.b, 0 ... 60)
        self.coordinator.libraryDataChanged()
        await self.at(322)
        await self.at(329.2)
        XCTAssertEqual(self.preparedStarts, [330])
        XCTAssertEqual(self.deck.armed, [self.deck.prepared[0].token])
    }

    func testMixNowShowsTheOverlap() async throws {
        try self.singing(self.a, 100 ... 200)
        try self.singing(self.b, 0 ... 60)
        await self.startAndMixNow([self.a, self.b])
        XCTAssertEqual(self.deck.prepared.first?.plan.vocals, .overlap)
        XCTAssertEqual(self.coordinator.status.plan?.vocals, .overlap)
    }
}
