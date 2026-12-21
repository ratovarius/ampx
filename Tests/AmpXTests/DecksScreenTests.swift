@testable import AmpX
import XCTest

/// Practice Decks plan Task 9: readouts, beat lines and zoom of the screen strip.
final class DecksScreenTests: XCTestCase {
    private func grid(bpm: Double, start: Double) throws -> MixGrid {
        try XCTUnwrap(MixGrid(segments: [RekordboxBeat(start: start, bpm: bpm, meter: "4/4", beat: 1)], duration: 300))
    }

    @MainActor
    func testReadoutWithTempo() throws {
        var deck = DecksController.DeckState()
        deck.track = Track(title: "Song", artist: "Artist", duration: 300, url: URL(fileURLWithPath: "/tmp/song.mp3"))
        deck.info = DeckTrackInfo(bpm: 124, camelotKey: "8A", grid: try self.grid(bpm: 124, start: 0.1), cues: [])
        deck.tempo.slider = 0.1
        deck.duration = 300
        deck.position = 79
        let readout = DecksScreenView.readout(deck)
        XCTAssertEqual(readout.bpm, "125.2")
        XCTAssertEqual(readout.tempo, "+1.0%")
        XCTAssertEqual(readout.key, "8A")
        XCTAssertEqual(readout.remaining, "-3:41")
        XCTAssertEqual(readout.title, "Artist – Song")
    }

    @MainActor
    func testReadoutWithoutTrackIsBlank() {
        XCTAssertEqual(
            DecksScreenView.readout(DecksController.DeckState()),
            DeckReadout(title: "", bpm: "", tempo: "", key: "", remaining: "")
        )
    }

    @MainActor
    func testReadoutWithoutGridUsesTagTempo() {
        var deck = DecksController.DeckState()
        deck.track = Track(title: "Song", artist: "", duration: 60, url: URL(fileURLWithPath: "/tmp/song.mp3"))
        deck.info = DeckTrackInfo(bpm: 100, camelotKey: nil, grid: nil, cues: [])
        deck.duration = 60
        let readout = DecksScreenView.readout(deck)
        XCTAssertEqual(readout.bpm, "100.0")
        XCTAssertEqual(readout.tempo, "0.0%")
        XCTAssertEqual(readout.key, "")
        XCTAssertEqual(readout.title, "Song")
        XCTAssertEqual(readout.remaining, "-1:00")
    }

    @MainActor
    func testBeatLines() throws {
        let lines = DecksScreenView.beatLines(grid: try self.grid(bpm: 120, start: 0.5), from: 0.5, to: 2.6)
        XCTAssertEqual(lines.map(\.time), [0.5, 1.0, 1.5, 2.0, 2.5])
        XCTAssertEqual(lines.map(\.isBar), [true, false, false, false, true])
    }

    @MainActor
    func testBeatLinesSkipTimeBeforeTheGrid() throws {
        let lines = DecksScreenView.beatLines(grid: try self.grid(bpm: 120, start: 0.5), from: -1, to: 0.9)
        XCTAssertEqual(lines.map(\.time), [0.5])
    }

    func testZoom() {
        var zoom = DecksZoom()
        XCTAssertEqual(zoom.span, 8)
        zoom.zoomIn()
        XCTAssertEqual(zoom.span, 4)
        zoom.zoomIn()
        zoom.zoomIn()
        XCTAssertEqual(zoom.span, 2)
        for _ in 0 ..< 6 {
            zoom.zoomOut()
        }
        XCTAssertEqual(zoom.span, 32)
    }
}
