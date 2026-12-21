@testable import AmpX
import SwiftData
import XCTest

/// Practice Decks spec § Data: what a deck reads from the library.
final class LibraryDecksTrackSourceTests: XCTestCase {
    private typealias T = LibraryTestSupport

    private var container: ModelContainer!
    private var index: LibraryIndex!
    private var source: LibraryDecksTrackSource!
    private let rootID = UUID()

    override func setUp() async throws {
        self.container = try LibraryContainerFactory.make(url: nil)
        try T.seedRoot(self.container, id: self.rootID, path: "/Music/DJ")
        self.index = LibraryIndex(container: self.container, changes: AsyncStream { $0.finish() })
        let store = T.makeStore(self, container: self.container)
        self.source = LibraryDecksTrackSource(library: LibraryEngineAutomixLibrary(index: self.index, store: store), store: store)
    }

    override func tearDown() async throws {
        await self.index.stop()
    }

    func testLibraryTrackHasBPMKeyGridAndCues() async throws {
        let id = UUID()
        try T.seedTrack(self.container, id: id, rootID: self.rootID, path: "a.mp3")
        let context = ModelContext(self.container)
        let row = try XCTUnwrap(try context.fetch(FetchDescriptor<LibraryTrack>()).first { $0.id == id })
        row.duration = 300
        row.bpm = 124
        row.camelotKey = "8A"
        row.beatGrid = RekordboxBeatGrid.pack([RekordboxBeat(start: 0.2, bpm: 124, meter: "4/4", beat: 1)])
        row.cues = RekordboxCues.pack([RekordboxCue(number: 0, type: 0, start: 0.2, end: nil, name: "")])
        try context.save()

        let track = Track(title: "A", artist: "B", duration: 300, url: URL(fileURLWithPath: "/Music/DJ/a.mp3"))
        let info = await self.source.info(for: track)
        XCTAssertEqual(info.bpm, 124)
        XCTAssertEqual(info.camelotKey, "8A")
        XCTAssertNotNil(info.grid)
        XCTAssertEqual(info.cues.map(\.start), [0.2])
    }

    func testTrackOutsideTheLibraryHasNoGrid() async {
        let track = Track(title: "A", artist: "B", duration: 300, url: URL(fileURLWithPath: "/nowhere/x.mp3"))
        let info = await self.source.info(for: track)
        XCTAssertNil(info.grid)
        XCTAssertEqual(info.cues, [])
    }
}
