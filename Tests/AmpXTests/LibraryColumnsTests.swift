@testable import AmpX
import XCTest

final class LibraryColumnsTests: XCTestCase {
    func testDefaultSetShowsRatingAndCamelotHidesTextColumns() {
        XCTAssertEqual(LibraryColumnSet.default.visible, [.artist, .title, .rating, .genre, .time, .bpm, .key, .camelot, .kbps, .format])
    }

    func testTitleCannotBeHidden() {
        var columns = LibraryColumnSet.default
        columns.toggle(.title)
        XCTAssertTrue(columns.visible.contains(.title))
        XCTAssertFalse(LibraryColumn.title.isHideable)
    }

    func testToggleKeepsDisplayOrder() {
        var columns = LibraryColumnSet.default
        columns.toggle(.number)
        columns.toggle(.genre)
        XCTAssertEqual(columns.visible, [.number, .artist, .title, .rating, .time, .bpm, .key, .camelot, .kbps, .format])
        columns.toggle(.genre)
        XCTAssertEqual(columns.visible.firstIndex(of: .genre), 4)
    }

    func testFramesHonourMinimumsAndFillWidth() throws {
        let frames = LibraryColumnSet.default.frames(width: 1400)
        XCTAssertEqual(frames.map(\.0), LibraryColumnSet.default.visible)
        XCTAssertEqual(frames.first?.1.minX, 0)
        XCTAssertEqual(frames.last.map(\.1.maxX) ?? 0, 1400, accuracy: 0.5)
        for (column, frame) in frames {
            XCTAssertGreaterThanOrEqual(frame.width, column.minimumWidth - 0.5, "\(column)")
        }
        for (previous, next) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(previous.1.maxX, next.1.minX, accuracy: 0.01)
        }
        // Only weighted columns (artist, title, genre) take the spare width.
        let time = try XCTUnwrap(frames.first { $0.0 == .time }?.1)
        XCTAssertEqual(time.width, LibraryColumn.time.minimumWidth, accuracy: 0.5)
    }

    func testArtistAndTitleShrinkBelowTheirMinimums() {
        var columns = LibraryColumnSet.default
        columns.toggle(.rating)
        let frames = columns.frames(width: 200)
        XCTAssertEqual(frames.map(\.0), [.artist, .title])
        XCTAssertEqual(frames.last.map(\.1.maxX) ?? 0, 200, accuracy: 0.5)
    }

    func testNarrowTableHidesTheLeastImportantColumns() {
        let columns = LibraryColumnSet.default
        let every = columns.visible.reduce(0) { $0 + $1.minimumWidth }
        XCTAssertEqual(columns.frames(width: every).map(\.0), columns.visible)
        XCTAssertEqual(columns.frames(width: every - 1).map(\.0), columns.visible.filter { $0 != .format })
        for width in stride(from: every, through: 330, by: -10) {
            let frames = columns.frames(width: width)
            XCTAssertTrue(frames.allSatisfy { $0.1.width >= $0.0.minimumWidth - 0.5 }, "\(width)")
            XCTAssertEqual(frames.last.map(\.1.maxX) ?? 0, width, accuracy: 0.5)
        }
    }

    @MainActor
    func testColumnTitlesFitBesideTheSortArrow() {
        for column in LibraryColumn.allCases {
            let title = LibraryTrackTableView.textWidth(column.title, skin: ClassicModernSkin())
            let arrow = column.sortColumn == nil ? 0 : LibraryTrackTableView.sortArrowSpace
            XCTAssertLessThanOrEqual(title + arrow + LibraryTrackTableView.cellInset * 2, column.minimumWidth, "\(column)")
        }
    }

    func testSortColumnMapping() {
        XCTAssertNil(LibraryColumn.number.sortColumn)
        XCTAssertNil(LibraryColumn.format.sortColumn)
        XCTAssertEqual(LibraryColumn.time.sortColumn, .duration)
        XCTAssertEqual(LibraryColumn.key.sortColumn, .musicalKey)
        XCTAssertEqual(LibraryColumn.kbps.sortColumn, .bitrate)
        XCTAssertEqual(LibraryColumn.column(for: .genre), .genre)
    }

    @MainActor
    private func columnsShown(_ columns: LibraryColumnSet, windowWidth: CGFloat) -> [LibraryColumn] {
        let table = LibraryTrackTableView(skin: ClassicModernSkin())
        table.frame = LibraryModuleLayout.frames(size: CGSize(width: windowWidth, height: 470)).table
        table.columns = columns
        return table.columnFrames().map(\.0)
    }

    @MainActor
    func testColumnsFollowTheWindowWidth() {
        let columns = LibraryColumnSet.default
        XCTAssertEqual(self.columnsShown(columns, windowWidth: 910), [.artist, .title, .rating, .bpm])
        XCTAssertEqual(self.columnsShown(columns, windowWidth: 1000), [.artist, .title, .rating, .time, .bpm, .camelot])
        XCTAssertEqual(self.columnsShown(columns, windowWidth: 1240), columns.visible)
    }

    @MainActor
    func testAColumnTurnedOnByHandIsShownAtTheDefaultWidth() {
        for column in LibraryColumn.textColumns.union([.number]) {
            var columns = LibraryColumnSet.default
            columns.toggle(column)
            XCTAssertTrue(self.columnsShown(columns, windowWidth: 1000).contains(column), "\(column)")
        }
    }

    func testStoredL2SetGainsCamelotAfterKey() throws {
        let stored = Data(#"{"visible":["artist","title","bpm","key","format"]}"#.utf8)
        let columns = try JSONDecoder().decode(LibraryColumnSet.self, from: stored)
        XCTAssertEqual(columns.visible, [.artist, .title, .rating, .bpm, .key, .camelot, .format])
    }

    func testSavedColumnsGainRatingOnce() throws {
        let stored = Data(#"{"visible":["artist","title","genre","bpm"],"version":2}"#.utf8)
        var columns = try JSONDecoder().decode(LibraryColumnSet.self, from: stored)
        XCTAssertEqual(columns.visible, [.artist, .title, .rating, .genre, .bpm], "CAMELOT was hidden on purpose")
        columns.toggle(.rating)
        let decoded = try JSONDecoder().decode(LibraryColumnSet.self, from: JSONEncoder().encode(columns))
        XCTAssertEqual(decoded.visible, [.artist, .title, .genre, .bpm])
    }

    func testRatingIsTheLastToHide() {
        let minimum = [LibraryColumn.artist, .title, .rating].reduce(0) { $0 + $1.minimumWidth }
        XCTAssertEqual(LibraryColumnSet.default.frames(width: minimum).map(\.0), [.artist, .title, .rating])
        XCTAssertGreaterThanOrEqual(LibraryColumn.rating.minimumWidth, 63 + LibraryTrackTableView.cellInset * 2)
        XCTAssertEqual(LibraryColumn.rating.sortColumn, .rating)
    }

    func testHiddenCamelotStaysHiddenAfterRoundTrip() throws {
        var columns = LibraryColumnSet.default
        columns.toggle(.camelot)
        let decoded = try JSONDecoder().decode(LibraryColumnSet.self, from: JSONEncoder().encode(columns))
        XCTAssertEqual(decoded, columns)
        XCTAssertFalse(decoded.visible.contains(.camelot))
    }

    func testNewColumnsMapToSorts() {
        XCTAssertEqual(LibraryColumn.camelot.sortColumn, .camelotKey)
        XCTAssertEqual(LibraryColumn.label.sortColumn, .label)
        XCTAssertEqual(LibraryColumn.remixer.sortColumn, .remixer)
        XCTAssertEqual(LibraryColumn.composer.sortColumn, .composer)
        XCTAssertEqual(LibraryColumn.grouping.sortColumn, .grouping)
        XCTAssertEqual(LibraryColumn.mix.sortColumn, .mix)
        XCTAssertEqual(LibraryColumn.camelot.title, "CAMELOT")
        XCTAssertEqual(LibraryColumn.grouping.title, "GROUPING")
        XCTAssertTrue(LibraryColumn.camelot.isHideable)
    }
}
