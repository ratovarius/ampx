@testable import AmpX
import AppKit
import XCTest

/// Rating by clicking a Playlist row's stars (track ratings spec).
@MainActor
final class PlaylistRowRatingTests: XCTestCase {
    private var manager: PlaylistManager!
    private var adapter: PlaylistKeyboardAdapter!
    private var ratings: TrackRatings!
    private var rows: PlaylistRowsView!
    private var window: NSWindow!

    override func setUp() async throws {
        self.manager = PlaylistManager(
            audioPlayer: MockAudioPlayer(), restoreBookmarks: false, restorePlaylist: false,
            alertPresenter: SilentPlaylistAlertPresenter()
        )
        self.manager.tracks = (0 ..< 10).map { Track(title: "T\($0)", artist: "A", url: Self.url($0)) }
        self.adapter = PlaylistKeyboardAdapter(manager: self.manager)
        self.ratings = TrackRatings(
            controller: nil, outside: OutsideRatingStore(fileURL: nil, writer: TagFileWriter(files: .live), ratingDelay: .seconds(60))
        )
        self.rows = PlaylistRowsView(skin: ClassicModernSkin())
        self.rows.manager = self.manager
        self.rows.keyboardAdapter = self.adapter
        self.rows.ratings = self.ratings
        let frame = CGRect(x: 0, y: 0, width: 430, height: PlaylistRowLayout.rowHeight * 6)
        self.window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        self.window.isReleasedWhenClosed = false
        self.window.contentView = self.rows
        self.rows.frame = frame
    }

    private static func url(_ index: Int) -> URL {
        URL(fileURLWithPath: "/no-such-folder/\(index).mp3")
    }

    private func stars(_ row: Int) -> Int {
        self.ratings.stars(for: Self.url(row))
    }

    /// The centre of `star` in the row drawn at `y` rows from the top.
    private func point(star: Int, row: CGFloat) -> NSPoint {
        let rect = PlaylistRowLayout.starsRect(in: PlaylistRowLayout.rowRect(index: 0, width: self.rows.bounds.width))
        return NSPoint(
            x: rect.minX + CGFloat(star - 1) * AmpXStars.pitch + AmpXStars.size / 2, y: (row + 0.5) * PlaylistRowLayout.rowHeight
        )
    }

    private func event(_ type: NSEvent.EventType, _ point: NSPoint, clicks: Int = 1) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: self.rows.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: self.window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
        ))
    }

    private func click(star: Int, row: CGFloat, clicks: Int = 1) throws {
        let point = self.point(star: star, row: row)
        try self.rows.mouseDown(with: self.event(.leftMouseDown, point, clicks: clicks))
        try self.rows.mouseUp(with: self.event(.leftMouseUp, point, clicks: clicks))
    }

    func testClickRatesWithoutSelectingOrPlaying() throws {
        let playing = self.manager.currentIndex
        try self.click(star: 4, row: 2)
        XCTAssertEqual(self.stars(2), 4)
        XCTAssertEqual(self.stars(1), 0)
        XCTAssertTrue(self.adapter.selection.selectedIDs.isEmpty)
        XCTAssertEqual(self.manager.currentIndex, playing)
    }

    func testClickRatesOnlyItsRowInASelection() throws {
        self.adapter.selection.selectedIDs = Set(self.manager.tracks.map(\.id))
        try self.click(star: 4, row: 2)
        XCTAssertEqual((0 ..< 10).map(self.stars), [0, 0, 4, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(self.adapter.selection.selectedIDs.count, 10)
    }

    func testDoubleClickOnStarNeverPlays() throws {
        let playing = self.manager.currentIndex
        try self.click(star: 4, row: 2)
        try self.click(star: 4, row: 2, clicks: 2)
        XCTAssertEqual(self.stars(2), 0)
        XCTAssertEqual(self.manager.currentIndex, playing)
    }

    func testSecondClickNeverRatesARowThatMovedUnderThePointer() throws {
        try self.click(star: 4, row: 2)
        self.manager.tracks.reverse()
        try self.click(star: 4, row: 2, clicks: 2)
        XCTAssertEqual((0 ..< 10).map(self.stars), [0, 0, 4, 0, 0, 0, 0, 0, 0, 0])
    }

    func testDoubleClickThatSlipsOffTheStarsNeverPlays() throws {
        let playing = self.manager.currentIndex
        try self.click(star: 5, row: 2)
        var beside = self.point(star: 1, row: 2)
        beside.x -= AmpXStars.pitch
        try self.rows.mouseDown(with: self.event(.leftMouseDown, beside, clicks: 2))
        try self.rows.mouseUp(with: self.event(.leftMouseUp, beside, clicks: 2))
        XCTAssertEqual(self.manager.currentIndex, playing)
        XCTAssertEqual(self.stars(2), 5)
    }

    func testClearingShowsAtOnce() throws {
        try self.click(star: 3, row: 1)
        try self.click(star: 3, row: 1)
        try self.rows.mouseMoved(with: self.event(.mouseMoved, self.point(star: 3, row: 1)))
        XCTAssertNil(self.rows.hoveredStar)
    }

    func testReleasingElsewhereDoesNothing() throws {
        try self.rows.mouseDown(with: self.event(.leftMouseDown, self.point(star: 4, row: 2)))
        try self.rows.mouseUp(with: self.event(.leftMouseUp, self.point(star: 4, row: 3)))
        XCTAssertEqual((0 ..< 10).map(self.stars), Array(repeating: 0, count: 10))
        XCTAssertTrue(self.adapter.selection.selectedIDs.isEmpty)
    }

    func testPressOnStarNeverStartsADrag() throws {
        let order = self.manager.tracks.map(\.title)
        try self.rows.mouseDown(with: self.event(.leftMouseDown, self.point(star: 4, row: 2)))
        try self.rows.mouseDragged(with: self.event(.leftMouseDragged, self.point(star: 4, row: 4)))
        try self.rows.mouseUp(with: self.event(.leftMouseUp, self.point(star: 4, row: 4)))
        XCTAssertEqual(self.manager.tracks.map(\.title), order)
    }

    func testHoverFollowsPointerAndEndsOnExit() throws {
        try self.rows.mouseMoved(with: self.event(.mouseMoved, self.point(star: 3, row: 1)))
        XCTAssertEqual(self.rows.hoveredStar?.star, 3)
        try self.rows.mouseMoved(with: self.event(.mouseMoved, NSPoint(x: 60, y: 30)))
        XCTAssertNil(self.rows.hoveredStar)
        try self.rows.mouseMoved(with: self.event(.mouseMoved, self.point(star: 5, row: 0)))
        self.rows.scrollOffset = 11
        XCTAssertNil(self.rows.hoveredStar, "another row is under the pointer now")
        try self.rows.mouseMoved(with: self.event(.mouseMoved, self.point(star: 5, row: 0)))
        try self.rows.mouseExited(with: self.event(.mouseMoved, .zero))
        XCTAssertNil(self.rows.hoveredStar)
    }

    func testTitleAndAutoStayLeftOfStars() {
        let row = PlaylistRowLayout.rowRect(index: 0, width: self.rows.bounds.width)
        let stars = PlaylistRowLayout.starsRect(in: row)
        XCTAssertEqual(stars.maxX, PlaylistRowLayout.durationRect(in: row).minX - 6)
        XCTAssertEqual(stars.height, row.height)
        XCTAssertLessThanOrEqual(PlaylistRowLayout.titleRect(in: row, hasStars: true).maxX, stars.minX - 4)
        let auto = PlaylistRowLayout.autoTagRect(in: row, hasStars: true)
        XCTAssertLessThanOrEqual(auto.maxX, stars.minX - 4)
        XCTAssertLessThanOrEqual(PlaylistRowLayout.pairMarkRect(in: row, hasStars: true).maxX, auto.minX)
    }

    func testMenuRatesEverySelectedRow() throws {
        self.adapter.selection.selectedIDs = Set([1, 3].map { self.manager.tracks[$0].id })
        let menu = try XCTUnwrap(self.rows.contextMenu(forTrackAt: 1))
        let three = try XCTUnwrap(menu.items.first { $0.title == "Rating" }?.submenu?.items[2])
        _ = try (three.target as? NSObject)?.perform(XCTUnwrap(three.action))
        XCTAssertEqual((0 ..< 5).map(self.stars), [0, 3, 0, 3, 0])
    }

    func testStarsScrollWithRows() throws {
        self.rows.scrollOffset = PlaylistRowLayout.rowHeight * 1.5
        // Row 3 is drawn from 1.5 rows down.
        try self.click(star: 2, row: 1.5)
        XCTAssertEqual(self.stars(3), 2)
    }

    func testTrackWithoutAFileHasNoStars() throws {
        self.manager.tracks = [Track(title: "Stream", artist: "")]
        try self.click(star: 4, row: 0)
        XCTAssertEqual(self.adapter.selection.selectedIDs.count, 1, "an ordinary click")
    }

    func testAccessibilityReadsTheRating() throws {
        try self.click(star: 4, row: 0)
        let value = try XCTUnwrap(self.rows.accessibilityValue() as? String)
        XCTAssertTrue(value.contains("1. A - T0, rated 4 of 5"), value)
        XCTAssertTrue(value.contains("2. A - T1, not rated"), value)
    }
}
