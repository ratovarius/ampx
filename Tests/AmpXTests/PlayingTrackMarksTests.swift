@testable import AmpX
import Combine
import XCTest

/// Waveforms spec § Data: the playing track's marks, by file.
@MainActor
final class PlayingTrackMarksTests: XCTestCase {
    /// Answers wait here until the test lets them go.
    private actor SlowLibrary: AutomixLibrary {
        private var answers: [URL: AutomixTrack] = [:]
        private var waiting: [URL: [CheckedContinuation<Void, Never>]] = [:]
        private(set) var asked: [URL] = []

        func track(url: URL, duration: Double) async -> (row: LibraryRow?, track: AutomixTrack) {
            self.asked.append(url)
            await withCheckedContinuation { self.waiting[url, default: []].append($0) }
            return (nil, self.answers[url] ?? .unknown(duration: duration))
        }

        func answer(_ url: URL, with track: AutomixTrack? = nil) {
            self.answers[url] = track
            for continuation in self.waiting.removeValue(forKey: url) ?? [] {
                continuation.resume()
            }
        }

        func pool() async -> [LibraryRow] { [] }
        func features() async -> MixFeatureSet { .empty }
        func registerRoot(of _: LibraryRow) async {}
    }

    private let slow = SlowLibrary()
    private let tracks = CurrentValueSubject<Track?, Never>(nil)
    private var library: AutomixLibrary?
    private lazy var marks = PlayingTrackMarks(tracks: self.tracks.eraseToAnyPublisher()) { [unowned self] in self.library }
    private let (a, b) = (URL(fileURLWithPath: "/a.mp3"), URL(fileURLWithPath: "/b.mp3"))

    private func track(_ url: URL) -> Track {
        Track(title: "", artist: "", duration: 0, url: url)
    }

    private func singing(from start: Double) -> AutomixTrack {
        AutomixTrack(duration: 300, trackClass: .noGrid, grid: nil, phrases: nil, vocals: [.init(start: start, end: 100)])
    }

    private func eventually(_ condition: () async -> Bool, line: UInt = #line) async {
        for _ in 0 ..< 200 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("timed out", line: line)
    }

    func testAKnownTrackGetsItsMarks() async {
        self.library = self.slow
        self.tracks.send(self.track(self.a))
        XCTAssertNil(self.marks.marks(for: self.a), "being looked up")
        await self.eventually { await self.slow.asked == [self.a] }
        await self.slow.answer(self.a, with: self.singing(from: 10))
        await self.eventually { self.marks.marks(for: self.a)?.vocals.first?.start == 10 }
        XCTAssertNil(self.marks.marks(for: self.b), "never another track's")
    }

    func testATrackOutsideTheLibraryHasNone() async {
        self.library = self.slow
        self.tracks.send(self.track(self.a))
        _ = self.marks
        await self.eventually { await self.slow.asked == [self.a] }
        await self.slow.answer(self.a)
        await self.eventually { self.marks.marks(for: self.a) == TrackMarks.empty }
    }

    func testTheLibraryOpeningLaterBringsThem() async {
        self.tracks.send(self.track(self.a))
        XCTAssertEqual(self.marks.marks(for: self.a), TrackMarks.empty)
        self.library = self.slow
        self.marks.reload()
        XCTAssertEqual(self.marks.marks(for: self.a), TrackMarks.empty, "until the answer is there")
        await self.eventually { await self.slow.asked == [self.a] }
        await self.slow.answer(self.a, with: self.singing(from: 10))
        await self.eventually { self.marks.marks(for: self.a)?.vocals.isEmpty == false }
    }

    func testReloadKeepsTheOldOnesMeanwhile() async {
        self.library = self.slow
        self.tracks.send(self.track(self.a))
        _ = self.marks
        await self.eventually { await self.slow.asked == [self.a] }
        await self.slow.answer(self.a, with: self.singing(from: 10))
        await self.eventually { self.marks.marks(for: self.a) != nil }
        self.marks.reload()
        await self.eventually { await self.slow.asked.count == 2 }
        XCTAssertEqual(self.marks.marks(for: self.a)?.vocals.first?.start, 10)
        await self.slow.answer(self.a, with: self.singing(from: 20))
        await self.eventually { self.marks.marks(for: self.a)?.vocals.first?.start == 20 }
    }

    func testALateAnswerForTheLastTrackIsDropped() async {
        self.library = self.slow
        self.tracks.send(self.track(self.a))
        _ = self.marks
        await self.eventually { await self.slow.asked == [self.a] }
        self.tracks.send(self.track(self.b))
        await self.eventually { await self.slow.asked == [self.a, self.b] }
        await self.slow.answer(self.a, with: self.singing(from: 10))
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertNil(self.marks.marks(for: self.b))
        await self.slow.answer(self.b, with: self.singing(from: 50))
        await self.eventually { self.marks.marks(for: self.b)?.vocals.first?.start == 50 }
    }
}
