@testable import AmpX
import os
import QuartzCore
import XCTest

/// From rekordbox's files and sound to one state (follow rekordbox spec § How it works). Time is the test's own, except
/// for the setting.
final class RekordboxFollowerTests: XCTestCase {
    private typealias Status = RekordboxFollowStatus

    private static let songA = SoundTestSong(seed: 21, seconds: 90)
    private static let soundA = songA.play(seconds: 90)
    private static let songB = SoundTestSong(seed: 22, bpm: 143, seconds: 60)

    private let time = OSAllocatedUnfairLock(initialState: 1000.0)
    private var fixture: RekordboxFollowFixture!
    private var input: FakeRekordboxInput!
    private var loop: RekordboxFollowLoop!

    override func setUpWithError() throws {
        let time = self.time
        self.fixture = try RekordboxFollowFixture()
        self.input = FakeRekordboxInput(time: { time.withLock { $0 } })
        self.loop = RekordboxFollowLoop(input: self.input, lookup: self.fixture.lookup)
    }

    override func tearDown() {
        self.fixture.remove()
    }

    /// Every 250 ms, as in the app.
    @discardableResult
    private func run(_ seconds: Double) async -> [Status] {
        var statuses: [Status] = []
        for _ in 0 ..< Int(seconds * 4) {
            let now = self.time.withLock { time in
                time += 0.25
                return time
            }
            await statuses.append(self.loop.step(at: now))
        }
        return statuses
    }

    /// Opens files in rekordbox and waits until AmpX has read those it wants.
    private func open(_ files: [RekordboxOpenFile]) async {
        self.input.set { $0.files = files }
        await self.run(1.25)
        while await self.loop.isLoading {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func openA(sections: [(Int, Int)] = [(1, 5)]) async throws -> RekordboxOpenFile {
        let file = try self.fixture.file("a", Self.soundA)
        try self.fixture.analyse(file, title: "Song A", sections: sections)
        await self.open([file])
        return file
    }

    private func last(_ statuses: [Status], line: UInt = #line) throws -> Status {
        try XCTUnwrap(statuses.last, line: line)
    }

    func testFollowsATrackOutsideTheLibrary() async throws {
        _ = try await self.openA()
        self.input.play(Self.songA.play(from: 30, seconds: 20))
        let status = try await self.last(self.run(6))
        XCTAssertEqual(status.phase, .following)
        XCTAssertNil(status.problem)
        XCTAssertEqual(status.version, "6.8.8")
        XCTAssertEqual(status.now?.title, "Song A")
        XCTAssertEqual(status.loaded, 1)
        XCTAssertEqual(status.time(at: status.host + 1), 37, accuracy: 0.03)

        let moment = try XCTUnwrap(status.moment(at: status.host + 1))
        XCTAssertEqual(moment.transport, .playing)
        XCTAssertFalse(moment.holds)
        XCTAssertEqual(moment.goodUntil, status.host + 3)
        XCTAssertEqual(moment.clock?.fileTime ?? 0, 37, accuracy: 0.03)
        XCTAssertNotNil(moment.clock?.status.live?.grid)
    }

    func testShowsTheOtherTrack() async throws {
        let a = try await self.openA()
        let b = try self.fixture.file("b", Self.songB.play(seconds: 60)), c = try self.fixture.file("c", Self.songB.play(seconds: 20))
        await self.open([a, b])
        await self.open([a, b, c])
        self.input.play(Self.songA.play(from: 30, seconds: 20))
        let status = try await self.last(self.run(6))
        XCTAssertEqual(status.now?.title, "Song A")
        XCTAssertEqual(status.also?.title, "c", "the one loaded last")
        XCTAssertEqual(status.loaded, 3)
    }

    func testAnotherTracksFailedLookupIsNotTheFollowedOnesProblem() async throws {
        let access = OSAllocatedUnfairLock(initialState: true), folder = self.fixture.folder, database = self.fixture.database
        self.loop = RekordboxFollowLoop(input: self.input, lookup: RekordboxTrackLookup(
            folder: { access.withLock { $0 } ? folder : nil }, database: { _ in database }
        ))
        let a = try await self.openA(), b = try self.fixture.file("b", Self.songB.play(seconds: 20))
        self.input.play(Self.songA.play(from: 30, seconds: 20))
        await self.run(4)
        access.withLock { $0 = false }
        await self.open([a, b])
        let status = try await self.last(self.run(1))
        XCTAssertEqual(status.phase, .following)
        XCTAssertNil(status.problem)
    }

    func testMissingAccessIsNamed() async throws {
        let file = try self.fixture.file("a", Self.soundA), folder = self.fixture.folder
        for (lookup, problem) in [
            (RekordboxTrackLookup(folder: { nil }, database: { _ in nil }), Status.Problem.noFolder),
            (RekordboxTrackLookup(folder: { folder }, database: { _ in nil }), .noDatabase),
        ] {
            self.loop = RekordboxFollowLoop(input: self.input, lookup: lookup)
            await self.open([file])
            let status = try await self.last(self.run(0.25))
            XCTAssertEqual(status.problem, problem)
        }
    }

    /// Granting access is enough: no need to load the track again.
    func testAccessGrantedLaterIsUsed() async throws {
        let file = try self.fixture.file("a", Self.soundA), folder = self.fixture.folder, database = self.fixture.database
        try self.fixture.analyse(file, title: "Song A")
        let isGranted = OSAllocatedUnfairLock(initialState: false)
        self.loop = RekordboxFollowLoop(input: self.input, lookup: RekordboxTrackLookup(
            folder: { isGranted.withLock { $0 } ? folder : nil }, database: { _ in database }
        ))
        await self.open([file])
        isGranted.withLock { $0 = true }
        await self.open([file])
        self.input.play(Self.songA.play(from: 30, seconds: 10))
        let status = try await self.last(self.run(5))
        XCTAssertEqual(status.phase, .following)
        XCTAssertNil(status.problem)
    }

    func testSoundWithoutAFileIsNoData() async throws {
        await self.open([])
        self.input.play(Self.soundA)
        let statuses = await self.run(6)
        XCTAssertNil(statuses[12].problem)
        let status = try self.last(statuses)
        XCTAssertEqual(status.phase, .searching)
        XCTAssertEqual(status.problem, .noData)
        // Home: a playing track without a grid.
        let moment = try XCTUnwrap(status.moment(at: status.host))
        XCTAssertEqual(moment.transport, .playing)
        XCTAssertNotNil(moment.clock?.status.live)
        XCTAssertNil(moment.clock?.status.live?.grid)
    }

    func testATrackThatIsNotAnalysedIsNoData() async throws {
        try await self.open([self.fixture.file("New Song", Self.soundA)])
        self.input.play(Self.songA.play(from: 30, seconds: 10))
        let status = try await self.last(self.run(5))
        XCTAssertEqual(status.phase, .following)
        XCTAssertEqual(status.now?.title, "New Song")
        XCTAssertEqual(status.problem, .noData)
    }

    func testNoSoundIsNamedUntilTheFirstSound() async throws {
        _ = try await self.openA()
        let early = try await self.last(self.run(5))
        XCTAssertNil(early.problem)
        XCTAssertEqual(early.phase, .paused)
        XCTAssertNil(early.moment(at: early.host), "nothing to freeze")
        let late = try await self.last(self.run(6))
        XCTAssertEqual(late.problem, .noSound)
        self.input.play(Self.songA.play(from: 30, seconds: 4))
        let heard = await self.run(1)
        XCTAssertNil(heard[1].problem)
        let after = try await self.last(self.run(20))
        XCTAssertNil(after.problem, "a pause after sound isn't missing permission")
    }

    func testATrackOverThirtyMinutesHasNoData() async throws {
        let file = try self.fixture.file("set", [Float](repeating: 0, count: 31 * 60 * 8000), sampleRate: 8000)
        await self.open([file])
        let loaded = await self.loop.loadedPaths
        XCTAssertEqual(loaded, [])
        self.input.play(Self.soundA)
        let status = try await self.last(self.run(6))
        XCTAssertEqual(status.problem, .noData)
        XCTAssertEqual(status.loaded, 1)
    }

    func testKeepsTheLiveTrackAndTheFourNewest() async throws {
        let live = try await self.openA()
        self.input.play(Self.songA.play(from: 10, seconds: 60))
        await self.run(5)
        let short = SoundTestSong(seed: 23, seconds: 10).play(seconds: 10)
        let others = try (0 ..< 20).map { try self.fixture.file("other \($0)", short) }
        await self.open([live] + others)
        let loaded = await self.loop.loadedPaths
        XCTAssertEqual(loaded, [live.path] + others.suffix(3).map(\.path))
        let status = try await self.last(self.run(1))
        XCTAssertEqual(status.phase, .following)
        XCTAssertEqual(status.now?.title, "Song A")
    }

    func testRekordboxQuits() async throws {
        _ = try await self.openA()
        self.input.play(Self.songA.play(from: 30, seconds: 60))
        await self.run(5)
        self.input.set { $0.version = nil }
        let closed = try await self.last(self.run(1.25))
        XCTAssertEqual(closed, Status(phase: .closed))
        XCTAssertNil(closed.moment(at: closed.host))
        XCTAssertEqual(self.input.state.withLock { $0.stops }, 1)

        self.input.set { $0.version = "6.8.8" }
        await self.run(1.25)
        while await self.loop.isLoading {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let again = try await self.last(self.run(5))
        XCTAssertEqual(again.phase, .following)
    }

    /// The controller is unplugged: first errors, then sound again.
    func testTheInputFailsAndComesBack() async throws {
        _ = try await self.openA()
        self.input.play(Self.songA.play(from: 10, seconds: 60))
        await self.run(5)
        self.input.set { $0.fails = true }
        let failing = try await self.last(self.run(3))
        XCTAssertEqual(failing.phase, .paused)
        self.input.set { $0.fails = false }
        let status = try await self.last(self.run(4))
        XCTAssertEqual(status.phase, .following)
        XCTAssertEqual(status.time(at: status.host), 22, accuracy: 0.03)
    }

    /// The last sound must not match for ever.
    func testSoundThatStopsArrivingIsAPause() async throws {
        _ = try await self.openA()
        self.input.play(Self.songA.play(from: 10, seconds: 60))
        await self.run(5)
        self.input.set { $0.sound = nil }
        let status = try await self.last(self.run(1))
        XCTAssertEqual(status.phase, .paused)
        XCTAssertEqual(status.now?.title, "Song A")
    }

    func testKeepsTheLookOfAHold() async throws {
        // An intro, and a drop from beat 65, at 27.4 s.
        _ = try await self.openA(sections: [(1, 1), (65, 5)])
        let unknown = SoundTestSong(seed: 24, bpm: 137).play(seconds: 14)
        let silence = [Float](repeating: 0, count: 2 * 12000)
        self.input.play(Self.songA.play(from: 10, seconds: 12) + unknown + silence + Self.songA.play(from: 36, seconds: 10))
        let following = try await self.last(self.run(11))
        XCTAssertEqual(following.phase, .following)
        XCTAssertNil(following.frozenLook)
        let holding = try await self.last(self.run(14))
        XCTAssertEqual(holding.phase, .holding)
        XCTAssertEqual(holding.frozenLook, .groove, "its place is in the drop by now")
        XCTAssertGreaterThan(holding.time(at: holding.host), 28)
        XCTAssertEqual(holding.moment(at: holding.host)?.holds, true)
        let paused = try await self.last(self.run(2.5))
        XCTAssertEqual(paused.phase, .paused)
        XCTAssertEqual(paused.frozenLook, .groove)
        XCTAssertEqual(paused.time(at: paused.host + 5), paused.fileTime)
        XCTAssertEqual(paused.moment(at: paused.host), LightsMoment(transport: .paused, clock: nil, host: paused.host))
        let searching = await self.run(1.25)
        XCTAssertEqual(try self.last(searching).phase, .searching)
        XCTAssertEqual(try self.last(searching).now?.title, "Song A")
        XCTAssertEqual(try self.last(searching).frozenLook, .groove)
        XCTAssertEqual(try self.last(searching).moment(at: 0)?.transport, .paused)
        let again = try await self.last(self.run(4))
        XCTAssertEqual(again.phase, .following)
        XCTAssertNil(again.frozenLook)
    }

    // MARK: - The setting

    @MainActor
    private func wait(_ what: String, line: UInt = #line, until condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), what, line: line)
    }

    @MainActor
    func testOffByDefaultAndRemembered() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let input = FakeRekordboxInput(time: { CACurrentMediaTime() }), lookup = self.fixture.lookup
        let follower = RekordboxFollower(defaults: defaults, input: input, lookup: lookup)
        XCTAssertFalse(follower.isOn)
        XCTAssertEqual(follower.status, Status())
        follower.toggle()
        await self.wait("listening") { follower.status.phase == .paused }
        await follower.shutDown()

        let next = RekordboxFollower(defaults: defaults, input: input, lookup: lookup)
        XCTAssertTrue(next.isOn)
        await self.wait("listening") { next.status.phase == .paused }
        next.toggle()
        XCTAssertEqual(next.status, Status())
        XCTAssertFalse(RekordboxFollower(defaults: defaults, input: input, lookup: lookup).isOn)
        await next.shutDown()
        XCTAssertEqual(next.status, Status(), "nothing comes after it is off")
    }

    @MainActor
    func testTurningOffStopsListening() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let input = FakeRekordboxInput(time: { CACurrentMediaTime() })
        let follower = RekordboxFollower(defaults: defaults, input: input, lookup: self.fixture.lookup)
        follower.toggle()
        await self.wait("listening") { follower.status.phase == .paused }
        XCTAssertEqual(input.state.withLock { $0.stops }, 0)
        await follower.shutDown()
        XCTAssertEqual(input.state.withLock { $0.stops }, 1)
        XCTAssertTrue(defaults.bool(forKey: RekordboxFollower.settingsKey), "quitting keeps the setting")
    }

    /// Quit waits for this.
    @MainActor
    func testShutDownDoesNotWaitForACallThatHangs() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let input = FakeRekordboxInput(time: { CACurrentMediaTime() })
        input.set { $0.hangs = true }
        let follower = RekordboxFollower(defaults: defaults, input: input, lookup: self.fixture.lookup)
        follower.toggle()
        await self.wait("the call") { !input.state.withLock { $0.hanging.isEmpty } }
        let ended = expectation(description: "shut down")
        Task {
            await follower.shutDown(timeout: .milliseconds(100))
            ended.fulfill()
        }
        await self.fulfillment(of: [ended], timeout: 2)
        input.release()
    }

    // MARK: - The tap

    private final class FakeTap: RekordboxSound {
        let last: OSAllocatedUnfairLock<Double?>
        let isStopped = OSAllocatedUnfairLock(initialState: false)

        init(last: Double?) {
            self.last = OSAllocatedUnfairLock(initialState: last)
        }

        var latest: (samples: [Float], host: Double)? {
            self.last.withLock { $0 }.map { ([0], $0) }
        }

        var isCurrent: Bool {
            true
        }

        func stop() {
            self.isStopped.withLock { $0 = true }
        }
    }

    /// Core Audio can stop calling without an error, with the same device there.
    func testATapThatGoesQuietIsMadeAgain() async throws {
        let time = self.time, made = OSAllocatedUnfairLock(initialState: [FakeTap]())
        let input = LiveRekordboxInput(time: { time.withLock { $0 } }, makeTap: {
            let tap = FakeTap(last: made.withLock { $0.isEmpty } ? 1000 : nil)
            made.withLock { $0.append(tap) }
            return tap
        })
        for (now, count) in [(1000.0, 1), (1001.5, 1), (1002.5, 2), (1003.5, 2), (1005, 2), (1005.75, 3)] {
            time.withLock { $0 = now }
            _ = try await input.latest()
            XCTAssertEqual(made.withLock { $0.count }, count, "at \(now)")
        }
        XCTAssertEqual(made.withLock { $0.map { $0.isStopped.withLock { $0 } } }, [true, true, false])
        await input.stop()
    }

    func testAFailingTapIsNotTriedFourTimesASecond() async {
        let time = self.time, tries = OSAllocatedUnfairLock(initialState: 0)
        let input = LiveRekordboxInput(time: { time.withLock { $0 } }, makeTap: {
            tries.withLock { $0 += 1 }
            throw FakeRekordboxInput.NoOutput()
        })
        for _ in 0 ..< 24 {
            time.withLock { $0 += 0.25 }
            _ = try? await input.latest()
        }
        XCTAssertEqual(tries.withLock { $0 }, 2, "in 6 s")
    }
}
