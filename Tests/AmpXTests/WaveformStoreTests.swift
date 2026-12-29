@testable import AmpX
import XCTest

/// Automix window spec § How it fits the code: waveforms only for the playing and next track, one at a time.
@MainActor
final class WaveformStoreTests: XCTestCase {
    private struct Unreadable: Error {}

    /// Computations wait here until the test lets them finish.
    private actor Gate {
        private(set) var started: [URL] = []
        private var waiting: [URL: CheckedContinuation<Void, Never>] = [:]
        private var open: Set<URL> = []

        func enter(_ url: URL) async {
            self.started.append(url)
            guard !self.open.contains(url) else { return }
            await withCheckedContinuation { self.waiting[url] = $0 }
        }

        func finish(_ url: URL) {
            self.open.insert(url)
            self.waiting.removeValue(forKey: url)?.resume()
        }
    }

    private let gate = Gate()
    private let (a, b, c) = (URL(fileURLWithPath: "/a.mp3"), URL(fileURLWithPath: "/b.mp3"), URL(fileURLWithPath: "/c.mp3"))

    private func makeStore(unreadable: URL? = nil) -> WaveformStore {
        let gate = self.gate
        return WaveformStore { url in
            await gate.enter(url)
            if url == unreadable { throw Unreadable() }
            return WaveformPeaks(values: [1], bass: [0.5], mids: [0.3], highs: [0.2], duration: 1, level: 1)
        }
    }

    private func eventually(_ condition: () async -> Bool, line: UInt = #line) async {
        for _ in 0 ..< 200 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("timed out", line: line)
    }

    func testComputesOneAtATime() async {
        let store = self.makeStore()
        var changes = 0
        store.onChange = { changes += 1 }
        store.keep([self.a, self.b], for: .automix, isVisible: true)
        await self.eventually { await self.gate.started == [self.a] }
        XCTAssertNil(store.peaks(for: self.a))
        await self.gate.finish(self.a)
        await self.eventually { await self.gate.started == [self.a, self.b] }
        XCTAssertNotNil(store.peaks(for: self.a))
        await self.gate.finish(self.b)
        await self.eventually { store.peaks(for: self.b) != nil }
        XCTAssertEqual(changes, 2)
    }

    func testKeepsOnlyWantedTracks() async {
        let store = self.makeStore()
        for url in [self.a, self.b, self.c] {
            await self.gate.finish(url)
        }
        store.keep([self.a, self.b], for: .automix, isVisible: true)
        await self.eventually { store.peaks(for: self.b) != nil }
        store.keep([self.b, self.c], for: .automix, isVisible: true)
        XCTAssertNil(store.peaks(for: self.a))
        XCTAssertNotNil(store.peaks(for: self.b))
        await self.eventually { store.peaks(for: self.c) != nil }
        let started = await self.gate.started
        XCTAssertEqual(started, [self.a, self.b, self.c])
    }

    func testUnwantedResultIsDropped() async {
        let store = self.makeStore()
        store.keep([self.a], for: .automix, isVisible: true)
        await self.eventually { await self.gate.started == [self.a] }
        store.keep([self.b], for: .automix, isVisible: true)
        await self.gate.finish(self.a)
        await self.gate.finish(self.b)
        await self.eventually { store.peaks(for: self.b) != nil }
        XCTAssertNil(store.peaks(for: self.a))
    }

    func testUnreadableFileStaysEmpty() async {
        let store = self.makeStore(unreadable: self.a)
        await self.gate.finish(self.a)
        await self.gate.finish(self.b)
        store.keep([self.a, self.b], for: .automix, isVisible: true)
        await self.eventually { store.peaks(for: self.b) != nil }
        store.keep([self.a, self.b], for: .automix, isVisible: true)
        try? await Task.sleep(for: .milliseconds(30))
        let started = await self.gate.started
        XCTAssertEqual(started, [self.a, self.b])
        XCTAssertNil(store.peaks(for: self.a))
    }

    // MARK: - Two windows

    func testTwoViewersMeasureAFileOnce() async {
        let store = self.makeStore()
        store.keep([self.a], for: .player, isVisible: true)
        store.keep([self.a, self.b], for: .automix, isVisible: true)
        await self.gate.finish(self.a)
        await self.gate.finish(self.b)
        await self.eventually { store.peaks(for: self.b) != nil }
        let started = await self.gate.started
        XCTAssertEqual(started, [self.a, self.b])
    }

    func testThePlayersTrackComesFirst() async {
        let store = self.makeStore()
        store.keep([self.c, self.b], for: .automix, isVisible: true)
        await self.eventually { await self.gate.started == [self.c] }
        store.keep([self.a], for: .player, isVisible: true)
        await self.gate.finish(self.c)
        await self.eventually { await self.gate.started == [self.c, self.a] }
    }

    func testOneViewerLeavingKeepsTheOthersWaveform() async {
        let store = self.makeStore()
        await self.gate.finish(self.a)
        store.keep([self.a], for: .player, isVisible: true)
        store.keep([self.a], for: .automix, isVisible: true)
        await self.eventually { store.peaks(for: self.a) != nil }
        store.keep([], for: .automix, isVisible: false)
        XCTAssertNotNil(store.peaks(for: self.a))
        store.keep([self.b], for: .player, isVisible: true)
        XCTAssertNil(store.peaks(for: self.a))
    }

    func testOneViewerLeavingDoesNotStopTheOthersMeasuring() async {
        let store = self.makeStore()
        store.keep([self.a], for: .player, isVisible: true)
        store.keep([self.a], for: .automix, isVisible: true)
        await self.eventually { await self.gate.started == [self.a] }
        store.keep([self.a], for: .automix, isVisible: false)
        await self.gate.finish(self.a)
        await self.eventually { store.peaks(for: self.a) != nil }
        let started = await self.gate.started
        XCTAssertEqual(started, [self.a])
    }

    func testHiddenViewersMeasureNothingAndKeepWhatIsReady() async {
        let store = self.makeStore()
        await self.gate.finish(self.a)
        store.keep([self.a], for: .player, isVisible: false)
        store.keep([self.a], for: .automix, isVisible: false)
        try? await Task.sleep(for: .milliseconds(30))
        let started = await self.gate.started
        XCTAssertEqual(started, [])
        store.keep([self.a], for: .player, isVisible: true)
        await self.eventually { store.peaks(for: self.a) != nil }
        store.keep([self.a, self.b], for: .player, isVisible: false)
        XCTAssertNotNil(store.peaks(for: self.a))
    }
}
